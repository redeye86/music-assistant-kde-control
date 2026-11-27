"""Smoke test: load the real widget QML (main, compact, full, config page) with stub
Plasma/Kirigami modules against the mock server, check for QML runtime errors and save
screenshots to $UI_SCREENSHOT_DIR (if set)."""

from __future__ import annotations

import os
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "Fusion")

QtCore = pytest.importorskip("PySide6.QtCore")
QtGui = pytest.importorskip("PySide6.QtGui")
QtQml = pytest.importorskip("PySide6.QtQml")
QtQuick = pytest.importorskip("PySide6.QtQuick")

import plasma_stubs  # noqa: E402
from test_maclient import MockThread, qwait  # noqa: E402

UI = HERE.parent / "package/contents/ui"
SHOTS = os.environ.get("UI_SCREENSHOT_DIR")

I18N_JS = r"""
(function () {
    function subst(s, args) {
        return String(s).replace(/%(\d+)/g, function (m, n) {
            const v = args[Number(n) - 1];
            return v === undefined ? m : String(v);
        });
    }
    return {
        i18n: function (s) { return subst(s, Array.prototype.slice.call(arguments, 1)); },
        i18nc: function (c, s) { return subst(s, Array.prototype.slice.call(arguments, 2)); },
        i18np: function (s, p, n) {
            return subst(n === 1 ? s : p, Array.prototype.slice.call(arguments, 2));
        },
        i18ncp: function (c, s, p, n) {
            return subst(n === 1 ? s : p, Array.prototype.slice.call(arguments, 3));
        },
    };
})()
"""

MESSAGES: list[str] = []


def _handler(mode, context, message) -> None:
    MESSAGES.append(message)


@pytest.fixture(scope="module")
def app():
    app = QtGui.QGuiApplication.instance() or QtGui.QGuiApplication(sys.argv)
    QtCore.qInstallMessageHandler(_handler)
    yield app
    QtCore.qInstallMessageHandler(None)


@pytest.fixture
def server():
    srv = MockThread(token="tok")
    srv.mock.start_playing("kitchen", n_items=6, index=2)
    yield srv
    srv.call(srv.mock.close_all_clients)
    srv.stop()


def make_engine() -> QtQml.QQmlEngine:
    engine = QtQml.QQmlEngine()
    engine.addImportPath(str(plasma_stubs.STUBS_DIR))
    fns = engine.evaluate(I18N_JS)
    for name in ("i18n", "i18nc", "i18np", "i18ncp"):
        engine.globalObject().setProperty(name, fns.property(name))
    return engine


def errors() -> list[str]:
    bad = ("Error", "error:", "is not defined", "Cannot read property", "is not a function",
           "Unable to assign", "Binding loop", "is not a type")
    return [m for m in MESSAGES if any(b in m for b in bad) and "websocket error" not in m]


def show(item, window: QtQuick.QQuickWindow, w: int, h: int, name: str) -> None:
    item.setParentItem(window.contentItem())
    window.resize(w, h)
    item.setWidth(w)
    item.setHeight(h)
    window.show()
    for _ in range(30):
        QtCore.QCoreApplication.processEvents(QtCore.QEventLoop.AllEvents, 20)
    if SHOTS:
        Path(SHOTS).mkdir(parents=True, exist_ok=True)
        window.grabWindow().save(str(Path(SHOTS) / f"{name}.png"))


def ev(obj, expression: str):
    """Evaluate a JS expression in the scope of a QML object."""
    expr = QtQml.QQmlExpression(QtQml.QQmlEngine.contextForObject(obj), obj, expression)
    value, _undefined = expr.evaluate()
    if expr.hasError():
        raise AssertionError(expr.error().toString())
    return value.toVariant() if hasattr(value, "toVariant") else value


def find(item, class_part: str):
    for child in item.findChildren(QtCore.QObject):
        if class_part in child.metaObject().className():
            return child
    return None


