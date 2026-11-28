#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Installs or updates ma-mpris-bridge for the current user. Started from the widget
# settings (Integration page) in a terminal window, so every step is visible.
#
#   install-bridge.sh [VERSION] [--sendspin]
#
# Everything goes into your home directory:
#   ~/.local/share/ma-mpris-bridge/venv     Python environment
#   ~/.local/bin/ma-mpris-bridge            command
#   ~/.config/systemd/user/...service       autostart
# Only the PortAudio system library (needed for --sendspin) is installed system-wide,
# and only after asking.

set -uo pipefail

REPO_URL="https://github.com/redeye86/music-assistant-kde-control"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
VENV="$DATA_DIR/ma-mpris-bridge/venv"
BIN_LINK="$HOME/.local/bin/ma-mpris-bridge"

VERSION=""
SENDSPIN=0
for arg in "$@"; do
    case "$arg" in
        --sendspin) SENDSPIN=1 ;;
        -*) ;;
        *) VERSION="$arg" ;;
    esac
done

B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'
step() { echo; echo "${B}==> $*${N}"; }
ok()   { echo "  ${G}✓${N} $*"; }
warn() { echo "  ${Y}!${N} $*"; }
fail() { echo; echo "${R}Error:${N} $*"; finish 1; }
have() { command -v "$1" >/dev/null 2>&1; }
ask()  { local reply; read -r -p "  $1 [y/N] " reply || true; [[ "$reply" =~ ^[YyJj] ]]; }
finish() {
    echo
    read -r -p "Press Enter to close this window. " _ || true
    exit "${1:-0}"
}

find_python() {
    local py
    for py in python3.14 python3.13 python3; do
        if have "$py" && "$py" -c 'import sys; sys.exit(sys.version_info < (3, 13))' 2>/dev/null; then
            command -v "$py"
            return 0
        fi
    done
    return 1
}

portaudio_missing() {
    ! "$VENV/bin/python" -c 'import ctypes.util, sys; sys.exit(ctypes.util.find_library("portaudio") is None)' 2>/dev/null
}

install_portaudio() {
    local cmd=""
    if [[ -e /run/ostree-booted ]] && have rpm-ostree; then
        cmd="rpm-ostree install portaudio"
    elif have dnf; then
        cmd="sudo dnf install -y portaudio"
    elif have apt-get; then
        cmd="sudo apt-get install -y libportaudio2"
    elif have pacman; then
        cmd="sudo pacman -S --needed portaudio"
    elif have zypper; then
        cmd="sudo zypper install -y libportaudio2"
    fi
    if [[ -z "$cmd" ]]; then
        warn "install the PortAudio library with your package manager, then restart the bridge:"
        warn "  systemctl --user restart ma-mpris-bridge"
        return
    fi
    warn "the PortAudio system library is missing (Sendspin needs it for audio output)"
    if ask "Install it now with: $cmd ?"; then
        if $cmd; then
            ok "PortAudio installed"
            if [[ "$cmd" == rpm-ostree* ]]; then
                warn "rpm-ostree: the library is available after the next reboot"
            fi
        else
            warn "installation failed - run it yourself: $cmd"
        fi
    else
        warn "skipped - install it later with: $cmd"
    fi
}

echo "${B}Music Assistant MPRIS bridge – installation${N}"
[[ $SENDSPIN == 1 ]] && echo "including the Sendspin player (this PC as a speaker)"

# ---------------------------------------------------------------- python
step "Python"
PY="$(find_python)" || fail "Python 3.13 or newer is required (found: $(python3 --version 2>&1))"
ok "$("$PY" --version) ($PY)"

# keep Sendspin when it was installed before
if [[ -x "$VENV/bin/python" ]] \
        && "$VENV/bin/python" -c 'import importlib.util, sys; sys.exit(importlib.util.find_spec("sendspin") is None)' 2>/dev/null; then
    SENDSPIN=1
fi

