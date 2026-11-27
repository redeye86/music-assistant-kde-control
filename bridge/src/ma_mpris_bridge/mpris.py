"""MPRIS2 D-Bus interfaces (org.mpris.MediaPlayer2 and org.mpris.MediaPlayer2.Player).

Note: no ``from __future__ import annotations`` here - dbus-fast reads the D-Bus
signatures from the (string) annotations at runtime.
"""

import asyncio
import hashlib
import logging
import re
from collections.abc import Coroutine
from typing import Any, Protocol

from dbus_fast import PropertyAccess, Variant
from dbus_fast.aio import MessageBus
from dbus_fast.constants import NameFlag, RequestNameReply
from dbus_fast.service import ServiceInterface, dbus_property, method, signal

from .state import MprisState

LOGGER = logging.getLogger(__name__)

OBJECT_PATH = "/org/mpris/MediaPlayer2"
BUS_NAME_PREFIX = "org.mpris.MediaPlayer2.musicassistant"
DESKTOP_ENTRY = "ma-mpris-bridge"

# property name on the interface -> attribute on MprisState
_PROPERTY_MAP = {
    "PlaybackStatus": "playback_status",
    "LoopStatus": "loop_status",
    "Shuffle": "shuffle",
    "Volume": "volume",
    "Rate": "rate",
    "CanGoNext": "can_go_next",
    "CanGoPrevious": "can_go_previous",
    "CanPlay": "can_play",
    "CanPause": "can_pause",
    "CanSeek": "can_seek",
    "CanControl": "can_control",
}


def server_key(server_url: str) -> str:
    """Short stable key for a server, so players of several servers never collide."""
    return hashlib.sha1(server_url.rstrip("/").encode(), usedforsecurity=False).hexdigest()[:6]


def bus_name_for(player_id: str, server_url: str = "") -> str:
    """Return a valid, stable MPRIS bus name for a Music Assistant player id."""
    safe = re.sub(r"[^A-Za-z0-9_]", "_", player_id)
    if server_url:
        return f"{BUS_NAME_PREFIX}.s{server_key(server_url)}.p_{safe}"[:255]
    return f"{BUS_NAME_PREFIX}.p_{safe}"[:255]


class PlayerController(Protocol):
    """What the D-Bus side needs from the Music Assistant side for one player."""

    identity: str

    def state(self) -> MprisState: ...
    async def play(self) -> None: ...
    async def pause(self) -> None: ...
    async def play_pause(self) -> None: ...
    async def stop(self) -> None: ...
    async def next(self) -> None: ...
    async def previous(self) -> None: ...
    async def seek_to(self, position_us: int) -> None: ...
    async def set_volume(self, volume: float) -> None: ...
    async def set_shuffle(self, shuffle: bool) -> None: ...
    async def set_loop(self, loop_status: str) -> None: ...
    async def raise_ui(self) -> None: ...


def _spawn(coro: Coroutine[Any, Any, None]) -> None:
    """Run a fire-and-forget command, logging failures instead of raising."""
    task = asyncio.ensure_future(coro)

    def _done(t: asyncio.Task[None]) -> None:
        if not t.cancelled() and (err := t.exception()):
            LOGGER.warning("Command failed: %s", err)

    task.add_done_callback(_done)
    _TASKS.add(task)
    task.add_done_callback(_TASKS.discard)


_TASKS: set[asyncio.Task[None]] = set()


