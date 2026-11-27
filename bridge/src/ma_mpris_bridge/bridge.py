"""The bridge: keeps a Music Assistant connection and mirrors players onto MPRIS."""

from __future__ import annotations

import asyncio
import contextlib
import logging
import time
from typing import TYPE_CHECKING

import aiohttp
from music_assistant_client import MusicAssistantClient
from music_assistant_models.enums import EventType, PlaybackState
from music_assistant_models.errors import AuthenticationFailed, AuthenticationRequired

from .mpris import MprisPlayerService
from .state import LOOP_TO_REPEAT, MprisState, active_queue, build_state, uses_group_volume

if TYPE_CHECKING:
    from music_assistant_models.event import MassEvent
    from music_assistant_models.player import Player

    from .config import Config

LOGGER = logging.getLogger(__name__)

_EVENTS = (
    EventType.PLAYER_ADDED,
    EventType.PLAYER_UPDATED,
    EventType.PLAYER_REMOVED,
    EventType.QUEUE_ADDED,
    EventType.QUEUE_UPDATED,
    EventType.QUEUE_TIME_UPDATED,
)


class FatalConfigError(Exception):
    """An error that retrying will not fix (e.g. bad token)."""


class MaPlayerController:
    """Implements mpris.PlayerController for one Music Assistant player."""

    def __init__(self, bridge: Bridge, player_id: str) -> None:
        self._bridge = bridge
        self.player_id = player_id
        self._cached: MprisState | None = None

    # -- state
    @property
    def _client(self) -> MusicAssistantClient:
        assert self._bridge.client is not None
        return self._bridge.client

    @property
    def player(self) -> Player | None:
        if self._bridge.client is None:
            return None
        return self._bridge.client.players.get(self.player_id)

    @property
    def identity(self) -> str:
        player = self.player
        return f"Music Assistant: {player.name}" if player else "Music Assistant"

    def refresh(self) -> None:
        self._cached = None

    def state(self) -> MprisState:
        if self._cached is None:
            player = self.player
            if player is None or self._bridge.client is None:
                self._cached = MprisState(can_control=False)
            else:
                queue = active_queue(player, self._bridge.queues())
                self._cached = build_state(player, queue, self._bridge.config.server_url)
        return self._cached

    def _queue_id(self) -> str | None:
        player = self.player
        if player is None:
            return None
        queue = active_queue(player, self._bridge.queues())
        return queue.queue_id if queue else None

    # -- commands
    async def play(self) -> None:
        await self._client.send_command("players/cmd/play", player_id=self.player_id)

    async def pause(self) -> None:
        await self._client.send_command("players/cmd/pause", player_id=self.player_id)

    async def play_pause(self) -> None:
        await self._client.send_command("players/cmd/play_pause", player_id=self.player_id)

    async def stop(self) -> None:
        await self._client.send_command("players/cmd/stop", player_id=self.player_id)

    async def next(self) -> None:
        await self._client.send_command("players/cmd/next", player_id=self.player_id)

    async def previous(self) -> None:
        await self._client.send_command("players/cmd/previous", player_id=self.player_id)

    async def seek_to(self, position_us: int) -> None:
        seconds = max(0, round(position_us / 1_000_000))
        if queue_id := self._queue_id():
            await self._client.send_command(
                "player_queues/seek", queue_id=queue_id, position=seconds
            )
        else:
            await self._client.send_command(
                "players/cmd/seek", player_id=self.player_id, position=seconds
            )

    async def set_volume(self, volume: float) -> None:
        level = round(volume * 100)
        player = self.player
        if player is not None and uses_group_volume(player):
            await self._client.send_command(
                "players/cmd/group_volume", player_id=self.player_id, volume_level=level
            )
        else:
            await self._client.send_command(
                "players/cmd/volume_set", player_id=self.player_id, volume_level=level
            )

    async def set_shuffle(self, shuffle: bool) -> None:
        if queue_id := self._queue_id():
            await self._client.send_command(
                "player_queues/shuffle", queue_id=queue_id, shuffle_enabled=shuffle
            )
        else:
            await self._client.send_command(
                "players/cmd/shuffle", player_id=self.player_id, shuffle_enabled=shuffle
            )

    async def set_loop(self, loop_status: str) -> None:
        mode = LOOP_TO_REPEAT[loop_status]
        if queue_id := self._queue_id():
            await self._client.send_command(
                "player_queues/repeat", queue_id=queue_id, repeat_mode=mode
            )
        else:
            await self._client.send_command(
                "players/cmd/repeat", player_id=self.player_id, repeat_mode=mode
            )

    async def raise_ui(self) -> None:
        url = self._bridge.config.server_url
        try:
            proc = await asyncio.create_subprocess_exec(
                "xdg-open",
                url,
                stdout=asyncio.subprocess.DEVNULL,
                stderr=asyncio.subprocess.DEVNULL,
            )
            await proc.wait()
        except OSError as err:
            LOGGER.warning("Could not open %s: %s", url, err)


