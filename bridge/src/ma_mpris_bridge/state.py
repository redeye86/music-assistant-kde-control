"""Pure mapping from Music Assistant player/queue state to MPRIS state.

Kept free of D-Bus so it can be unit tested in isolation.
"""

from __future__ import annotations

import hashlib
import time
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any

from music_assistant_models.enums import PlaybackState, PlayerFeature, RepeatMode

if TYPE_CHECKING:
    from music_assistant_models.player import Player, PlayerSource
    from music_assistant_models.player_queue import PlayerQueue

NO_TRACK = "/org/mpris/MediaPlayer2/TrackList/NoTrack"
TRACK_PATH_PREFIX = "/io/github/ma_mpris_bridge/track/"

_REPEAT_TO_LOOP = {
    RepeatMode.OFF: "None",
    RepeatMode.ONE: "Track",
    RepeatMode.ALL: "Playlist",
}
LOOP_TO_REPEAT = {v: k for k, v in _REPEAT_TO_LOOP.items()}


@dataclass
class MprisState:
    """Snapshot of everything the MPRIS Player interface exposes."""

    playback_status: str = "Stopped"
    loop_status: str = "None"
    shuffle: bool = False
    volume: float = 0.0
    can_go_next: bool = False
    can_go_previous: bool = False
    can_play: bool = False
    can_pause: bool = False
    can_seek: bool = False
    can_control: bool = True
    # metadata as {key: (dbus signature, value)}
    metadata: dict[str, tuple[str, Any]] = field(default_factory=dict)
    # position in microseconds at `position_timestamp`, advancing while playing
    position_us: int = 0
    position_timestamp: float = 0.0
    rate: float = 1.0

    @property
    def track_id(self) -> str:
        entry = self.metadata.get("mpris:trackid")
        return entry[1] if entry else NO_TRACK

    @property
    def length_us(self) -> int:
        entry = self.metadata.get("mpris:length")
        return entry[1] if entry else 0

    def current_position_us(self, now: float | None = None) -> int:
        pos = self.position_us
        if self.playback_status == "Playing" and self.position_timestamp:
            now = time.time() if now is None else now
            pos += int(max(0.0, now - self.position_timestamp) * 1_000_000 * self.rate)
        if self.length_us:
            pos = min(pos, self.length_us)
        return max(0, pos)


def active_queue(player: Player, queues: dict[str, PlayerQueue]) -> PlayerQueue | None:
    """Return the Music Assistant queue currently feeding this player (if any)."""
    for queue_id in (player.active_source, player.player_id):
        if queue_id and (queue := queues.get(queue_id)) and queue.active:
            return queue
    return None


def active_source(player: Player) -> PlayerSource | None:
    if not player.active_source:
        return None
    for source in player.source_list:
        if source.id == player.active_source:
            return source
    return None


def track_object_path(key: str) -> str:
    digest = hashlib.sha1(key.encode(), usedforsecurity=False).hexdigest()[:16]
    return TRACK_PATH_PREFIX + digest


def absolute_url(url: str | None, server_url: str) -> str | None:
    if not url:
        return None
    if url.startswith(("http://", "https://", "file://", "data:")):
        return url
    return server_url.rstrip("/") + "/" + url.lstrip("/")


def _playback_status(state: PlaybackState) -> str:
    if state == PlaybackState.PLAYING:
        return "Playing"
    if state == PlaybackState.PAUSED:
        return "Paused"
    return "Stopped"


def uses_group_volume(player: Player) -> bool:
    return len(player.group_members) > 1 and player.group_volume is not None


def build_state(
    player: Player,
    queue: PlayerQueue | None,
    server_url: str,
    now: float | None = None,
) -> MprisState:
    """Translate a Music Assistant player (+ its active queue) into an MprisState."""
    now = time.time() if now is None else now
    st = MprisState()
    st.playback_status = _playback_status(player.playback_state)
    features = player.supported_features
    source = active_source(player)

    # ---- volume
    if uses_group_volume(player):
        st.volume = (player.group_volume or 0) / 100
    else:
        st.volume = (player.volume_level or 0) / 100

    # ---- metadata
    media = player.current_media
    duration = 0
    if media is not None:
        title = media.title
        artist = media.artist
        album = media.album
        image = media.image_url
        duration = media.duration or 0
        key = media.queue_item_id or media.uri
        # radio streams often carry "Artist - Title" as stream title without artist
        if title and not artist and " - " in title:
            artist, title = title.split(" - ", 1)
        md: dict[str, tuple[str, Any]] = {"mpris:trackid": ("o", track_object_path(key))}
        if title:
            md["xesam:title"] = ("s", title)
        if artist:
            md["xesam:artist"] = ("as", [artist])
        if album:
            md["xesam:album"] = ("s", album)
        if media.album_artist:
            md["xesam:albumArtist"] = ("as", [media.album_artist])
        if duration:
            md["mpris:length"] = ("x", int(duration * 1_000_000))
        if art := absolute_url(image, server_url):
            md["mpris:artUrl"] = ("s", art)
        if media.uri:
            md["xesam:url"] = ("s", media.uri)
        st.metadata = md

    # ---- position
    elapsed: float | None = None
    stamp: float | None = None
    if queue is not None:
        elapsed, stamp = queue.elapsed_time, queue.elapsed_time_last_updated
    elif player.elapsed_time is not None:
        elapsed, stamp = player.elapsed_time, player.elapsed_time_last_updated
    elif media is not None and media.elapsed_time is not None:
        elapsed, stamp = media.elapsed_time, media.elapsed_time_last_updated
    st.position_us = int((elapsed or 0) * 1_000_000)
    st.position_timestamp = stamp or now
    if queue is not None:
        st.rate = queue.playback_speed or 1.0

    # ---- capabilities, shuffle & repeat
    has_media = media is not None
    if queue is not None:
        st.can_play = queue.items > 0 or has_media
        st.can_pause = has_media
        st.can_go_next = queue.items > 0
        st.can_go_previous = queue.items > 0
        st.can_seek = has_media and duration > 0
        st.shuffle = queue.shuffle_enabled
        st.loop_status = _REPEAT_TO_LOOP.get(queue.repeat_mode, "None")
    elif source is not None and not source.passive:
        st.can_play = source.can_play_pause or has_media
        st.can_pause = source.can_play_pause
        st.can_go_next = source.can_next_previous
        st.can_go_previous = source.can_next_previous
        st.can_seek = source.can_seek and duration > 0
        st.shuffle = bool(source.shuffle_enabled)
        st.loop_status = _REPEAT_TO_LOOP.get(source.repeat_mode or RepeatMode.OFF, "None")
    else:
        st.can_play = has_media
        st.can_pause = has_media and PlayerFeature.PAUSE in features
        st.can_go_next = has_media and PlayerFeature.NEXT_PREVIOUS in features
        st.can_go_previous = st.can_go_next
        st.can_seek = has_media and PlayerFeature.SEEK in features and duration > 0
    if not player.available:
        st.can_play = st.can_pause = st.can_go_next = st.can_go_previous = st.can_seek = False
    return st


def supports_shuffle_repeat(player: Player, queue: PlayerQueue | None) -> bool:
    if queue is not None:
        return True
    source = active_source(player)
    return bool(source and (source.can_shuffle or source.can_repeat))
