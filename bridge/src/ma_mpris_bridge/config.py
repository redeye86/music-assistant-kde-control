"""Configuration handling for ma-mpris-bridge.

Server address and token normally come from the **Plasma widget's settings** (stored by
Plasma in ``plasma-org.kde.plasma.desktop-appletsrc``), so there is a single place to
configure them. They can be overridden, in this order of precedence, by the environment
variables ``MA_SERVER_URL``/``MA_TOKEN`` and by ``server_url``/``token`` in
``$XDG_CONFIG_HOME/ma-mpris-bridge/config.toml`` (which also holds the other options).
"""

from __future__ import annotations

import json
import os
import re
import tomllib
from dataclasses import dataclass, field, fields
from pathlib import Path

APP_NAME = "ma-mpris-bridge"
WIDGET_PLUGIN_ID = "io.github.redeye86.musicassistant"


def _config_home() -> Path:
    return Path(os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config"))


def default_config_path() -> Path:
    return _config_home() / APP_NAME / "config.toml"


def status_path() -> Path:
    """Where the running bridge writes its status (read by `ma-mpris-bridge status`)."""
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/tmp/{APP_NAME}-{os.getuid()}"
    return Path(runtime) / APP_NAME / "status.json"


def default_appletsrc_path() -> Path:
    return _config_home() / "plasma-org.kde.plasma.desktop-appletsrc"


@dataclass(frozen=True)
class Credentials:
    server_url: str
    token: str
    source: str  # human readable origin, for logging


_GROUP_RE = re.compile(r"^\[(.+)\]\s*$")
_ESCAPES = {"s": " ", "t": "\t", "n": "\n", "r": "\r", "\\": "\\"}


def _kconfig_unescape(value: str) -> str:
    out, i = [], 0
    while i < len(value):
        ch = value[i]
        if ch == "\\" and i + 1 < len(value):
            nxt = value[i + 1]
            if nxt == "x" and i + 3 < len(value):
                out.append(chr(int(value[i + 2 : i + 4], 16)))
                i += 4
                continue
            out.append(_ESCAPES.get(nxt, nxt))
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def parse_kconfig(text: str) -> dict[str, dict[str, str]]:
    """Parse a KConfig file into {"[A][B]": {key: value}} (group names keep their brackets)."""
    groups: dict[str, dict[str, str]] = {}
    current: dict[str, str] | None = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m = _GROUP_RE.match(line)
        if m and line.startswith("["):
            current = groups.setdefault(line, {})
            continue
        if current is None or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        if "[" in key:  # localized key like Name[de]
            continue
        current[key.removesuffix("[$e]").strip()] = _kconfig_unescape(value.strip())
    return groups


def widget_credentials_all(path: Path | None = None) -> list[Credentials]:
    """Server URL + token of every configured Music Assistant widget (one entry per server).

    Each widget instance has its own settings, so several widgets may point to different
    servers. Widgets pointing to the same server are merged (the first token wins).
    """
    path = path or default_appletsrc_path()
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    groups = parse_kconfig(text)
    found: dict[str, Credentials] = {}
    for name, entries in groups.items():
        if entries.get("plugin") != WIDGET_PLUGIN_ID:
            continue
        general = groups.get(name + "[Configuration][General]", {})
        url = general.get("serverUrl", "").strip().rstrip("/")
        token = general.get("token", "").strip()
        if not url or not token:
            continue
        if "://" not in url:
            url = "http://" + url
        found.setdefault(url, Credentials(url, token, "Plasma widget settings"))
    return list(found.values())


@dataclass(frozen=True)
class SpeakerSettings:
    """'This PC as a speaker' (Sendspin) as set in the widget settings."""

    enabled: bool = False
    name: str = ""
    # audio output for sendspin --audio-device; empty = the default (sound server)
    device: str = ""
    # delay of the sound output in ms, 0-5000 (sendspin --output-delay-ms): Sendspin plays
    # this much earlier so that e.g. Bluetooth headphones line up with the other speakers
    delay_ms: int = 0


def _int(value: str) -> int:
    try:
        return max(0, min(5000, int(value.strip() or 0)))
    except ValueError:
        return 0


def widget_speaker_settings(path: Path | None = None) -> SpeakerSettings:
    """The local speaker settings of the first widget that has it switched on."""
    path = path or default_appletsrc_path()
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return SpeakerSettings()
    groups = parse_kconfig(text)
    for name, entries in groups.items():
        if entries.get("plugin") != WIDGET_PLUGIN_ID:
            continue
        general = groups.get(name + "[Configuration][General]", {})
        if general.get("localSpeaker", "").strip().lower() == "true":
            return SpeakerSettings(
                True,
                general.get("localSpeakerName", "").strip(),
                general.get("localSpeakerDevice", "").strip(),
                _int(general.get("localSpeakerDelay", "0")),
            )
    return SpeakerSettings()


def widget_last_players(server_url: str, path: Path | None = None) -> list[str]:
    """The speakers last selected in the widgets that point to this server."""
    path = path or default_appletsrc_path()
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    groups = parse_kconfig(text)
    wanted = server_url.rstrip("/")
    out = []
    for name, entries in groups.items():
        if entries.get("plugin") != WIDGET_PLUGIN_ID:
            continue
        general = groups.get(name + "[Configuration][General]", {})
        url = general.get("serverUrl", "").strip().rstrip("/")
        if "://" not in url:
            url = "http://" + url
        player = general.get("lastPlayer", "").strip()
        if player and url == wanted:
            out.append(player)
    return out


def widget_credentials(path: Path | None = None) -> Credentials | None:
    """Credentials of the first configured widget, if any."""
    all_creds = widget_credentials_all(path)
    return all_creds[0] if all_creds else None


@dataclass
class Config:
    server_url: str = "http://localhost:8095"
    token: str = ""
    # Player names or ids to expose. Empty list = all players.
    players: list[str] = field(default_factory=list)
    # Player names or ids that are never exposed.
    exclude_players: list[str] = field(default_factory=list)
    # Only expose players that are playing or paused (plus a grace period after stopping).
    hide_idle: bool = True
    # Seconds an idle player stays visible after playback stopped (only with hide_idle).
    idle_timeout: int = 300
    # Hide players that are synced to (members of) another player - the group leader controls them.
    hide_group_members: bool = True

    @classmethod
    def load(cls, path: Path | None = None) -> Config:
        path = path or default_config_path()
        data: dict = {}
        if path.exists():
            with path.open("rb") as fh:
                data = tomllib.load(fh)
        known = {f.name for f in fields(cls)}
        unknown = set(data) - known
        if unknown:
            raise ValueError(f"Unknown option(s) in {path}: {', '.join(sorted(unknown))}")
        cfg = cls(**data)
        if env_url := os.environ.get("MA_SERVER_URL"):
            cfg.server_url = env_url
        if env_token := os.environ.get("MA_TOKEN"):
            cfg.token = env_token
        cfg.server_url = cfg.server_url.rstrip("/")
        return cfg

    def credentials_list(self, appletsrc: Path | None = None) -> list[Credentials]:
        """All servers to connect to: env/config file if set, otherwise every widget's."""
        if self.token:
            return [Credentials(self.server_url, self.token, "ma-mpris-bridge config/environment")]
        return widget_credentials_all(appletsrc)

    def credentials(self, appletsrc: Path | None = None) -> Credentials | None:
        found = self.credentials_list(appletsrc)
        return found[0] if found else None

    def save(self, path: Path | None = None) -> Path:
        path = path or default_config_path()
        path.parent.mkdir(parents=True, exist_ok=True)
        lines = ["# ma-mpris-bridge configuration", ""]
        for f in fields(self):
            # json.dumps produces valid TOML for str, bool, int and list[str]
            lines.append(f"{f.name} = {json.dumps(getattr(self, f.name))}")
        # the file contains an access token: create it private
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write("\n".join(lines) + "\n")
        os.chmod(path, 0o600)
        return path
