"""Minimal stand-ins for the Plasma/Kirigami QML modules, for headless smoke tests.

Only `org.kde.plasma.plasmoid` (needs attached properties) and Kirigami's FormData are
implemented in Python; the remaining modules are plain QML files under ./stubs.
They mimic just enough API surface for the widget's QML to load and run.
"""

from __future__ import annotations

import enum
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import ClassVar

from PySide6.QtCore import Property, QEnum, QObject, QProcess, Signal, Slot
from PySide6.QtGui import QColor, QFont
from PySide6.QtQml import (
    ListProperty,
    QmlAttached,
    QmlElement,
    QQmlComponent,
    QQmlPropertyMap,
)
from PySide6.QtQuick import QQuickItem

STUBS_DIR = Path(__file__).parent / "stubs"

QML_IMPORT_NAME = "org.kde.plasma.plasmoid"
QML_IMPORT_MAJOR_VERSION = 1

def _load_default_config() -> dict[str, object]:
    """Entries and defaults of the real config/main.xml, typed like Plasma does."""
    xml = Path(__file__).resolve().parents[1] / "package/contents/config/main.xml"
    ns = {"k": "http://www.kde.org/standards/kcfg/1.0"}
    config: dict[str, object] = {}
    for entry in ET.parse(xml).getroot().iterfind(".//k:entry", ns):
        default = entry.findtext("k:default", "", ns).strip()
        kind = entry.get("type", "String")
        if kind == "Bool":
            config[entry.get("name")] = default == "true"
        elif kind == "Int":
            config[entry.get("name")] = int(default or 0)
        else:
            config[entry.get("name")] = default
    return config


DEFAULT_CONFIG = _load_default_config()