def test_widget_loads_and_renders(app, server) -> None:
    MESSAGES.clear()
    cfg = plasma_stubs.plasmoid().configuration
    cfg.insert("serverUrl", server.mock.base_url)
    cfg.insert("token", "tok")

    engine = make_engine()
    comp = QtQml.QQmlComponent(engine, QtCore.QUrl.fromLocalFile(str(UI / "main.qml")))
    root = comp.create()
    assert root is not None, [e.toString() for e in comp.errors()]
    qwait(lambda: ev(root, "client.status") == "connected")
    qwait(lambda: root.property("playerId") == "kitchen")
    assert root.property("toolTipMainText") == "Song 2"
    assert plasma_stubs.plasmoid().property("icon") == "media-playback-playing"

    ctx = QtQml.QQmlEngine.contextForObject(root)
    window = QtQuick.QQuickWindow()
    window.setColor(QtGui.QColor("#15191d"))
    full_comp = root.property("fullRepresentation")
    full = full_comp.create(ctx)
    assert full is not None, [e.toString() for e in full_comp.errors()]
    show(full, window, 400, 600, "full-queue")

    tabs = find(full, "SegmentedTabs")
    assert tabs is not None
    tabs.setProperty("currentIndex", 1)
    show(full, window, 400, 600, "full-speakers")
    tabs.setProperty("currentIndex", 2)
    qwait(lambda: True, timeout=0.5)
    show(full, window, 400, 600, "full-library")
    lib = find(full, "LibraryView")
    # playlists as a grid by default
    qwait(lambda: ev(lib, "items.length") == 1)
    assert ev(lib, "category") == "playlists" and ev(lib, "useGrid") is True
    show(full, window, 400, 600, "full-library")
    ev(lib, 'selectCategory("favorites")')
    qwait(lambda: ev(lib, "items.length") == 2)
    assert ev(lib, "useGrid") is False
    show(full, window, 400, 600, "full-library-favorites")

    # selecting another speaker through the widget's own function
    QtCore.QMetaObject.invokeMethod(root, "pick", QtCore.Q_ARG("QVariant", "office"))
    qwait(lambda: root.property("playerId") == "office")
    assert cfg.value("lastPlayer") == "office"

    # panel: equalizer, title and buttons while playing
    QtCore.QMetaObject.invokeMethod(root, "pick", QtCore.Q_ARG("QVariant", "kitchen"))
    qwait(lambda: root.property("playerId") == "kitchen")
    compact_window = QtQuick.QQuickWindow()
    compact_window.setColor(QtGui.QColor("#2a2e32"))
    compact = root.property("compactRepresentation").create(ctx)
    assert ev(compact, "showTitle") is True
    assert ev(compact, "showControls") is True
    assert 0 <= ev(compact, "progress") < 0.1
    ev(root, 'client.seek("kitchen", 90)')
    qwait(lambda: ev(compact, "progress") > 0.45)
    width = ev(compact, "Layout.minimumWidth")
    assert width > 100, width
    show(compact, compact_window, int(width), 32, "compact")

    assert errors() == []


def test_config_page_loads(app, server) -> None:
    MESSAGES.clear()
    engine = make_engine()
    comp = QtQml.QQmlComponent(engine, QtCore.QUrl.fromLocalFile(str(UI / "configGeneral.qml")))
    page = comp.createWithInitialProperties({
        "cfg_serverUrl": server.mock.base_url,
        "cfg_token": "tok",
        "cfg_defaultPlayer": "office",
    })
    assert page is not None, [e.toString() for e in comp.errors()]
    window = QtQuick.QQuickWindow()
    window.setColor(QtGui.QColor("#fcfcfc"))
    qwait(lambda: "Connected" in " ".join(
        str(c.property("text")) for c in page.findChildren(QtCore.QObject)
        if "Label" in c.metaObject().className()), timeout=5)
    show(page, window, 520, 760, "config")
    assert errors() == []


def test_track_change_notification(app, server) -> None:
    MESSAGES.clear()
    cfg = plasma_stubs.plasmoid().configuration
    cfg.insert("serverUrl", server.mock.base_url)
    cfg.insert("token", "tok")
    cfg.insert("lastPlayer", "kitchen")
    cfg.insert("notifyTrackChange", True)
    try:
        engine = make_engine()
        comp = QtQml.QQmlComponent(engine, QtCore.QUrl.fromLocalFile(str(UI / "main.qml")))
        root = comp.create()
        assert root is not None, [e.toString() for e in comp.errors()]
        qwait(lambda: root.property("playerId") == "kitchen")
        note = find(root, "Notification")
        notifier = find(root, "TrackNotifier")
        assert note is not None and notifier is not None
        # the track seen at start-up is remembered, not announced
        qwait(lambda: ev(notifier, "_seen.kitchen || ''") == "library://track/2")
        assert note.property("sent") == 0

        ev(root, 'client.next("kitchen")')
        qwait(lambda: note.property("sent") == 1)
        assert note.property("lastTitle") == "Song 3"
        assert "Kitchen" in note.property("lastText")
        assert errors() == []
    finally:
        cfg.insert("notifyTrackChange", False)


