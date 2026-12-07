# Changelog

## 0.5.0 – 2026-12-07

- The widget is in the KDE Store: https://store.kde.org/p/2383167/
- Setting "Playing indicator" (General → Panel): the bouncing bars in the panel and the
  queue can be replaced by static bars or switched off, for less distraction. While paused,
  the bars lie flat in the accent colour instead of grey.
- Settings: server address and token are on their own page **Connection**. Creating a
  token from username and password moved into a dialog (button next to the token field,
  separated as the alternative to pasting a token).

## 0.4.1 – 2026-11-30

- The widget's plugin id is now `io.github.redeye86.musicassistant` (was
  `music-assistant-kde-control`): remove the old widget and add it again.
- New logo (`assets/`), also used as the bridge icon.
- The bridge is published on PyPI: `pipx install ma-mpris-bridge`.

## 0.4.0 – 2026-11-30

- KRunner plugin (part of the bridge): KRunner (Alt+Space) finds tracks, albums, artists,
  playlists and radio of the Music Assistant library (`ma <search>` also searches the
  streaming providers) and plays them on the speaker selected in the widget; the
  actions play next / add to queue; `ma pause`, `ma next`, `ma previous`, `ma stop`.
  Installed by `ma-mpris-bridge install-service` (or `install-krunner`).
- Queue: reorder tracks by drag & drop (handle on the cover).
- Speakers: speakers playing in sync are shown together in a frame, with the volume of the
  whole group in its header.
- The player in the popup can shrink to one line (cover, title, play/pause, next, progress);
  it does so by default while the library is open. Remembered separately for the library
  and the other tabs.
- Bridge: `install-krunner` command.

## 0.3.0 – 2026-11-28

First release after 0.1.0 (0.2.0 was not published separately; its changes are listed here too).

- This PC as a speaker: the bridge can run the Sendspin player (`ma-mpris-bridge[sendspin]`),
  switched on and named in the widget settings; it restarts the player if it stops. The
  volume set in Music Assistant only changes this stream.
- New settings page *Integration*: shows whether the bridge, Sendspin and PortAudio are
  installed and running and whether the PC is listed as a speaker in Music Assistant, with
  buttons that open a terminal running the installer (`contents/code/install-bridge.sh`).
- Output device for the local speaker (automatic, PipeWire, PulseAudio or a sound card listed
  by the new bridge command `audio-devices`) and its output delay, to line up e.g.
  Bluetooth headphones with the other speakers.
- The installer asks before it changes anything, shows the version it would download and warns
  before replacing a newer installed bridge with an older one.
- Library: the search field searches inside an opened playlist, album or artist; "Add to
  queue" buttons on the rows and in the header of an opened item.
- Queue: search, a menu per track (play now, play next, move up/down, remove; also right
  click) and "Clear queue".
- Bridge: `status [--json]`, `install-service` and `audio-devices [--json]` commands.

- The widget uses the HTTP API, so no QtWebSockets module is required (e.g. Bazzite).
- The widget settings are the single place to configure server and token; the bridge reads
  them from every widget instance (multiple servers supported) and follows changes.
- Popup redesign: dark ground tinted with the colors of the current artwork (palette from
  Music Assistant, or read from the cover), large cover, round transport buttons, segmented tabs, restyled queue,
  speakers and library lists.
- Panel: animated equalizer icon, title (optionally artist), play/pause + next buttons and a
  thin progress line while a track is loaded (also paused/stopped); vertical panels show the icon and the progress line.
- Library: browse the whole library (playlists by default, artists, albums, tracks, radio) and
  recently played items besides favorites, as a grid of covers or a list (switchable); open artists, albums and playlists; a track inside an
  album or playlist plays it from that track. Context menu (also right click): play now,
  play next, add to queue, add to / remove from favorites.
- Star button to add the current track to the favorites.
- Speakers: "Move playback here" transfers the queue of the selected speaker to another one.
- Optional system notification on track changes (selected speaker or all speakers).
- Settings page points to the Music Assistant web player and Sendspin for using the PC
  itself as a speaker.
- Fixed queue thumbnails (only sizes the server accepts are requested), no horizontal
  scroll bars in the lists, more padding in the popup and the panel item.

## 0.1.0 – 2026-11-27

- `ma-mpris-bridge`: Music Assistant players as MPRIS players (metadata, cover art, seek,
  volume/group volume, shuffle, repeat), idle/group filtering, automatic reconnect,
  `login` / `players` commands, systemd user unit.
- Plasma 6 widget: now playing, queue, speakers with grouping/volume/power, favorites and
  search, token login from the settings page, German translation.
