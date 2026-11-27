"""Headless tests for the widget's MaClient.qml against the mock Music Assistant server.

Needs PySide6 (QtQuick + QtWebSockets); runs with QT_QPA_PLATFORM=offscreen.
"""

from __future__ import annotations

import asyncio
import os
import sys
import threading
import time
from collections.abc import Callable
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

QtCore = pytest.importorskip("PySide6.QtCore")
QtGui = pytest.importorskip("PySide6.QtGui")
QtQml = pytest.importorskip("PySide6.QtQml")

from mock_ma_server import MockMusicAssistant  # noqa: E402

CLIENT_QML = ROOT / "plasmoid/package/contents/ui/MaClient.qml"


class MockThread:
    """Runs the mock server on its own asyncio loop in a background thread."""

    def __init__(self, token: str = "tok") -> None:
        self.loop = asyncio.new_event_loop()
        self.mock = MockMusicAssistant(token=token)
        self._ready = threading.Event()
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()
        self._ready.wait(5)

    def _run(self) -> None:
        asyncio.set_event_loop(self.loop)
        self.runner = self.loop.run_until_complete(self.mock.start())
        self._ready.set()
        self.loop.run_forever()

    def call(self, coro_fn: Callable, *args):
        return asyncio.run_coroutine_threadsafe(coro_fn(*args), self.loop).result(5)

    def stop(self) -> None:
        self.call(self.mock.close_all_clients)
        asyncio.run_coroutine_threadsafe(self.runner.cleanup(), self.loop).result(15)
        self.loop.call_soon_threadsafe(self.loop.stop)
        self._thread.join(5)


@pytest.fixture(scope="module")
def app():
    return QtGui.QGuiApplication.instance() or QtGui.QGuiApplication(sys.argv)


@pytest.fixture
def server():
    srv = MockThread()
    yield srv
    # drop clients of this test so they do not reconnect to the next server
    for _engine, _comp, obj in _KEEP:
        obj.setProperty("connectionEnabled", False)
    QtCore.QCoreApplication.processEvents()
    srv.stop()


def qwait(pred: Callable[[], object], timeout: float = 5.0) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        QtCore.QCoreApplication.processEvents(QtCore.QEventLoop.AllEvents, 50)
        if pred():
            return
        time.sleep(0.01)
    raise AssertionError("condition not met in time")


_KEEP: list = []


def make_client(app, url: str, token: str):
    engine = QtQml.QQmlEngine()
    comp = QtQml.QQmlComponent(engine, QtCore.QUrl.fromLocalFile(str(CLIENT_QML)))
    obj = comp.createWithInitialProperties({"serverUrl": url, "token": token})
    assert obj is not None, [e.toString() for e in comp.errors()]
    QtQml.QQmlEngine.setObjectOwnership(obj, QtQml.QQmlEngine.CppOwnership)
    _KEEP.append((engine, comp, obj))
    obj.engine_ = engine
    return obj


def call(obj, name: str, *args):
    qargs = [QtCore.Q_ARG("QVariant", a) for a in args]
    value = QtCore.QMetaObject.invokeMethod(obj, name, QtCore.Q_RETURN_ARG("QVariant"), *qargs)
    if hasattr(value, "toVariant"):
        value = value.toVariant()
    return value


POLL_COMMANDS = {"players/all", "player_queues/all"}


def last_cmd(mock) -> tuple[str, dict]:
    """The most recent command that is not part of the state polling."""
    for cmd in reversed(mock.commands):
        if cmd[0] not in POLL_COMMANDS:
            return cmd
    return ("", {})


def prop(obj, name: str):
    value = obj.property(name)
    # QJSValue / QVariant maps arrive as Python objects already in PySide6
    if hasattr(value, "toVariant"):
        value = value.toVariant()
    return value


def test_connects_authenticates_and_loads_players(app, server) -> None:
    c = make_client(app, server.mock.base_url, "tok")
    qwait(lambda: prop(c, "status") == "connected")
    qwait(lambda: len(prop(c, "playerIds") or []) == 3)
    assert prop(c, "playerIds") == ["kitchen", "living_room", "office"]
    assert call(c, "volumeOf", call(c, "player", "living_room")) == 55


def test_bad_token_reports_auth_failed(app, server) -> None:
    c = make_client(app, server.mock.base_url, "nope")
    qwait(lambda: prop(c, "status") == "authFailed")
    time.sleep(0.3)
    QtCore.QCoreApplication.processEvents()
    assert prop(c, "status") == "authFailed"