# ---------------------------------------------------------------- source
# the release matching the widget, else the latest release, else the development version
ARCHIVE="$REPO_URL/archive/refs/heads/main.tar.gz"
SOURCE="development version (main branch, not a release)"
LATEST=""
if have curl; then
    LATEST="$(curl -fsIL -o /dev/null -w '%{url_effective}' "$REPO_URL/releases/latest" 2>/dev/null)"
    [[ "$LATEST" == */releases/tag/* ]] && LATEST="${LATEST##*/}" || LATEST=""
fi
if [[ -n "$VERSION" ]] && have curl \
        && curl -fsIL -o /dev/null "$REPO_URL/archive/refs/tags/v$VERSION.tar.gz"; then
    ARCHIVE="$REPO_URL/archive/refs/tags/v$VERSION.tar.gz"
    SOURCE="release v$VERSION (matching the widget)"
elif [[ -n "$LATEST" ]]; then
    ARCHIVE="$REPO_URL/archive/refs/tags/$LATEST.tar.gz"
    SOURCE="latest release $LATEST"
fi
# for testing: install from another archive or a local checkout
if [[ -n "${MA_BRIDGE_ARCHIVE:-}" ]]; then
    ARCHIVE="$MA_BRIDGE_ARCHIVE"
    SOURCE="$ARCHIVE (MA_BRIDGE_ARCHIVE)"
fi
EXTRA=""
[[ $SENDSPIN == 1 ]] && EXTRA="[sendspin]"

# versions: what is installed now, and what the download contains
INSTALLED=""
[[ -x "$VENV/bin/ma-mpris-bridge" ]] && INSTALLED="$("$VENV/bin/ma-mpris-bridge" --version 2>/dev/null | awk '{print $2}')"
NEW=""
if [[ "$ARCHIVE" == "$REPO_URL"/archive/refs/*.tar.gz ]] && have curl; then
    REF="${ARCHIVE#"$REPO_URL"/archive/refs/*/}"; REF="${REF%.tar.gz}"
    NEW="$(curl -fsL "${REPO_URL/github.com/raw.githubusercontent.com}/$REF/bridge/pyproject.toml" 2>/dev/null \
        | sed -n 's/^version = "\(.*\)"/\1/p' | head -n1)"
fi
# prints "older" when $2 is an older version than $1
version_cmp() {
    "$PY" - "$1" "$2" <<'EOF' 2>/dev/null
import re, sys
def key(v):
    m = re.match(r"(\d+(?:\.\d+)*)(?:\.?(dev|a|b|rc)(\d*))?", v)
    nums = tuple(int(x) for x in m.group(1).split("."))
    pre = {"dev": 0, "a": 1, "b": 2, "rc": 3, None: 4}[m.group(2)]
    return nums + (0,) * (4 - len(nums)), pre, int(m.group(3) or 0)
print("older" if key(sys.argv[2]) < key(sys.argv[1]) else "")
EOF
}

# ---------------------------------------------------------------- confirm
step "This will"
WHAT="ma-mpris-bridge"; [[ $SENDSPIN == 1 ]] && WHAT="ma-mpris-bridge with the Sendspin player"
echo "  - install $WHAT${NEW:+ $NEW} from:"
echo "      $SOURCE"
if [[ -n "$INSTALLED" ]]; then
    echo "  - replace the installed version $INSTALLED"
fi
echo "    into $VENV"
echo "  - link the command $BIN_LINK"
echo "  - set up and start the autostart (systemd user service ma-mpris-bridge)"
[[ $SENDSPIN == 1 ]] && echo "  - check for the PortAudio library (installing it is asked separately)"
echo "  Nothing outside your home directory is changed without asking."
if [[ -n "$INSTALLED" && -n "$NEW" && "$(version_cmp "$INSTALLED" "$NEW")" == older ]]; then
    echo
    warn "${Y}${B}The download ($NEW) is OLDER than the installed version ($INSTALLED).${N}"
    warn "Continuing would downgrade the bridge and remove newer features."
    warn "If you installed a development version on purpose, answer N."
fi
echo
if ! ask "Continue?"; then
    echo
    echo "Cancelled - nothing was changed."
    finish 1
fi

# ---------------------------------------------------------------- install
step "ma-mpris-bridge"
if [[ ! -x "$VENV/bin/python" ]]; then
    "$PY" -m venv "$VENV" || fail "could not create $VENV"
    ok "virtual environment created: $VENV"
fi
"$VENV/bin/python" -m pip install --quiet --upgrade pip
echo "  downloading and installing - this can take a minute …"
"$VENV/bin/python" -m pip install --upgrade --progress-bar off \
        "ma-mpris-bridge$EXTRA @ $ARCHIVE#subdirectory=bridge" 2>&1 \
    | grep -v -e '^Requirement already satisfied' -e '^ *Downloading' -e '^Collecting' \
        -e '^ *Using cached' -e '^ *Building wheel' -e '^ *Created wheel' -e '^ *Stored in' \
        -e '^Successfully built' -e '^ *Installing build' -e '^ *Getting requirements' \
        -e '^ *Preparing metadata' -e '^ *━'
[[ ${PIPESTATUS[0]} == 0 ]] || fail "installation failed (see above)"
ok "$("$VENV/bin/ma-mpris-bridge" --version) installed"

if [[ $SENDSPIN == 1 ]] \
        && ! "$VENV/bin/python" -c 'import importlib.util, sys; sys.exit(importlib.util.find_spec("sendspin") is None)' 2>/dev/null; then
    fail "this version of the bridge has no Sendspin support yet ($SOURCE).
       Sendspin needs ma-mpris-bridge 0.3.0 or newer."
fi

mkdir -p "$(dirname "$BIN_LINK")"
ln -sfn "$VENV/bin/ma-mpris-bridge" "$BIN_LINK"
ok "command: $BIN_LINK"

# ---------------------------------------------------------------- sendspin
if [[ $SENDSPIN == 1 ]]; then
    step "Sendspin"
    ok "Sendspin $("$VENV/bin/python" -c 'import importlib.metadata as m; print(m.version("sendspin"))') installed"
    if portaudio_missing; then
        install_portaudio
    else
        ok "PortAudio found"
    fi
    ok "switch \"Play Music Assistant on this PC\" on in the widget settings to start the speaker"
fi

# ---------------------------------------------------------------- service
step "Autostart"
"$BIN_LINK" install-service || warn "could not set up the service (see above)"

step "Status"
# give the bridge a few seconds to connect
for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    "$BIN_LINK" status 2>/dev/null | grep -q "not connected\|not running" || break
done
"$BIN_LINK" status
finish 0
