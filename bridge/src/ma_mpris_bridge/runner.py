"""KRunner plugin: search Music Assistant and play from Alt+Space.

KRunner talks to D-Bus runners through the ``org.kde.krunner1`` interface. The plugin
description (``ma-mpris-bridge.desktop`` in ``~/.local/share/krunner/dbusplugins``) is
written by ``ma-mpris-bridge install-service``.

Every query (3+ letters) searches the Music Assistant library; with the prefix ``ma``
(``ma daft punk``) the streaming providers are searched too, and ``ma pause``,
``ma next`` … control the speaker. Music plays on the speaker selected in the widget, else on one that is playing.

Note: no ``from __future__ import annotations`` here - dbus-fast reads the D-Bus
signatures from the (string) annotations at runtime.
"""

import asyncio
import logging
import os
import time
from collections.abc import Callable
from typing import TYPE_CHECKING, Any

from dbus_fast import Variant
from dbus_fast.aio import MessageBus
from dbus_fast.constants import NameFlag, RequestNameReply
from dbus_fast.service import ServiceInterface, method
from music_assistant_models.enums import PlaybackState

from .config import widget_last_players

if TYPE_CHECKING:
    from music_assistant_client import MusicAssistantClient
    from music_assistant_models.player import Player

LOGGER = logging.getLogger(__name__)

BUS_NAME = "io.github.redeye86.MaMprisBridge.Runner"
OBJECT_PATH = "/runner"
PREFIX = "ma "
# without the prefix only the library is searched, from this many letters on
MIN_LETTERS = 3

DESKTOP_FILE = f"""[Desktop Entry]
Name=Music Assistant
Name[de]=Music Assistant
Comment=Search Music Assistant and play on your speakers (ma <search>, ma pause, ma next)
Comment[de]=Music Assistant durchsuchen und auf deinen Lautsprechern abspielen (ma <Suche>, ma pause, ma next)
Type=Service
Icon=media-playback-start
X-KDE-PluginInfo-Author=music-assistant-kde-control
X-KDE-PluginInfo-Name=ma-mpris-bridge
X-KDE-PluginInfo-Version=1.0
X-KDE-PluginInfo-License=MIT
X-KDE-PluginInfo-EnabledByDefault=true
X-Plasma-API=DBus
X-Plasma-DBusRunner-Service={BUS_NAME}
X-Plasma-DBusRunner-Path={OBJECT_PATH}
X-Plasma-Request-Actions-Once=true
X-Plasma-Runner-Min-Letter-Count=2
X-Plasma-Runner-Syntaxes=:q:,ma :q:,ma pause,ma next
X-Plasma-Runner-Syntax-Descriptions=Searches your Music Assistant library for :q:,Also searches the streaming providers,Pauses or resumes the speaker,Skips to the next track
"""

# KRunner match types (KRunner::QueryMatch: PossibleMatch = 30, ExactMatch = 100)
POSSIBLE_MATCH = 30
CACHE_SECONDS = 30.0
EXACT_MATCH = 100

_GERMAN = {
    "Play next": "Als Nächstes abspielen",
    "Add to queue": "Zur Warteschlange hinzufügen",
    "Track": "Titel",
    "Album": "Album",
    "Artist": "Künstler",
    "Playlist": "Playlist",
    "Radio": "Radio",
    "Pause": "Pause",
    "Play": "Abspielen",
    "Stop": "Stopp",
    "Next track": "Nächster Titel",
    "Previous track": "Vorheriger Titel",
    "on {}": "auf {}",
    "No speaker found": "Kein Lautsprecher gefunden",
}


def _t(text: str) -> str:
    lang = os.environ.get("LANGUAGE") or os.environ.get("LC_ALL") or os.environ.get("LANG") or ""
    return _GERMAN.get(text, text) if lang.startswith("de") else text