class Bridge:
    """Connects to Music Assistant and keeps the set of MPRIS players in sync."""

    def __init__(self, config: Config) -> None:
        self.config = config
        self.client: MusicAssistantClient | None = None
        self._services: dict[str, MprisPlayerService] = {}
        self._controllers: dict[str, MaPlayerController] = {}
        self._last_active: dict[str, float] = {}
        self._sync_lock = asyncio.Lock()
        self._pending: set[str] = set()
        self._sync_task: asyncio.Task[None] | None = None
        self._stopping = False

    # ------------------------------------------------------------------ helpers
    def queues(self) -> dict:
        if self.client is None:
            return {}
        return {q.queue_id: q for q in self.client.player_queues}

    def _matches(self, player: Player, patterns: list[str]) -> bool:
        wanted = {p.casefold() for p in patterns}
        return player.player_id.casefold() in wanted or player.name.casefold() in wanted

    def should_expose(self, player: Player, now: float | None = None) -> bool:
        cfg = self.config
        now = time.time() if now is None else now
        if not player.available or not player.enabled or player.hide_in_ui:
            return False
        if cfg.players and not self._matches(player, cfg.players):
            return False
        if cfg.exclude_players and self._matches(player, cfg.exclude_players):
            return False
        if cfg.hide_group_members and player.synced_to:
            return False
        if not cfg.hide_idle:
            return True
        if player.playback_state in (PlaybackState.PLAYING, PlaybackState.PAUSED):
            self._last_active[player.player_id] = now
            return True
        last = self._last_active.get(player.player_id)
        return last is not None and now - last < cfg.idle_timeout

    # ------------------------------------------------------------------ sync
    def _schedule_sync(self, player_id: str | None = None) -> None:
        if player_id is None and self.client is not None:
            self._pending.update(p.player_id for p in self.client.players)
            self._pending.update(self._services)
        elif player_id is not None:
            self._pending.add(player_id)
        if self._sync_task is None or self._sync_task.done():
            self._sync_task = asyncio.create_task(self._run_sync())

    async def _run_sync(self) -> None:
        async with self._sync_lock:
            while self._pending:
                player_id = self._pending.pop()
                try:
                    await self._sync_player(player_id)
                except Exception:
                    LOGGER.exception("Failed to sync player %s", player_id)

    async def _sync_player(self, player_id: str) -> None:
        player = self.client.players.get(player_id) if self.client else None
        service = self._services.get(player_id)
        if player is None or not self.should_expose(player):
            if service is not None:
                del self._services[player_id]
                await service.stop()
            return
        controller = self._controllers.get(player_id)
        if controller is None:
            controller = self._controllers[player_id] = MaPlayerController(self, player_id)
        old_identity = controller.identity
        controller.refresh()
        if service is None:
            service = MprisPlayerService(player_id, controller)
            await service.start()
            self._services[player_id] = service
        else:
            service.update()
            if controller.identity != old_identity:
                service.identity_changed()

    def _players_for_queue(self, queue_id: str) -> set[str]:
        if self.client is None:
            return set()
        return {
            p.player_id
            for p in self.client.players
            if p.player_id == queue_id or p.active_source == queue_id
        }

    def _on_event(self, event: MassEvent) -> None:
        if event.object_id is None:
            return
        if event.event in (
            EventType.QUEUE_UPDATED,
            EventType.QUEUE_ADDED,
            EventType.QUEUE_TIME_UPDATED,
        ):
            for pid in self._players_for_queue(event.object_id):
                self._schedule_sync(pid)
        else:
            self._schedule_sync(event.object_id)

    async def _idle_watchdog(self) -> None:
        """Re-evaluate exposure periodically so idle players disappear after the timeout."""
        while True:
            await asyncio.sleep(30)
            self._schedule_sync()

    async def _remove_all(self) -> None:
        services, self._services = self._services, {}
        for service in services.values():
            await service.stop()
        self._controllers.clear()

    # ------------------------------------------------------------------ main loop
    async def run(self) -> None:
        if not self.config.token:
            raise FatalConfigError(
                "No access token configured. Run 'ma-mpris-bridge login' first "
                "or create a long-lived token in the Music Assistant web UI."
            )
        backoff = 2
        watchdog = asyncio.create_task(self._idle_watchdog())
        try:
            while not self._stopping:
                started = time.monotonic()
                try:
                    await self._run_once()
                except (AuthenticationFailed, AuthenticationRequired) as err:
                    raise FatalConfigError(f"Authentication failed: {err}") from err
                except asyncio.CancelledError:
                    raise
                except Exception as err:  # noqa: BLE001 - reconnect on anything else
                    LOGGER.warning("Connection to %s lost: %s", self.config.server_url, err)
                finally:
                    self.client = None
                    await self._remove_all()
                if self._stopping:
                    break
                if time.monotonic() - started > 60:
                    backoff = 2
                LOGGER.info("Reconnecting in %ss", backoff)
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 60)
        finally:
            watchdog.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await watchdog

    async def _run_once(self) -> None:
        async with aiohttp.ClientSession() as session:
            client = MusicAssistantClient(self.config.server_url, session, token=self.config.token)
            ready = asyncio.Event()
            unsubscribe = client.subscribe(self._on_event, _EVENTS)
            listen = asyncio.create_task(client.start_listening(ready))
            try:
                ready_wait = asyncio.create_task(ready.wait())
                done, _ = await asyncio.wait(
                    {listen, ready_wait}, return_when=asyncio.FIRST_COMPLETED
                )
                if listen in done:
                    ready_wait.cancel()
                    listen.result()  # raises the connection error
                    raise ConnectionError("Connection closed during startup")
                self.client = client
                LOGGER.info(
                    "Connected to Music Assistant %s (%d players)",
                    client.server_info.server_version if client.server_info else "?",
                    len(client.players.players),
                )
                self._schedule_sync()
                await listen
                raise ConnectionError("Connection closed by server")
            finally:
                unsubscribe()
                if not listen.done():
                    listen.cancel()
                    with contextlib.suppress(asyncio.CancelledError, Exception):
                        await listen
                await client.disconnect()

    async def stop(self) -> None:
        self._stopping = True
        if self.client is not None:
            await self.client.disconnect()