def test_events_and_commands(app, server) -> None:
    c = make_client(app, server.mock.base_url, "tok")
    qwait(lambda: len(prop(c, "playerIds") or []) == 3)
    server.mock.start_playing("kitchen", n_items=4)
    server.call(server.mock.push_all, "kitchen")
    qwait(lambda: (call(c, "player", "kitchen") or {}).get("playback_state") == "playing")
    q = call(c, "activeQueue", "kitchen")
    assert q and q["queue_id"] == "kitchen"
    assert call(c, "elapsed", "kitchen", None) < 5

    call(c, "playPause", "kitchen")
    qwait(lambda: (call(c, "player", "kitchen") or {}).get("playback_state") == "paused")
    assert last_cmd(server.mock) == ("players/cmd/play_pause", {"player_id": "kitchen"})

    call(c, "seek", "kitchen", 42.4)
    qwait(lambda: last_cmd(server.mock)[0] == "player_queues/seek")
    assert last_cmd(server.mock)[1] == {"queue_id": "kitchen", "position": 42}
    qwait(lambda: abs(call(c, "elapsed", "kitchen", None) - 42) < 1)

    call(c, "setVolume", "kitchen", 61.6)
    qwait(lambda: call(c, "volumeOf", call(c, "player", "kitchen")) == 62)

    call(c, "setRepeat", "kitchen", "all")
    qwait(lambda: call(c, "repeatMode", "kitchen") == "all")
    call(c, "setShuffle", "kitchen", True)
    qwait(lambda: call(c, "shuffleEnabled", "kitchen") is True)

    call(c, "playIndex", "kitchen", 2)
    qwait(lambda: call(c, "player", "kitchen")["current_media"]["title"] == "Song 2")


def test_grouping_uses_group_volume(app, server) -> None:
    c = make_client(app, server.mock.base_url, "tok")
    qwait(lambda: len(prop(c, "playerIds") or []) == 3)
    call(c, "setMembers", "kitchen", ["office"], [])
    qwait(lambda: (call(c, "player", "office") or {}).get("synced_to") == "kitchen")
    kitchen = call(c, "player", "kitchen")
    assert call(c, "usesGroupVolume", kitchen) is True
    call(c, "setVolume", "kitchen", 10)
    qwait(lambda: last_cmd(server.mock)[0] == "players/cmd/group_volume")
    call(c, "setMembers", "kitchen", [], ["office"])
    qwait(lambda: (call(c, "player", "office") or {}).get("synced_to") is None)


def test_queue_items_and_favorites(app, server) -> None:
    c = make_client(app, server.mock.base_url, "tok")
    qwait(lambda: prop(c, "status") == "connected")
    server.mock.start_playing("office", n_items=3)
    holder: dict = {}

    # callbacks into Python: drive through a tiny QML helper
    engine = c.engine_
    helper = QtQml.QQmlComponent(engine)
    helper.setData(
        b"import QtQuick\nQtObject { property var items: null; property var favs: null\n"
        b" function run(c) { c.fetchQueueItems('office', function (r) { items = r; });\n"
        b"   c.fetchFavorites(function (r) { favs = r; }); } }",
        QtCore.QUrl(),
    )
    h = helper.create()
    assert h is not None, [e.toString() for e in helper.errors()]
    call(h, "run", c)
    qwait(lambda: prop(h, "items") is not None and prop(h, "favs") is not None)
    holder["items"] = prop(h, "items")
    holder["favs"] = prop(h, "favs")
    assert [i["name"] for i in holder["items"]] == [
        "Artist 0 - Song 0",
        "Artist 1 - Song 1",
        "Artist 2 - Song 2",
    ]
    assert holder["favs"]["radios"][0]["name"] == "Mock Radio"
    assert holder["favs"]["playlists"][0]["name"] == "Mock Playlist"


def test_login_creates_long_lived_token(app, server) -> None:
    c = make_client(app, "", "")
    qwait(lambda: prop(c, "status") == "notConfigured")
    engine = c.engine_
    helper = QtQml.QQmlComponent(engine)
    helper.setData(
        b"import QtQuick\nQtObject { property string token: ''; property string error: ''\n"
        b" function run(c, url, u, p) { c.loginAndCreateToken(url, u, p, 'test',\n"
        b"   function (t) { token = t; }, function (e) { error = e; }); } }",
        QtCore.QUrl(),
    )
    h = helper.create()
    call(h, "run", c, server.mock.base_url, "admin", "wrong")
    qwait(lambda: prop(h, "error") != "")
    assert "Invalid" in prop(h, "error")
    call(h, "run", c, server.mock.base_url + "/", "admin", "secret")
    qwait(lambda: prop(h, "token") != "")
    assert prop(h, "token") == "longlived-1"
    # and the new token is accepted for a real connection
    c.setProperty("serverUrl", server.mock.base_url)
    c.setProperty("token", prop(h, "token"))
    qwait(lambda: prop(c, "status") == "connected")


def test_reconnects_after_server_outage(app, server) -> None:
    c = make_client(app, server.mock.base_url, "tok")
    qwait(lambda: prop(c, "status") == "connected")
    server.mock.http_down = True
    qwait(lambda: prop(c, "status") == "connecting", timeout=5)
    assert prop(c, "playerIds") == []
    server.mock.http_down = False
    qwait(lambda: prop(c, "status") == "connected", timeout=10)
    qwait(lambda: len(prop(c, "playerIds") or []) == 3)


def test_no_websocket_module_needed() -> None:
    text = CLIENT_QML.read_text()
    assert "QtWebSockets" not in text.split("*/", 1)[1]


def test_token_change_reconnects(app, server) -> None:
    c = make_client(app, server.mock.base_url, "wrong")
    qwait(lambda: prop(c, "status") == "authFailed")
    c.setProperty("token", "tok")
    qwait(lambda: prop(c, "status") == "connected")
