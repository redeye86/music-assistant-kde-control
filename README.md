# Music Assistant for KDE Plasma

Control your [Music Assistant](https://music-assistant.io) speakers from the Linux desktop. The project has two parts, and you can use them together or on their own:

| Part | What it does |
|---|---|
| **`ma-mpris-bridge`** (Python service) | Shows each Music Assistant player as a regular **MPRIS media player**. Media keys, Plasma's media controller in the system tray, the lock screen, KDE Connect and `playerctl` then all work with your Music Assistant speakers. It also works on GNOME and other desktops. |
| **Plasma widget** (QML plasmoid) | A panel or desktop widget for what MPRIS can't do: pick a room, browse and edit the **queue**, **group speakers**, set the volume per speaker, turn speakers on and off, and play **favorites** or anything from **search**. |

Both talk to Music Assistant directly through its WebSocket API. Neither needs Home Assistant.

## Requirements

- A Music Assistant server (2.x; token authentication from 2.7 is supported)
- **Bridge:** Python ≥ 3.13, a D-Bus session (any Linux desktop), `pipx` recommended
- **Widget:** KDE Plasma 6.0 or newer plus the Qt 6 WebSockets QML module:
  - Fedora: `sudo dnf install qt6-qtwebsockets`
  - Arch: `sudo pacman -S qt6-websockets`
  - Debian/Ubuntu: `sudo apt install qml6-module-qtwebsockets`
  - openSUSE: `sudo zypper install qt6-websockets-imports`

## Access token

Since version 2.7, Music Assistant needs authentication. Both parts use a **long-lived token**. You can get one in either of two ways:

1. In the Music Assistant web interface (not Home Assistant), click your **profile picture at the bottom left → Profile** and create a long-lived token there, or
2. let the bridge (`ma-mpris-bridge login`) or the widget's settings page create one from your username and password. The password is used once and never stored.

> If Music Assistant runs as a Home Assistant add-on and you log in through Home Assistant, use option 1.

The token is stored in plain text: in `~/.config/ma-mpris-bridge/config.toml` (mode 600) for the bridge, and in the Plasma applet configuration for the widget. Revoke it in Music Assistant if a machine is lost.

## Installation

```bash
git clone https://github.com/redeye86/music-assistant-kde-control
cd music-assistant-kde-control

make install-bridge      # pipx install + systemd user unit + icon
ma-mpris-bridge login    # asks for server URL and username/password (or --token)
systemctl --user enable --now ma-mpris-bridge

make install-plasmoid    # installs/updates the widget via kpackagetool6
```

Then right-click the panel, choose **Add Widgets…**, add **Music Assistant**, and open its settings to enter the server address and token.

You can also download a release `.plasmoid` and install it with **Add Widgets… → Get New Widgets → Install Widget From Local File…**, or install the bridge from PyPI with `pipx install ma-mpris-bridge`.

## The bridge

```
ma-mpris-bridge login [--server URL] [--username NAME | --token TOKEN]
ma-mpris-bridge players          # list players and whether they are exposed
ma-mpris-bridge run [-v]         # what the systemd unit runs
```

Configuration file `~/.config/ma-mpris-bridge/config.toml`:

```toml
server_url = "http://192.168.1.10:8095"
token = "…"
players = []               # names or ids to expose; empty = all
exclude_players = []       # names or ids never exposed
hide_idle = true           # only show players that are playing/paused …
idle_timeout = 300         # … and keep them this many seconds after they stop
hide_group_members = true  # a group is controlled through its leader
```

`MA_SERVER_URL` and `MA_TOKEN` override the file.

Each exposed player appears as `org.mpris.MediaPlayer2.musicassistant.p_<player_id>` with the identity "Music Assistant: <name>". The bridge supports play/pause/stop/next/previous, seeking (`Seek`/`SetPosition`), position, volume (group volume for groups), shuffle, repeat (`LoopStatus`), and full metadata including cover art. `Raise` opens the Music Assistant web UI. The bridge reconnects on its own after network loss or a server restart. Check its log with `journalctl --user -u ma-mpris-bridge -f`.

## The widget

- **Panel icon:** left click opens the widget, middle click plays/pauses, the mouse wheel changes the volume, and the back/forward mouse buttons skip tracks
- **Now playing:** cover, title, artist and album, a seek bar, transport controls, shuffle/repeat and volume (the group volume for a group)
- **Queue:** jump to any item, remove items
- **Speakers:** every player with its state and volume, power toggle, and a *Join* checkbox to sync a speaker to the selected one
- **Library:** favorite radio stations, playlists and albums, plus search. Click to play, or use the buttons to *play next* or *add to queue*
- Automatically switches to the speaker that starts playing (optional)
- Translations: English, German

## Development

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -e "./bridge[test]" PySide6

make mock      # fake Music Assistant on :8095 (token "devtoken", login admin/secret)
make test      # bridge unit + D-Bus end-to-end tests, headless QML tests
make lint
```

How the tests work:

- `bridge/tests/test_e2e.py` starts a private `dbus-daemon`, the mock server and the bridge, then drives everything through real D-Bus calls.
- `plasmoid/tests/test_maclient.py` runs the widget's WebSocket client (`MaClient.qml`) headless under PySide6 against the mock server.
- `plasmoid/tests/test_ui_smoke.py` loads the complete widget with small stand-ins for the Plasma/Kirigami modules to catch QML runtime errors. Set `UI_SCREENSHOT_DIR` to save screenshots.

To work on translations: `python tools/i18n.py extract` updates `plasmoid/translations/template.pot` and merges it into every `*.po`. `make translations` compiles them.

To try the widget without installing it: `plasmoidviewer -a plasmoid/package` (from the `plasma-sdk` package).

## Releasing

1. Bump the version in `bridge/pyproject.toml`, `bridge/src/ma_mpris_bridge/__init__.py` and `plasmoid/package/metadata.json`.
2. Tag `vX.Y.Z` and push. GitHub Actions builds the `.plasmoid`, the wheel and the sdist, creates a GitHub release and publishes to PyPI (trusted publishing must be configured once on pypi.org).
3. Upload the `.plasmoid` to the [KDE Store](https://store.kde.org) (category *Plasma 6 Widgets*).

## License

MIT. This is a community project and is not affiliated with the Music Assistant project.
