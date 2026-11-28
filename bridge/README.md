# ma-mpris-bridge

Shows [Music Assistant](https://music-assistant.io) players as **MPRIS** media players on the Linux desktop. Media keys, the KDE Plasma and GNOME media controls, the lock screen, KDE Connect and `playerctl` then all control your Music Assistant speakers.

```bash
pipx install ma-mpris-bridge
ma-mpris-bridge run -v
```

Server address and token come from the settings of the companion **Music Assistant Plasma widget** (several widgets with different servers are supported). Without the widget, run `ma-mpris-bridge login` or set `server_url`/`token` in `~/.config/ma-mpris-bridge/config.toml`.

The bridge supports play/pause/stop/next/previous, seek and position, volume (group volume for groups), shuffle, repeat and full metadata with cover art. It reconnects automatically. By default it only shows players that are playing or paused, and hides speakers synced into a group.

**This PC as a speaker:** `pipx install "ma-mpris-bridge[sendspin]"` adds the [Sendspin](https://music-assistant.io/player-support/sendspin/) player (needs the PortAudio library). When it is switched on in the widget settings, the bridge runs it, so Music Assistant can play on the PC. `ma-mpris-bridge status` shows what is installed and running; `ma-mpris-bridge install-service` sets up the autostart; `ma-mpris-bridge audio-devices` lists the outputs the speaker can use (set in the widget settings).

A systemd user unit, the full configuration reference and the companion KDE Plasma widget are in the [project repository](https://github.com/redeye86/music-assistant-kde-control).

MIT licensed. This is a community project and is not affiliated with Music Assistant.