# keyword -> (command, label, icon)
COMMANDS: dict[str, tuple[str, str, str]] = {
    "play": ("play", "Play", "media-playback-start"),
    "pause": ("play_pause", "Pause", "media-playback-pause"),
    "stop": ("stop", "Stop", "media-playback-stop"),
    "next": ("next", "Next track", "media-skip-forward"),
    "previous": ("previous", "Previous track", "media-skip-backward"),
    "prev": ("previous", "Previous track", "media-skip-backward"),
    # German
    "weiter": ("next", "Next track", "media-skip-forward"),
    "zurück": ("previous", "Previous track", "media-skip-backward"),
    "stopp": ("stop", "Stop", "media-playback-stop"),
}

_KINDS = (
    ("tracks", "track", "Track", "audio-x-generic"),
    ("albums", "album", "Album", "media-album-cover"),
    ("artists", "artist", "Artist", "view-media-artist"),
    ("playlists", "playlist", "Playlist", "view-media-playlist"),
    ("radio", "radio", "Radio", "radio"),
)


def _get(obj: Any, key: str, default: Any = None) -> Any:
    if isinstance(obj, dict):
        return obj.get(key, default)
    return getattr(obj, key, default)


class Target:
    """A connected server and the speaker on it that the runner plays on."""

    def __init__(self, client: "MusicAssistantClient", server_url: str) -> None:
        self.client = client
        self.server_url = server_url

    def player(self) -> "Player | None":
        players = [p for p in self.client.players if p.available and p.enabled and not p.hide_in_ui]
        if not players:
            return None
        by_id = {p.player_id: p for p in players}
        chosen = None
        for pid in widget_last_players(self.server_url):
            if pid in by_id:
                chosen = by_id[pid]
                break
        if chosen is None:
            playing = [p for p in players if p.playback_state == PlaybackState.PLAYING]
            chosen = (playing or sorted(players, key=lambda p: p.name.casefold()))[0]
        # a speaker in a group plays through the group leader
        if chosen.synced_to and chosen.synced_to in by_id:
            chosen = by_id[chosen.synced_to]
        return chosen


