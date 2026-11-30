"""End-to-end: mock Music Assistant server <-> bridge <-> private D-Bus session bus."""

from __future__ import annotations

import asyncio
import contextlib
import json
import time
from collections.abc import Callable

import pytest
from dbus_fast.aio import MessageBus
from mock_ma_server import MockMusicAssistant

from ma_mpris_bridge.bridge import Bridge, Supervisor
from ma_mpris_bridge.config import Config, Credentials, SpeakerSettings
from ma_mpris_bridge.mpris import OBJECT_PATH, bus_name_for
from ma_mpris_bridge.speaker import LocalSpeaker

# bus names contain a key of the server URL; set by the `env` fixture
KITCHEN = ""
PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"


async def wait_for(pred: Callable[[], object], timeout: float = 5.0) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = pred()
        if asyncio.iscoroutine(result):
            result = await result
        if result:
            return
        await asyncio.sleep(0.05)
    raise AssertionError("condition not met in time")


async def mpris_names(bus: MessageBus) -> list[str]:
    obj = bus.get_proxy_object(
        "org.freedesktop.DBus",
        "/org/freedesktop/DBus",
        await bus.introspect("org.freedesktop.DBus", "/org/freedesktop/DBus"),
    )
    names = await obj.get_interface("org.freedesktop.DBus").call_list_names()
    return sorted(n for n in names if n.startswith("org.mpris.MediaPlayer2."))


@pytest.fixture
async def env(session_bus):
    global KITCHEN
    mock = MockMusicAssistant(token="t0ken")
    runner = await mock.start()
    KITCHEN = bus_name_for("kitchen", mock.base_url)
    cfg = Config(server_url=mock.base_url, token="t0ken", idle_timeout=300)
    bridge = Bridge(cfg)
    task = asyncio.create_task(bridge.run())
    bus = await MessageBus().connect()
    await wait_for(lambda: bridge.client is not None)
    yield mock, bridge, bus
    task.cancel()
    with contextlib.suppress(asyncio.CancelledError):
        await task
    bus.disconnect()
    await runner.cleanup()


async def _player_iface(bus: MessageBus, name: str | None = None):
    name = name or KITCHEN
    obj = bus.get_proxy_object(name, OBJECT_PATH, await bus.introspect(name, OBJECT_PATH))
    return obj, obj.get_interface(PLAYER_IFACE)


async def test_idle_players_are_hidden_until_playing(env) -> None:
    mock, _bridge, bus = env
    await asyncio.sleep(0.3)
    assert await mpris_names(bus) == []
    mock.start_playing("kitchen")
    await mock.push_all("kitchen")
    await wait_for(lambda: mpris_names(bus))
    assert await mpris_names(bus) == [KITCHEN]


async def test_properties_and_commands(env) -> None:
    mock, _bridge, bus = env
    mock.start_playing("kitchen", n_items=4)
    await mock.push_all("kitchen")
    await wait_for(lambda: mpris_names(bus))
    obj, player = await _player_iface(bus)
    root = obj.get_interface("org.mpris.MediaPlayer2")
    assert await root.get_identity() == "Music Assistant: Kitchen"
    assert await root.get_desktop_entry() == "ma-mpris-bridge"
    assert await player.get_playback_status() == "Playing"
    md = await player.get_metadata()
    assert md["xesam:title"].value == "Song 0"
    assert md["xesam:artist"].value == ["Artist 0"]
    assert md["mpris:length"].value == 180_000_000
    assert md["mpris:artUrl"].value.startswith(mock.base_url)

    changes: list[dict] = []
    props = obj.get_interface("org.freedesktop.DBus.Properties")
    props.on_properties_changed(lambda iface, changed, _inv: changes.append(changed))

    await player.call_play_pause()
    assert mock.commands[-1] == ("players/cmd/play_pause", {"player_id": "kitchen"})
    await wait_for(lambda: any("PlaybackStatus" in c for c in changes))
    assert await player.get_playback_status() == "Paused"

    await player.call_next()
    await wait_for(lambda: any("Metadata" in c for c in changes))
    md = await player.get_metadata()
    assert md["xesam:title"].value == "Song 1"

    await player.set_volume(0.75)
    await wait_for(lambda: mock.players["kitchen"]["volume_level"] == 75)
    await wait_for(lambda: player.get_volume())
    assert await player.get_volume() == 0.75

    await player.set_shuffle(True)
    await wait_for(lambda: mock.queues["kitchen"]["shuffle_enabled"])
    await player.set_loop_status("Track")
    await wait_for(lambda: mock.queues["kitchen"]["repeat_mode"] == "one")
    await wait_for(lambda: player.get_loop_status())
    assert await player.get_loop_status() == "Track"


async def test_seek_and_set_position(env) -> None:
    mock, _bridge, bus = env
    mock.start_playing("kitchen")
    await mock.push_all("kitchen")
    await wait_for(lambda: mpris_names(bus))
    _obj, player = await _player_iface(bus)
    seeked: list[int] = []
    player.on_seeked(seeked.append)

    md = await player.get_metadata()
    track = md["mpris:trackid"].value
    await player.call_set_position(track, 60_000_000)
    assert mock.commands[-1] == ("player_queues/seek", {"queue_id": "kitchen", "position": 60})
    await wait_for(lambda: seeked)
    assert abs(seeked[-1] - 60_000_000) < 1_500_000
    pos = await player.get_position()
    assert 59_000_000 < pos < 62_000_000

    await player.call_seek(30_000_000)
    cmd, args = mock.commands[-1]
    assert cmd == "player_queues/seek" and 89 <= args["position"] <= 92

    # stale track id must be ignored (spec)
    n = len(mock.commands)
    await player.call_set_position("/some/other/track", 1_000_000)
    await asyncio.sleep(0.2)
    assert len(mock.commands) == n


