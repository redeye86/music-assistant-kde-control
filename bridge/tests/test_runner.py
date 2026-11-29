"""KRunner plugin: Match/Run over a private D-Bus session bus against the mock server."""

from __future__ import annotations

import asyncio
import contextlib

import pytest
from dbus_fast.aio import MessageBus
from mock_ma_server import MockMusicAssistant
from test_e2e import wait_for

from ma_mpris_bridge import cli, runner
from ma_mpris_bridge.bridge import Supervisor
from ma_mpris_bridge.config import Config, Credentials, SpeakerSettings
from ma_mpris_bridge.runner import BUS_NAME, OBJECT_PATH, KRunnerInterface
from ma_mpris_bridge.speaker import LocalSpeaker


def test_parse() -> None:
    assert KRunnerInterface.parse("ma daft punk") == ("daft punk", True)
    assert KRunnerInterface.parse("MA  Song") == ("Song", True)
    assert KRunnerInterface.parse("ma") == ("", True)
    assert KRunnerInterface.parse("mango") == ("mango", False)
    assert KRunnerInterface.parse("music assistant") == ("music assistant", False)


@pytest.fixture
async def setup(session_bus, tmp_path, monkeypatch):
    last: list[str] = []
    monkeypatch.setattr(runner, "widget_last_players", lambda url: list(last))
    mock = MockMusicAssistant(token="t")
    web = await mock.start()
    sup = Supervisor(
        Config(),
        lambda: [Credentials(mock.base_url, "t", "test")],
        speaker=LocalSpeaker(SpeakerSettings),
        status_file=tmp_path / "status.json",
    )
    sup.poll_interval = 0.1
    task = asyncio.create_task(sup.run())
    bus = await MessageBus().connect()
    await wait_for(lambda: sup.targets(), timeout=10)
    obj = bus.get_proxy_object(BUS_NAME, OBJECT_PATH, await bus.introspect(BUS_NAME, OBJECT_PATH))
    yield mock, obj.get_interface("org.kde.krunner1"), last
    task.cancel()
    with contextlib.suppress(asyncio.CancelledError):
        await task
    bus.disconnect()
    await web.cleanup()


async def test_search_and_play(setup) -> None:
    mock, iface, last = setup
    # too short without the prefix
    assert await iface.call_match("so") == []

    # without the prefix: the library only
    plain = await iface.call_match("song")
    assert [m[1] for m in plain][:2] == ["Song 1", "Song 2"]
    search = next(a for c, a in reversed(mock.commands) if c == "music/search")
    assert search["library_only"] is True
    # commands need the prefix
    assert await iface.call_match("pause") == []

    matches = await iface.call_match("ma song")
    search = next(a for c, a in reversed(mock.commands) if c == "music/search")
    assert search["library_only"] is False
    assert matches[0][4] > plain[0][4]
    names = [m[1] for m in matches]
    assert names[:5] == ["Song 1", "Song 2", "Song 3", "Song 4", "Song 5"]
    first = matches[0]
    assert first[0].endswith("|library://track/1")
    assert first[2] == "audio-x-generic"
    assert "Artist 1" in first[5]["subtext"].value
    assert first[4] > matches[1][4]  # best results first

    # nothing playing and no widget selection: the first speaker by name
    names_by_id = {p["player_id"]: p["name"] for p in mock.players.values()}
    first_name = sorted(names_by_id.values(), key=str.casefold)[0]
    assert f"{first_name}" in first[5]["subtext"].value

    # the speaker selected in the widget wins
    last.append("kitchen")
    first = (await iface.call_match("ma song 3"))[0]
    assert "Kitchen" in first[5]["subtext"].value
    await iface.call_run(first[0], "")
    await wait_for(lambda: any(c == "player_queues/play_media" for c, _ in mock.commands))
    cmd = next(a for c, a in reversed(mock.commands) if c == "player_queues/play_media")
    assert cmd == {"queue_id": "kitchen", "media": "library://track/3", "option": "replace"}

    # actions: play next / add to queue
    actions = await iface.call_actions()
    assert [a[0] for a in actions] == ["next", "add"]
    await iface.call_run(first[0], "add")
    await wait_for(
        lambda: any(
            c == "player_queues/play_media" and a["option"] == "add" for c, a in mock.commands
        )
    )


async def test_commands(setup) -> None:
    mock, iface, last = setup
    last.append("kitchen")
    mock.start_playing("kitchen")
    matches = await iface.call_match("ma pau")
    assert [m[1] for m in matches] == ["Pause"]
    assert matches[0][5]["actions"].value == []  # no play next / add to queue here
    await iface.call_run(matches[0][0], "")
    await wait_for(lambda: mock.players["kitchen"]["playback_state"] == "paused")

    nxt = [m for m in await iface.call_match("ma next") if m[0].endswith("|next")]
    assert nxt and nxt[0][3] == runner.EXACT_MATCH


def test_install_krunner(tmp_path, monkeypatch) -> None:
    monkeypatch.setenv("XDG_DATA_HOME", str(tmp_path))
    assert cli.main(["install-krunner"]) == 0
    text = (tmp_path / "krunner/dbusplugins/ma-mpris-bridge.desktop").read_text()
    assert f"X-Plasma-DBusRunner-Service={BUS_NAME}" in text
    assert f"X-Plasma-DBusRunner-Path={OBJECT_PATH}" in text