def last_cmd(mock, name: str) -> dict:
    for cmd, args in reversed(mock.commands):
        if cmd == name:
            return args
    raise AssertionError(f"{name} not sent; got {[c for c, _ in mock.commands[-8:]]}")


def test_library_browse_favorite_and_transfer(app, server) -> None:
    MESSAGES.clear()
    cfg = plasma_stubs.plasmoid().configuration
    cfg.insert("serverUrl", server.mock.base_url)
    cfg.insert("token", "tok")
    cfg.insert("lastPlayer", "kitchen")
    engine = make_engine()
    comp = QtQml.QQmlComponent(engine, QtCore.QUrl.fromLocalFile(str(UI / "main.qml")))
    root = comp.create()
    assert root is not None, [e.toString() for e in comp.errors()]
    qwait(lambda: root.property("playerId") == "kitchen")
    ctx = QtQml.QQmlEngine.contextForObject(root)
    window = QtQuick.QQuickWindow()
    window.setColor(QtGui.QColor("#15191d"))
    full = root.property("fullRepresentation").create(ctx)
    find(full, "SegmentedTabs").setProperty("currentIndex", 2)
    lib = find(full, "LibraryView")
    ev(lib, "active = true")

    # whole library, not only favorites
    ev(lib, 'selectCategory("albums")')
    qwait(lambda: ev(lib, "items.length") == 5)
    show(full, window, 400, 640, "library-albums-grid")
    cfg.insert("libraryGrid", False)
    qwait(lambda: ev(lib, "useGrid") is False)
    show(full, window, 400, 640, "library-albums")
    cfg.insert("libraryGrid", True)

    # open an artist: its albums and tracks
    ev(lib, 'selectCategory("artists")')
    qwait(lambda: ev(lib, "items.length") == 3)
    ev(lib, "activate(items[0])")
    qwait(lambda: ev(lib, "detail && !detail.loading") is True)
    kinds = ev(lib, "detail.rows.map(r => r.kind).join(',')")
    assert kinds == "album,album,track,track", kinds
    show(full, window, 400, 640, "library-artist")
    ev(lib, "back()")
    assert ev(lib, "path.length") == 0

    # a track inside an album plays the album from that track
    ev(lib, 'selectCategory("albums")')
    qwait(lambda: ev(lib, "items.length") == 5)
    ev(lib, "activate(items[1])")
    qwait(lambda: ev(lib, "detail && !detail.loading") is True)
    ev(lib, "activate(detail.rows[2])")
    qwait(lambda: any(c == "player_queues/play_media" for c, _ in server.mock.commands))
    args = last_cmd(server.mock, "player_queues/play_media")
    assert args["media"] == "library://album/2"
    assert args["start_item"] == "library://track/3"
    assert args["option"] == "replace"
    ev(lib, "back()")

    # favorites from the list ...
    ev(lib, "toggleFavorite(items[0].item)")
    qwait(lambda: server.mock.library["albums"][0]["favorite"] is True)
    qwait(lambda: ev(lib, "isFavorite(items[0].item)") is True)

    # ... and for the current track
    np = find(full, "NowPlaying")
    qwait(lambda: ev(np, "!!mediaItem") is True)
    assert ev(np, "favorite") is False
    ev(np, "toggleFavorite()")
    qwait(lambda: server.mock.library["tracks"][1]["favorite"] is True)
    qwait(lambda: ev(np, "favorite") is True)
    show(full, window, 400, 640, "favorite-star")

    # recently played
    ev(lib, 'selectCategory("recent")')
    qwait(lambda: ev(lib, "items.length") == 2)

    # move playback from the kitchen to the office
    speakers = find(full, "SpeakersView")
    qwait(lambda: ev(speakers, "!!sourceQueue") is True)
    ev(root, 'client.transferQueue("kitchen", "office")')
    QtCore.QMetaObject.invokeMethod(root, "pick", QtCore.Q_ARG("QVariant", "office"))
    qwait(lambda: any(c == "player_queues/transfer" for c, _ in server.mock.commands))
    args = last_cmd(server.mock, "player_queues/transfer")
    assert args == {"source_queue_id": "kitchen", "target_queue_id": "office", "auto_play": True}
    qwait(lambda: root.property("playerId") == "office")
    qwait(lambda: ev(root, "playing") is True)
    assert errors() == []
