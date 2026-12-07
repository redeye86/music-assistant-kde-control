# Music Assistant for KDE Plasma

Control your [Music Assistant](https://music-assistant.io) speakers from the Linux desktop. The project has two parts, and you can use them together or on their own:

| Part | What it does |
|---|---|
| **`ma-mpris-bridge`** (Python service) | Shows each Music Assistant player as a regular **MPRIS media player**. Media keys, Plasma's media controller in the system tray, the lock screen, KDE Connect and `playerctl` then all work with your Music Assistant speakers. It also works on GNOME and other desktops. |
| **Plasma widget** (QML plasmoid) | A panel or desktop widget for what MPRIS can't do: pick a room, browse and edit the **queue**, **group speakers**, set the volume per speaker, turn speakers on and off, and browse the **library** (favorites, recently played, artists, albums, tracks, playlists, radio) or **search**. |

You configure everything in one place, the **widget's settings dialog**. The bridge picks up server address and token from there automatically. Every widget instance has its own settings, so several widgets can control different Music Assistant servers, and the bridge connects to all of them. Neither part needs Home Assistant.

## Requirements

- A Music Assistant server (2.x; token authentication from 2.7 is supported)
- **Bridge:** Python ≥ 3.13, a D-Bus session (any Linux desktop), `pipx` recommended
- **Widget:** KDE Plasma 6.0 or newer, nothing else. It uses Music Assistant's HTTP API (`POST /api`), so no extra Qt modules are needed. This matters on image-based systems such as Bazzite or Kinoite.

## Access token

Since version 2.7, Music Assistant needs authentication. Both parts use a **long-lived token**. You can get one in either of two ways:

1. In the Music Assistant web interface (not Home Assistant), click your **profile picture at the bottom left → Profile** and create a long-lived token there, or
2. let the widget create one from your username and password (settings page **Connection** → "Create access token automatically by logging in…"). The password is used once and never stored.

> If Music Assistant runs as a Home Assistant add-on and you log in through Home Assistant, use option 1.

Plasma stores the token in plain text in the applet configuration (`~/.config/plasma-org.kde.plasma.desktop-appletsrc`), and the bridge reads it from there. Revoke it in Music Assistant if a machine is lost.

## Installation

**Widget from the KDE Store** ([store.kde.org/p/2383167](https://store.kde.org/p/2383167/)): right-click the panel, choose **Add Widgets… → Get New Widgets → Download New Plasma Widgets**, search for **Music Assistant** and install it. Then add it to the panel and open its settings: enter the server address and token on the **Connection** page, and install the bridge from the **Integration** page (see below).

**From source:**

```bash
git clone https://github.com/redeye86/music-assistant-kde-control
cd music-assistant-kde-control

make install-plasmoid    # installs/updates the widget via kpackagetool6
make install-bridge      # pipx install + systemd user unit + icon
systemctl --user enable --now ma-mpris-bridge
```

After installing from source, right-click the panel, choose **Add Widgets…**, add **Music Assistant**, and open its settings to enter the server address and token on the **Connection** page.

**Bridge from the widget:** if you only installed the widget (e.g. from a `.plasmoid` file), its settings page **Integration** shows whether the bridge and Sendspin are installed and running. Its **Install…** button opens a terminal window that installs the bridge into your home directory (`~/.local/share/ma-mpris-bridge`) and sets up its autostart. It shows what it will do and asks before it changes anything; it also warns before replacing a newer bridge with an older one. The same script is in the package: `plasmoid/package/contents/code/install-bridge.sh [--sendspin]`. The bridge waits until a widget is configured and connects within a few seconds. It also follows later changes and additional widgets.

You can also download a release `.plasmoid` and install it with **Add Widgets… → Get New Widgets → Install Widget From Local File…**, or install the bridge from PyPI with `pipx install ma-mpris-bridge`.

## The bridge

```
ma-mpris-bridge run [-v]         # what the systemd unit runs
ma-mpris-bridge players          # list the players of every configured server
ma-mpris-bridge status [--json]  # what is installed and running (used by the widget)
ma-mpris-bridge install-service  # write, enable and start the systemd user unit
ma-mpris-bridge audio-devices    # audio outputs for the local speaker (Sendspin)
ma-mpris-bridge install-krunner  # only the KRunner plugin (install-service includes it)
ma-mpris-bridge login [...]      # only for setups without the widget (see below)
```

**Where the server and token come from:** the bridge reads them from the settings of every Music Assistant widget and checks for changes every few seconds. Widgets that point to the same server share one connection. If you use the bridge without the widget (e.g. on GNOME), set `server_url` and `token` in the config file instead, or run `ma-mpris-bridge login`. This overrides the widget settings.

Optional configuration file `~/.config/ma-mpris-bridge/config.toml`:

```toml
# server_url = "http://192.168.1.10:8095"   # only without the widget
# token = "…"
players = []               # names or ids to expose; empty = all
exclude_players = []       # names or ids never exposed
hide_idle = true           # only show players that are playing/paused …
idle_timeout = 300         # … and keep them this many seconds after they stop
hide_group_members = true  # a group is controlled through its leader
```

`MA_SERVER_URL` and `MA_TOKEN` override the file.

Each exposed player appears as `org.mpris.MediaPlayer2.musicassistant.s<server-key>.p_<player_id>` with the identity "Music Assistant: <name>". The bridge supports play/pause/stop/next/previous, seeking (`Seek`/`SetPosition`), position, volume (group volume for groups), shuffle, repeat (`LoopStatus`), and full metadata including cover art. `Raise` opens the Music Assistant web UI. The bridge reconnects on its own after network loss or a server restart. Check its log with `journalctl --user -u ma-mpris-bridge -f`.

## The widget

- **Panel item:** title, play/pause and next buttons and a thin progress line (each can be turned off); left click opens the widget, middle click plays/pauses, the mouse wheel changes the volume, and the back/forward mouse buttons skip tracks
- **Now playing:** cover, title, artist and album, a star to mark the track as favorite, a seek bar, transport controls, shuffle/repeat and volume (the group volume for a group). The arrow button shrinks it to one line (cover, title, play/pause, next); while the library is open it starts small
- **Queue:** jump to any item, search it, drag tracks by their cover to reorder them, and use the menu of a track (or a right click) to play it now or next, move it up or down, or remove it; *Clear queue* empties it
- **Speakers:** every player with its state and volume (speakers playing in sync are framed together, with the group volume on top), power toggle, a *Join* checkbox to sync a speaker to the selected one, and *Move playback here* to hand the queue over to another speaker
- **Library:** playlists (the default), favorites, recently played, artists, albums, tracks and radio, plus search. Plain listings show a grid of covers or a list (button next to the categories). Click an artist, album or playlist to open it, a track or station to play it; while one is open, the search field searches inside it. The menu (or a right click) offers *play now*, *play next*, *add to queue* and *add to / remove from favorites*; *add to queue* is also a button on each row
- Automatically switches to the speaker that starts playing (optional)
- Translations: English, German

## KRunner

With the bridge running, KRunner (Alt+Space) finds tracks, albums, artists, playlists and radio stations of your Music Assistant library: just type a name (3 letters or more). Put **`ma`** in front (`ma daft punk`) to search the streaming providers too. Enter plays the result on the speaker selected in the widget (or on the one that is playing). The buttons next to a result play it next or add it to the queue. `ma pause`, `ma play`, `ma next`, `ma previous` and `ma stop` control that speaker.

The plugin is registered by `ma-mpris-bridge install-service` (also run by the installer); KRunner picks it up after its next start (log out and in, or `kquitapp6 krunner`). It can be switched off in the System Settings under *Search → Plasma Search*.

## Using this PC as a speaker

The widget and the bridge *control* Music Assistant. To also *play* on the desktop:

- **Quick:** open the Music Assistant web interface in a browser and play there. The browser tab becomes a player.
- **In the background, with the bridge:** install the bridge with the Sendspin extra (`pip install "ma-mpris-bridge[sendspin]"`, or the **Install Sendspin…** button on the widget's *Integration* settings page) and switch on **Play Music Assistant on this PC** there. The bridge then runs the official [Sendspin](https://music-assistant.io/player-support/sendspin/) player, restarts it if it stops, and renames it when you change the name. The PC shows up in Music Assistant like any other speaker and can be grouped with the others. The volume set in Music Assistant only changes this audio stream, not the main volume of the PC; pick the output device on the same settings page (*Automatic* follows the sound system), or move the stream in Plasma's volume applet. If the PC plays later than the other speakers (typically Bluetooth headphones, 150–300 ms), raise *Delay* there until they match.
- Sendspin needs the **PortAudio** system library (Fedora: `sudo dnf install portaudio`, Bazzite/Silverblue: `rpm-ostree install portaudio`, Debian/Ubuntu: `sudo apt install libportaudio2`). The installer offers to install it.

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
- `plasmoid/tests/test_maclient.py` runs the widget's API client (`MaClient.qml`) headless under PySide6 against the mock server.
- `plasmoid/tests/test_ui_smoke.py` loads the complete widget with small stand-ins for the Plasma/Kirigami modules to catch QML runtime errors. Set `UI_SCREENSHOT_DIR` to save screenshots.

To work on translations: `python tools/i18n.py extract` updates `plasmoid/translations/template.pot` and merges it into every `*.po`. `make translations` compiles them.

To try the widget without installing it: `plasmoidviewer -a plasmoid/package` (from the `plasma-sdk` package).

## Releasing

1. Bump the version in `bridge/pyproject.toml`, `bridge/src/ma_mpris_bridge/__init__.py` and `plasmoid/package/metadata.json`.
2. Tag `vX.Y.Z` and push. GitHub Actions builds the `.plasmoid`, the wheel and the sdist, creates a GitHub release and publishes to PyPI (trusted publishing must be configured once on pypi.org).
3. Upload the `.plasmoid` to the [KDE Store](https://store.kde.org) (category *Plasma 6 Widgets*).

## License

MIT. This is a community project and is not affiliated with the Music Assistant project.