async def test_player_removed_after_idle_timeout(env) -> None:
    mock, bridge, bus = env
    mock.start_playing("kitchen")
    await mock.push_all("kitchen")
    await wait_for(lambda: mpris_names(bus))
    bridge.config.idle_timeout = 0
    await (await _player_iface(bus))[1].call_stop()
    await wait_for(lambda: mock.players["kitchen"]["playback_state"] == "idle")
    await wait_for(lambda: not bridge._services)
    assert await mpris_names(bus) == []


async def test_group_members_hidden_and_group_volume_used(env) -> None:
    mock, _bridge, bus = env
    for pid in ("kitchen", "office"):
        mock.start_playing(pid)
        await mock.push_all(pid)
    await wait_for(lambda: _names_len(bus, 2))
    await mock.handle_command(
        "players/cmd/set_members", {"target_player": "kitchen", "player_ids_to_add": ["office"]}
    )
    await wait_for(lambda: _names_len(bus, 1))
    assert await mpris_names(bus) == [KITCHEN]
    _obj, player = await _player_iface(bus)
    await player.set_volume(0.4)
    await wait_for(lambda: mock.players["kitchen"]["group_volume"] == 40)


async def _names_len(bus: MessageBus, n: int) -> bool:
    return len(await mpris_names(bus)) == n


async def test_reconnects_after_server_drop(env) -> None:
    mock, bridge, bus = env
    mock.start_playing("kitchen")
    await mock.push_all("kitchen")
    await wait_for(lambda: mpris_names(bus))
    first = bridge.client
    await mock.close_all_clients()
    await wait_for(lambda: bridge.client is not None and bridge.client is not first, timeout=10)
    await wait_for(lambda: mpris_names(bus), timeout=5)


async def test_rejected_token_waits_for_new_credentials(session_bus) -> None:
    mock = MockMusicAssistant(token="right")
    runner = await mock.start()
    creds = {"value": Credentials(mock.base_url, "wrong", "test")}
    bridge = Bridge(Config(), lambda: creds["value"])
    bridge.poll_interval = 0.1
    task = asyncio.create_task(bridge.run())
    try:
        await asyncio.sleep(1.0)
        assert not task.done(), "bridge must keep running after a rejected token"
        assert bridge.client is None
        creds["value"] = Credentials(mock.base_url, "right", "test")
        await wait_for(lambda: bridge.client is not None)
    finally:
        task.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await task
        await runner.cleanup()


APPLETSRC = """[ActionPlugins][0]
RightButton;NoModifier=org.kde.contextmenu

[Containments][2]
plugin=org.kde.panel

[Containments][2][Applets][45]
immutability=1
plugin=io.github.redeye86.musicassistant

[Containments][2][Applets][45][Configuration][General]
serverUrl={url1}
token={token1}

[Containments][2][Applets][46]
plugin=org.kde.plasma.digitalclock

[Containments][7][Applets][88]
plugin=io.github.redeye86.musicassistant

[Containments][7][Applets][88][Configuration][General]
lastPlayer=office
serverUrl={url2}
token={token2}
"""


async def test_supervisor_follows_widget_settings(session_bus, tmp_path) -> None:
    """Two widgets with two servers; token change and widget removal are followed."""
    m1, m2 = MockMusicAssistant(token="a"), MockMusicAssistant(token="b")
    r1, r2 = await m1.start(), await m2.start()
    m1.start_playing("kitchen")
    m2.start_playing("kitchen")  # same player id on both servers: must not collide
    rc = tmp_path / "plasma-org.kde.plasma.desktop-appletsrc"

    def write(token1: str, url2: str | None) -> None:
        text = APPLETSRC.format(url1=m1.base_url, token1=token1, url2=url2 or "", token2="b")
        rc.write_text(text)

    write("a", m2.base_url)
    sup = Supervisor(
        Config(),
        lambda: Config().credentials_list(rc),
        speaker=LocalSpeaker(SpeakerSettings),
        status_file=tmp_path / "status.json",
    )
    sup.poll_interval = 0.1
    task = asyncio.create_task(sup.run())
    bus = await MessageBus().connect()
    k1, k2 = bus_name_for("kitchen", m1.base_url), bus_name_for("kitchen", m2.base_url)
    try:
        await wait_for(lambda: _names_equal(bus, [k1, k2]), timeout=10)

        def status() -> dict:
            return json.loads((tmp_path / "status.json").read_text())

        await wait_for(lambda: all(s["connected"] for s in status()["servers"]))
        assert sorted(s["url"] for s in status()["servers"]) == sorted([m1.base_url, m2.base_url])
        assert status()["speaker"]["running"] is False

        # token of widget 1 changes -> reconnect to server 1 with the new token
        first = sup.bridges[m1.base_url][0]
        m1.long_lived_tokens.append("a2")
        write("a2", m2.base_url)
        await wait_for(
            lambda: m1.base_url in sup.bridges and sup.bridges[m1.base_url][0] is not first
        )
        await wait_for(lambda: _names_equal(bus, [k1, k2]), timeout=10)

        # widget 2 loses its server -> its players disappear
        write("a2", None)
        await wait_for(lambda: _names_equal(bus, [k1]), timeout=10)
    finally:
        task.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await task
        bus.disconnect()
        await r1.cleanup()
        await r2.cleanup()


async def _names_equal(bus: MessageBus, expected: list[str]) -> bool:
    return await mpris_names(bus) == sorted(expected)