class KRunnerInterface(ServiceInterface):
    """``org.kde.krunner1``."""

    def __init__(self, targets: Callable[[], list[Target]]) -> None:
        super().__init__("org.kde.krunner1")
        self._targets = targets
        self.limit = 5
        # KRunner asks again for every letter typed (and again for the same text)
        self._cache: dict[tuple[str, str, bool], tuple[float, list[list[Any]]]] = {}

    # ------------------------------------------------------------------ logic
    @staticmethod
    def parse(query: str) -> tuple[str, bool]:
        """(search text, whether it had the ``ma`` prefix)."""
        q = query.strip()
        low = q.casefold()
        if low == "ma":
            return "", True
        if low.startswith(PREFIX):
            return q[len(PREFIX) :].strip(), True
        return q, False

    async def matches(self, query: str) -> list[list[Any]]:
        text, prefixed = self.parse(query)
        if not prefixed and len(text) < MIN_LETTERS:
            return []
        targets = self._targets()
        if not targets:
            return []
        out: list[list[Any]] = []
        for target in targets:
            key = target.server_url
            player = target.player()
            where = _t("on {}").format(player.name) if player else _t("No speaker found")
            # commands: "ma pause", "ma ne" ...
            low = text.casefold()
            if prefixed and low and player is not None:
                seen = set()
                for word, (cmd, label, icon) in COMMANDS.items():
                    if word.startswith(low) and cmd not in seen:
                        seen.add(cmd)
                        out.append(
                            [
                                f"cmd|{key}|{cmd}",
                                _t(label),
                                icon,
                                EXACT_MATCH if word == low else POSSIBLE_MATCH,
                                1.0 if word == low else 0.8,
                                {"subtext": Variant("s", where), "actions": Variant("as", [])},
                            ]
                        )
            if len(text) < 2 or player is None:
                continue
            out.extend(await self._search(target, text, where, library_only=not prefixed))
        return out

    async def _search(
        self, target: Target, text: str, where: str, library_only: bool
    ) -> list[list[Any]]:
        key = (target.server_url, text.casefold(), library_only)
        cached = self._cache.get(key)
        if cached and time.monotonic() - cached[0] < CACHE_SECONDS:
            return cached[1]
        result = await self._query(target, text, library_only)
        out = self._to_matches(target, result, where, library_only)
        if result is not None:
            self._cache[key] = (time.monotonic(), out)
            while len(self._cache) > 64:
                self._cache.pop(next(iter(self._cache)))
        return out

    async def _query(self, target: Target, text: str, library_only: bool) -> Any:
        try:
            result = await target.client.send_command(
                "music/search",
                search_query=text,
                media_types=[kind for _key, kind, _l, _i in _KINDS],
                limit=self.limit,
                library_only=library_only,
            )
        except Exception as err:  # noqa: BLE001 - a failing server must not break KRunner
            LOGGER.warning("KRunner search on %s failed: %s", target.server_url, err)
            return None
        return result

    def _to_matches(
        self, target: Target, result: Any, where: str, library_only: bool
    ) -> list[list[Any]]:
        out: list[list[Any]] = []
        if result is None:
            return out
        # without the prefix, KRunner shows us among apps, files …: rank a bit lower
        top = 0.6 if library_only else 0.7
        for order, (key, _kind, label, icon) in enumerate(_KINDS):
            for pos, item in enumerate(_get(result, key, None) or []):
                uri = _get(item, "uri")
                name = _get(item, "name")
                if not uri or not name:
                    continue
                artists = ", ".join(_get(a, "name", "") for a in (_get(item, "artists") or []))
                sub = " · ".join(x for x in (_t(label), artists, where) if x)
                out.append(
                    [
                        f"play|{target.server_url}|{uri}",
                        name,
                        icon,
                        POSSIBLE_MATCH,
                        # best of each kind first, tracks before albums before artists …
                        max(0.1, top - pos * 0.08 - order * 0.02),
                        {"subtext": Variant("s", sub), "category": Variant("s", "Music Assistant")},
                    ]
                )
        return out

    async def run(self, match_id: str, action_id: str) -> None:
        kind, _, rest = match_id.partition("|")
        url, _, arg = rest.partition("|")
        target = next((t for t in self._targets() if t.server_url == url), None)
        if target is None:
            return
        player = target.player()
        if player is None:
            return
        if kind == "cmd":
            await target.client.send_command(f"players/cmd/{arg}", player_id=player.player_id)
        elif kind == "play":
            option = {"next": "next", "add": "add"}.get(action_id, "replace")
            await target.client.send_command(
                "player_queues/play_media", queue_id=player.player_id, media=arg, option=option
            )

    # ------------------------------------------------------------------ D-Bus
    @method()
    async def Match(self, query: "s") -> "a(sssida{sv})":
        try:
            return await self.matches(query)
        except Exception:
            LOGGER.exception("KRunner match failed")
            return []

    @method()
    def Actions(self) -> "a(sss)":
        return [
            ["next", _t("Play next"), "media-playlist-play"],
            ["add", _t("Add to queue"), "media-playlist-append"],
        ]

    @method()
    async def Run(self, match_id: "s", action_id: "s") -> None:
        try:
            await self.run(match_id, action_id)
        except Exception:
            LOGGER.exception("KRunner action failed")

    @method()
    def Teardown(self) -> None:
        return None

    @method()
    def SetActivationToken(self, token: "s") -> None:
        return None


class KRunnerService:
    """Owns the bus name and exports the runner while the bridge runs."""

    def __init__(self, targets: Callable[[], list[Target]]) -> None:
        self.interface = KRunnerInterface(targets)
        self._bus: MessageBus | None = None

    async def start(self) -> bool:
        try:
            bus = await MessageBus().connect()
        except Exception as err:  # noqa: BLE001 - no session bus: no KRunner
            LOGGER.info("KRunner plugin not available: %s", err)
            return False
        bus.export(OBJECT_PATH, self.interface)
        reply = await bus.request_name(BUS_NAME, NameFlag.DO_NOT_QUEUE)
        if reply != RequestNameReply.PRIMARY_OWNER:
            LOGGER.warning("KRunner plugin: %s is taken (another bridge running?)", BUS_NAME)
            bus.disconnect()
            return False
        self._bus = bus
        LOGGER.info("KRunner plugin ready (type 'ma <search>' in KRunner)")
        return True

    async def stop(self) -> None:
        bus, self._bus = self._bus, None
        if bus is not None:
            bus.disconnect()
            await asyncio.sleep(0)