class RootInterface(ServiceInterface):
    def __init__(self, controller: PlayerController) -> None:
        super().__init__("org.mpris.MediaPlayer2")
        self._c = controller

    @method()
    async def Raise(self) -> None:
        await self._c.raise_ui()

    @method()
    def Quit(self) -> None:
        pass

    @dbus_property(access=PropertyAccess.READ)
    def CanQuit(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def CanRaise(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def HasTrackList(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def Identity(self) -> "s":
        return self._c.identity

    @dbus_property(access=PropertyAccess.READ)
    def DesktopEntry(self) -> "s":
        return DESKTOP_ENTRY

    @dbus_property(access=PropertyAccess.READ)
    def SupportedUriSchemes(self) -> "as":
        return []

    @dbus_property(access=PropertyAccess.READ)
    def SupportedMimeTypes(self) -> "as":
        return []


class PlayerInterface(ServiceInterface):
    def __init__(self, controller: PlayerController) -> None:
        super().__init__("org.mpris.MediaPlayer2.Player")
        self._c = controller

    # ---------------------------------------------------------------- methods
    @method()
    async def Next(self) -> None:
        await self._c.next()

    @method()
    async def Previous(self) -> None:
        await self._c.previous()

    @method()
    async def Pause(self) -> None:
        await self._c.pause()

    @method()
    async def PlayPause(self) -> None:
        await self._c.play_pause()

    @method()
    async def Stop(self) -> None:
        await self._c.stop()

    @method()
    async def Play(self) -> None:
        await self._c.play()

    @method()
    async def Seek(self, offset: "x") -> None:
        st = self._c.state()
        if not st.can_seek:
            return
        target = st.current_position_us() + offset
        if target < 0:
            target = 0
        if st.length_us and target > st.length_us:
            # spec: seeking past the end acts like Next
            await self._c.next()
            return
        await self._c.seek_to(target)

    @method()
    async def SetPosition(self, track_id: "o", position: "x") -> None:
        st = self._c.state()
        if not st.can_seek or track_id != st.track_id:
            return
        if position < 0 or (st.length_us and position > st.length_us):
            return
        await self._c.seek_to(position)

    @method()
    def OpenUri(self, uri: "s") -> None:
        LOGGER.debug("OpenUri not supported: %s", uri)

    @signal()
    def Seeked(self, position: "x") -> "x":
        return position

    # ---------------------------------------------------------------- properties
    @dbus_property(access=PropertyAccess.READ)
    def PlaybackStatus(self) -> "s":
        return self._c.state().playback_status

    @dbus_property()
    def LoopStatus(self) -> "s":
        return self._c.state().loop_status

    @LoopStatus.setter
    def LoopStatus(self, value: "s") -> None:
        if value in ("None", "Track", "Playlist"):
            _spawn(self._c.set_loop(value))

    @dbus_property()
    def Rate(self) -> "d":
        return self._c.state().rate

    @Rate.setter
    def Rate(self, value: "d") -> None:
        # playback speed is not exposed for control; MinimumRate == MaximumRate == 1.0
        pass

    @dbus_property()
    def Shuffle(self) -> "b":
        return self._c.state().shuffle

    @Shuffle.setter
    def Shuffle(self, value: "b") -> None:
        _spawn(self._c.set_shuffle(bool(value)))

    @dbus_property(access=PropertyAccess.READ)
    def Metadata(self) -> "a{sv}":
        return {k: Variant(sig, v) for k, (sig, v) in self._c.state().metadata.items()}

    @dbus_property()
    def Volume(self) -> "d":
        return self._c.state().volume

    @Volume.setter
    def Volume(self, value: "d") -> None:
        _spawn(self._c.set_volume(min(1.0, max(0.0, float(value)))))

    @dbus_property(access=PropertyAccess.READ)
    def Position(self) -> "x":
        return self._c.state().current_position_us()

    @dbus_property(access=PropertyAccess.READ)
    def MinimumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def MaximumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def CanGoNext(self) -> "b":
        return self._c.state().can_go_next

    @dbus_property(access=PropertyAccess.READ)
    def CanGoPrevious(self) -> "b":
        return self._c.state().can_go_previous

    @dbus_property(access=PropertyAccess.READ)
    def CanPlay(self) -> "b":
        return self._c.state().can_play

    @dbus_property(access=PropertyAccess.READ)
    def CanPause(self) -> "b":
        return self._c.state().can_pause

    @dbus_property(access=PropertyAccess.READ)
    def CanSeek(self) -> "b":
        return self._c.state().can_seek

    @dbus_property(access=PropertyAccess.READ)
    def CanControl(self) -> "b":
        return self._c.state().can_control

    # ---------------------------------------------------------------- change notification
    def publish_changes(self, old: MprisState | None, new: MprisState) -> None:
        """Emit PropertiesChanged / Seeked for everything that differs between two states."""
        changed: dict[str, Any] = {}
        for prop, attr in _PROPERTY_MAP.items():
            value = getattr(new, attr)
            if old is None or getattr(old, attr) != value:
                changed[prop] = value
        if old is None or old.metadata != new.metadata:
            changed["Metadata"] = {k: Variant(sig, v) for k, (sig, v) in new.metadata.items()}
        if changed:
            self.emit_properties_changed(changed)
        if old is not None and old.track_id == new.track_id:
            # detect jumps in position (seek from another client, or from us)
            expected = old.current_position_us(new.position_timestamp)
            if abs(expected - new.position_us) > 2_000_000:
                self.Seeked(new.current_position_us())


class MprisPlayerService:
    """One exported MPRIS player: its own bus connection, name and interfaces."""

    def __init__(self, player_id: str, controller: PlayerController, server_url: str = "") -> None:
        self.player_id = player_id
        self.bus_name = bus_name_for(player_id, server_url)
        self._controller = controller
        self._bus: MessageBus | None = None
        self._root = RootInterface(controller)
        self._player = PlayerInterface(controller)
        self._last: MprisState | None = None

    @property
    def exported(self) -> bool:
        return self._bus is not None

    async def start(self) -> None:
        bus = await MessageBus().connect()
        bus.export(OBJECT_PATH, self._root)
        bus.export(OBJECT_PATH, self._player)
        reply = await bus.request_name(self.bus_name, NameFlag.DO_NOT_QUEUE)
        if reply not in (RequestNameReply.PRIMARY_OWNER, RequestNameReply.ALREADY_OWNER):
            bus.disconnect()
            raise RuntimeError(f"Could not acquire bus name {self.bus_name} ({reply})")
        self._bus = bus
        self._last = self._controller.state()
        LOGGER.info("Exported MPRIS player %s as %s", self._controller.identity, self.bus_name)

    def update(self) -> None:
        if self._bus is None:
            return
        new = self._controller.state()
        self._player.publish_changes(self._last, new)
        self._last = new

    def identity_changed(self) -> None:
        if self._bus is not None:
            self._root.emit_properties_changed({"Identity": self._controller.identity})

    async def stop(self) -> None:
        if self._bus is None:
            return
        bus, self._bus = self._bus, None
        try:
            await bus.release_name(self.bus_name)
        except Exception:  # best effort on shutdown
            LOGGER.debug("release_name failed", exc_info=True)
        bus.disconnect()
        LOGGER.info("Removed MPRIS player %s", self._controller.identity)