class InternalAction(QObject):
    triggeredCount = 0

    def __init__(self, text: str, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._text = text

    @Property(str, constant=True)
    def text(self) -> str:
        return self._text

    @Slot()
    def trigger(self) -> None:
        InternalAction.triggeredCount += 1


class PlasmoidAttached(QObject):
    """One shared instance - real Plasma resolves `Plasmoid` to the applet from any item."""

    iconChanged = Signal()
    statusChanged = Signal()
    contextualActionsChanged = Signal()
    instance: PlasmoidAttached | None = None

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._icon = ""
        self._status = 0
        self._actions: list[QObject] = []
        self._config = QQmlPropertyMap()
        self._config.setParent(self)
        for key, value in DEFAULT_CONFIG.items():
            self._config.insert(key, value)
        self._configure = InternalAction("Configure Music Assistant…", self)

    @Property(QObject, constant=True)
    def configuration(self) -> QObject:
        return self._config

    def _get_icon(self) -> str:
        return self._icon

    def _set_icon(self, value: str) -> None:
        if value != self._icon:
            self._icon = value
            self.iconChanged.emit()

    icon = Property(str, _get_icon, _set_icon, notify=iconChanged)

    def _get_status(self) -> int:
        return self._status

    def _set_status(self, value: int) -> None:
        if value != self._status:
            self._status = value
            self.statusChanged.emit()

    status = Property(int, _get_status, _set_status, notify=statusChanged)

    @Property(int, constant=True)
    def formFactor(self) -> int:
        return 2  # Horizontal

    @Property(int, constant=True)
    def containmentDisplayHints(self) -> int:
        return 0

    def _append_action(self, action: QObject) -> None:
        self._actions.append(action)
        self.contextualActionsChanged.emit()

    contextualActions = ListProperty(QObject, append=_append_action,
                                     notify=contextualActionsChanged)

    @Slot(str, result=QObject)
    def internalAction(self, name: str) -> QObject:
        return self._configure


@QmlElement
@QmlAttached(PlasmoidAttached)
class Plasmoid(QObject):
    @staticmethod
    def qmlAttachedProperties(cls, obj):  # noqa: ARG004 - PySide6 signature
        if PlasmoidAttached.instance is None:
            PlasmoidAttached.instance = PlasmoidAttached()
        return PlasmoidAttached.instance


@QmlElement
class PlasmoidItem(QQuickItem):
    changed = Signal()

    def __init__(self, parent: QQuickItem | None = None) -> None:
        super().__init__(parent)
        self._values: dict[str, object] = {
            "compactRepresentation": None,
            "fullRepresentation": None,
            "toolTipMainText": "",
            "toolTipSubText": "",
            "toolTipTextFormat": 0,
            "switchWidth": 0,
            "switchHeight": 0,
            "expanded": True,
        }

    def _prop(name, typ, changed=changed):  # noqa: N805 - property factory
        def getter(self):
            return self._values[name]

        def setter(self, value):
            self._values[name] = value
            self.changed.emit()

        return Property(typ, getter, setter, notify=changed)

    compactRepresentation = _prop("compactRepresentation", QQmlComponent)
    fullRepresentation = _prop("fullRepresentation", QQmlComponent)
    toolTipMainText = _prop("toolTipMainText", str)
    toolTipSubText = _prop("toolTipSubText", str)
    toolTipTextFormat = _prop("toolTipTextFormat", int)
    switchWidth = _prop("switchWidth", float)
    switchHeight = _prop("switchHeight", float)
    expanded = _prop("expanded", bool)
    del _prop


# ---------------------------------------------------------------- Kirigami.FormData
QML_IMPORT_NAME = "org.kde.kirigami"  # read by the decorator below


class FormDataAttached(QObject):
    changed = Signal()

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._label = ""
        self._section = False
        self._buddy = None

    def _gl(self):
        return self._label

    def _sl(self, v):
        self._label = v
        self.changed.emit()

    label = Property(str, _gl, _sl, notify=changed)

    def _gs(self):
        return self._section

    def _ss(self, v):
        self._section = v
        self.changed.emit()

    isSection = Property(bool, _gs, _ss, notify=changed)

    def _gb(self):
        return self._buddy

    def _sb(self, v):
        self._buddy = v
        self.changed.emit()

    buddyFor = Property(QObject, _gb, _sb, notify=changed)


@QmlElement
@QmlAttached(FormDataAttached)
class FormData(QObject):
    @staticmethod
    def qmlAttachedProperties(cls, obj):  # noqa: ARG004
        return FormDataAttached(obj)


# ---------------------------------------------------------------- Kirigami.Theme
class ThemeAttached(QObject):
    changed = Signal()

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._color_set = 0
        self._inherit = True

    def _const(value):  # noqa: N805 - property factory
        return Property(type(value), lambda self: value, constant=True)

    smallFont = _const(QFont("Sans", 8))
    defaultFont = _const(QFont("Sans", 10))
    textColor = _const(QColor("#232629"))
    highlightColor = _const(QColor("#3daee9"))
    disabledTextColor = _const(QColor("#a0a4a8"))
    alternateBackgroundColor = _const(QColor("#e0e0e0"))
    del _const

    def _gc(self):
        return self._color_set

    def _sc(self, v):
        self._color_set = v
        self.changed.emit()

    colorSet = Property(int, _gc, _sc, notify=changed)

    def _gi(self):
        return self._inherit

    def _si(self, v):
        self._inherit = v
        self.changed.emit()

    inherit = Property(bool, _gi, _si, notify=changed)


@QmlElement
@QmlAttached(ThemeAttached)
class Theme(QObject):
    @QEnum
    class ColorSet(enum.IntEnum):
        View = 0
        Window = 1
        Button = 2
        Selection = 3
        Tooltip = 4
        Complementary = 5
        Header = 6

    @staticmethod
    def qmlAttachedProperties(cls, obj):  # noqa: ARG004
        return ThemeAttached(obj)


QML_IMPORT_NAME = "org.kde.plasma.plasma5support"


@QmlElement
class DataSource(QObject):
    """The "executable" engine: runs each connected source as a shell command."""

    newData = Signal(str, "QVariantMap", arguments=["sourceName", "data"])
    engineChanged = Signal()
    connectedSourcesChanged = Signal()
    # every command run, for assertions
    history: ClassVar[list[str]] = []

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._engine = ""
        self._procs: dict[str, QProcess] = {}

    def _ge(self) -> str:
        return self._engine

    def _se(self, v: str) -> None:
        self._engine = v
        self.engineChanged.emit()

    engine = Property(str, _ge, _se, notify=engineChanged)

    @Property("QStringList", notify=connectedSourcesChanged)
    def connectedSources(self) -> list[str]:
        return list(self._procs)

    @Slot(str)
    def connectSource(self, source: str) -> None:
        if source in self._procs:
            return
        DataSource.history.append(source)
        proc = QProcess(self)
        self._procs[source] = proc

        def done(code: int, _status) -> None:
            out = bytes(proc.readAllStandardOutput()).decode(errors="replace")
            err = bytes(proc.readAllStandardError()).decode(errors="replace")
            if self._procs.get(source) is proc:
                self.newData.emit(source, {"exit code": code, "stdout": out, "stderr": err})

        proc.finished.connect(done)
        proc.start("sh", ["-c", source])
        self.connectedSourcesChanged.emit()

    @Slot(str)
    def disconnectSource(self, source: str) -> None:
        self._procs.pop(source, None)
        self.connectedSourcesChanged.emit()


def plasmoid() -> PlasmoidAttached:
    if PlasmoidAttached.instance is None:
        PlasmoidAttached.instance = PlasmoidAttached()
    return PlasmoidAttached.instance
