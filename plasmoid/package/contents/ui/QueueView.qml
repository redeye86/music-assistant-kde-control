// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

Item {
    id: qv

    property bool active: false
    readonly property alias listView: list
    readonly property var ma: root.client
    // the active queue, or the player's own (possibly inactive) queue
    readonly property var queue: (ma.revision, ma.activeQueue(root.playerId) || ma.queues[root.playerId] || null)
    readonly property string queueId: queue ? queue.queue_id : ""
    readonly property int currentIndex: queue && queue.current_index !== null && queue.current_index !== undefined
                                        ? queue.current_index : -1
    property var items: []
    property bool loading: false
    readonly property string filterText: filter.text.trim()
    readonly property var shownItems: filterText ? items.filter(matches) : items

    // case and accent insensitive
    function fold(text) {
        let t = String(text || "");
        try { t = t.normalize("NFD").replace(/[\u0300-\u036f]/g, ""); } catch (e) {}
        return t.toLowerCase();
    }

    function matches(qi) {
        const mi = qi.media_item || {};
        const hay = fold([qi.name, mi.name, mi.artists ? mi.artists.map(a => a.name).join(" ") : "",
                          mi.album ? mi.album.name : ""].join(" "));
        return fold(filterText).split(/\s+/).filter(w => w).every(w => hay.indexOf(w) >= 0);
    }

    function indexOf(qi) { return items.indexOf(qi); }

    // ------------------------------------------------------------ drag & drop
    // reordering works on the full queue only (not while searching)
    readonly property bool canReorder: !filterText && items.length > 1
    property int dragFrom: -1
    property int dropIndex: -1      // insert position 0..items.length while dragging

    function dragTo(y) {
        // scroll when dragging near the edges
        const edge = Kirigami.Units.gridUnit * 1.5;
        const inView = y - list.contentY;
        if (inView < edge) list.contentY = Math.max(list.originY, list.contentY - edge / 2);
        else if (inView > list.height - edge)
            list.contentY = Math.min(list.originY + Math.max(0, list.contentHeight - list.height),
                                     list.contentY + edge / 2);
        let idx = list.indexAt(Kirigami.Units.gridUnit, y);
        if (idx < 0) {
            dropIndex = y < 0 ? 0 : items.length;
            return;
        }
        const item = list.itemAtIndex(idx);
        dropIndex = item && y > item.y + item.height / 2 ? idx + 1 : idx;
    }

    function finishDrag() {
        const from = dragFrom, to = dropIndex;
        dragFrom = -1;
        dropIndex = -1;
        if (from < 0 || to < 0) return;
        moveItem(from, to > from ? to - 1 : to);
    }

    // move the item at `from` so it ends up at index `to`
    function moveItem(from, to) {
        if (from === to || from < 0 || to < 0 || from >= items.length || to >= items.length) return;
        const qi = items[from];
        const copy = items.slice();
        copy.splice(to, 0, copy.splice(from, 1)[0]);
        items = copy;          // shown right away; the refresh afterwards confirms it
        ma.moveQueueItem(queueId, qi.queue_item_id, to - from);
    }

    function showMenu(qi) {
        itemMenu.target = qi;
        itemMenu.index = indexOf(qi);
        itemMenu.popup();
    }

    function refresh() {
        if (!active || !queueId) {
            if (!queueId) items = [];
            return;
        }
        loading = true;
        const forQueue = queueId;
        ma.fetchQueueItems(forQueue, function (result) {
            if (forQueue !== qv.queueId) return;
            qv.items = result || [];
            qv.loading = false;
        });
    }

    onActiveChanged: refresh()
    onQueueIdChanged: refresh()
    onCurrentIndexChanged: {
        refresh();
        if (currentIndex >= 0 && !filterText) list.positionViewAtIndex(currentIndex, ListView.Contain);
    }
    // the item count changes when something is added / removed
    readonly property int itemCount: queue ? queue.items : 0
    onItemCountChanged: refreshTimer.restart()
    Connections {
        target: qv.ma
        function onQueueItemsChanged(id) { if (id === qv.queueId) refreshTimer.restart(); }
    }
    Timer { id: refreshTimer; interval: 300; onTriggered: qv.refresh() }

    // ------------------------------------------------------------ header
    RowLayout {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Kirigami.Units.smallSpacing
        visible: qv.items.length > 0
        spacing: Kirigami.Units.smallSpacing

        PlasmaExtras.SearchField {
            id: filter
            Layout.fillWidth: true
            placeholderText: i18n("Search in queue…")
        }
        Text {
            text: qv.filterText ? i18n("%1 of %2", qv.shownItems.length, qv.items.length)
                                : i18np("%1 track", "%1 tracks", qv.queue ? qv.queue.items : qv.items.length)
            color: root.style.textMuted
            font: Kirigami.Theme.smallFont
        }
        CircleButton {
            size: Kirigami.Units.gridUnit * 1.6
            iconSize: Kirigami.Units.iconSizes.small
            iconColor: root.style.textSecondary
            iconName: "edit-clear-all"
            text: i18n("Clear queue")
            onClicked: clearMenu.popup()
        }
    }

    PlasmaComponents3.Menu {
        id: clearMenu
        PlasmaComponents3.MenuItem {
            text: i18n("Clear queue and stop playback")
            icon.name: "edit-clear-all"
            onTriggered: qv.ma.clearQueue(qv.queueId)
        }
    }

    PlasmaComponents3.ScrollView {
        anchors.fill: parent
        anchors.topMargin: header.visible ? header.height + Kirigami.Units.smallSpacing * 2 : 0
        contentWidth: availableWidth
        // vertical scrolling only; a horizontal bar would be pointless
        QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

        ListView {
            id: list
            flickableDirection: Flickable.VerticalFlick
            interactive: qv.dragFrom < 0
            model: qv.shownItems
            clip: true
            reuseItems: true
            currentIndex: qv.filterText ? -1 : qv.currentIndex
            spacing: 2

            // where a dragged track will land
            Rectangle {
                parent: list.contentItem
                z: 10
                visible: qv.dropIndex >= 0 && qv.dragFrom >= 0
                         && qv.dropIndex !== qv.dragFrom && qv.dropIndex !== qv.dragFrom + 1
                x: Kirigami.Units.smallSpacing
                width: list.width - Kirigami.Units.smallSpacing * 2
                height: 2
                radius: 1
                color: root.style.accent
                y: {
                    if (!visible) return 0;
                    const last = list.itemAtIndex(qv.items.length - 1);
                    const at = list.itemAtIndex(qv.dropIndex);
                    if (at) return at.y - 1;
                    return last ? last.y + last.height - 1 : 0;
                }
            }

            delegate: QQC2.ItemDelegate {
                id: row
                required property var modelData
                required property int index
                readonly property var mi: modelData.media_item || null
                // position in the whole queue (differs from `index` while filtering)
                readonly property int queueIndex: qv.filterText ? qv.indexOf(modelData) : index
                readonly property bool current: queueIndex === qv.currentIndex
                width: ListView.view.width
                padding: Kirigami.Units.smallSpacing * 2
                topInset: upNext.visible ? upNext.height : 0
                topPadding: padding + topInset
                hoverEnabled: true

                // "Up next" caption above the first upcoming track
                Text {
                    id: upNext
                    visible: !qv.filterText && row.index === qv.currentIndex + 1
                    x: row.padding
                    height: implicitHeight + Kirigami.Units.largeSpacing
                    verticalAlignment: Text.AlignBottom
                    text: i18n("Up next")
                    color: root.style.textMuted
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize > 0 ? Kirigami.Theme.smallFont.pixelSize : 11
                    font.pointSize: -1
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.8
                }

                opacity: qv.dragFrom === row.queueIndex ? 0.4 : 1
                background: Rectangle {
                    radius: Kirigami.Units.cornerRadius * 1.5
                    color: row.current ? root.style.accentSoft
                         : (row.hovered ? root.style.surfaceSubtle : "transparent")
                    border.width: row.visualFocus ? 2 : 0
                    border.color: root.style.accent
                }

                contentItem: RowLayout {
                    spacing: Kirigami.Units.largeSpacing
                    Rectangle {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.medium + 8
                        Layout.preferredHeight: Layout.preferredWidth
                        radius: Kirigami.Units.cornerRadius
                        color: Qt.rgba(1, 1, 1, 0.08)
                        clip: true
                        Image {
                            id: thumb
                            anchors.fill: parent
                            source: qv.ma.imageUrl(row.modelData, 64)
                            sourceSize.width: 80
                            sourceSize.height: 80
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                        }
                        // drag handle on the cover
                        Rectangle {
                            id: grip
                            anchors.fill: parent
                            visible: qv.canReorder && !row.current && (row.hovered || gripDrag.active)
                            color: Qt.rgba(0, 0, 0, 0.55)
                            Kirigami.Icon {
                                anchors.centerIn: parent
                                width: Kirigami.Units.iconSizes.small
                                height: width
                                source: "handle-sort"
                                isMask: true
                                color: "white"
                            }
                            HoverHandler { cursorShape: gripDrag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor }
                            DragHandler {
                                id: gripDrag
                                target: null
                                xAxis.enabled: false
                                // the list must not scroll instead
                                grabPermissions: PointerHandler.CanTakeOverFromAnything
                                onActiveChanged: {
                                    if (active) {
                                        qv.dragFrom = row.queueIndex;
                                        qv.dropIndex = row.queueIndex;
                                    } else {
                                        qv.finishDrag();
                                    }
                                }
                                onCentroidChanged: {
                                    if (!active) return;
                                    const p = grip.mapToItem(list.contentItem, centroid.position.x, centroid.position.y);
                                    qv.dragTo(p.y);
                                }
                            }
                            QQC2.ToolTip.visible: row.hovered && !gripDrag.active
                            QQC2.ToolTip.delay: 700
                            QQC2.ToolTip.text: i18n("Drag to move")
                        }
                        Rectangle {
                            anchors.fill: parent
                            visible: row.current && root.playing && Plasmoid.configuration.barsAnimation !== "hidden"
                            color: Qt.rgba(0, 0, 0, 0.45)
                            EqualizerBars {
                                motion: Plasmoid.configuration.barsAnimation
                                anchors.centerIn: parent
                                width: parent.width * 0.42
                                height: width
                                running: true
                                color: root.style.accent
                            }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            text: row.mi && row.mi.name ? row.mi.name : row.modelData.name
                            elide: Text.ElideRight
                            color: row.current ? root.style.accent : root.style.text
                            font.weight: row.current ? Font.DemiBold : Font.Normal
                            textFormat: Text.PlainText
                        }
                        Text {
                            Layout.fillWidth: true
                            text: row.mi && row.mi.artists ? row.mi.artists.map(a => a.name).join(", ") : ""
                            visible: text.length > 0
                            elide: Text.ElideRight
                            color: root.style.textMuted
                            font: Kirigami.Theme.smallFont
                            textFormat: Text.PlainText
                        }
                    }
                    CircleButton {
                        visible: (row.hovered || activeFocus) && !row.current
                        size: Kirigami.Units.gridUnit * 1.6
                        iconSize: Kirigami.Units.iconSizes.small
                        iconColor: root.style.textMuted
                        iconName: "list-remove"
                        text: i18n("Remove from queue")
                        onClicked: qv.ma.deleteQueueItem(qv.queueId, row.modelData.queue_item_id)
                    }
                    CircleButton {
                        visible: row.hovered || activeFocus
                        size: Kirigami.Units.gridUnit * 1.6
                        iconSize: Kirigami.Units.iconSizes.small
                        iconColor: root.style.textMuted
                        iconName: "overflow-menu"
                        text: i18n("More options")
                        onClicked: qv.showMenu(row.modelData)
                    }
                    Text {
                        visible: !(row.hovered && !row.current) && row.modelData.duration > 0
                        text: {
                            const d = Math.floor(row.modelData.duration || 0);
                            return Math.floor(d / 60) + ":" + String(d % 60).padStart(2, "0");
                        }
                        color: root.style.textMuted
                        font: Kirigami.Theme.smallFont
                    }
                }
                onClicked: qv.ma.playIndex(qv.queueId, row.queueIndex)

                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: qv.showMenu(row.modelData)
                }
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 2
        visible: list.count === 0 && !qv.loading
        iconName: qv.filterText ? "edit-find" : "view-media-playlist"
        text: qv.filterText ? i18n("Nothing found")
            : qv.queueId ? i18n("The queue is empty") : i18n("This speaker is not playing from Music Assistant")
        explanation: qv.filterText ? "" : i18n("Pick something in the Library tab.")
    }

    // ------------------------------------------------------------ item menu
    PlasmaComponents3.Menu {
        id: itemMenu
        property var target: null
        property int index: -1
        readonly property bool isCurrent: index === qv.currentIndex
        readonly property string itemId: target ? target.queue_item_id : ""

        PlasmaComponents3.MenuItem {
            text: i18n("Play now")
            icon.name: "media-playback-start"
            onTriggered: qv.ma.playIndex(qv.queueId, itemMenu.index)
        }
        PlasmaComponents3.MenuItem {
            // pos_shift 0 = right after the current track
            visible: !itemMenu.isCurrent && itemMenu.index !== qv.currentIndex + 1
            height: visible ? implicitHeight : 0
            text: i18n("Play next")
            icon.name: "media-playlist-play"
            onTriggered: qv.ma.moveQueueItem(qv.queueId, itemMenu.itemId, 0)
        }
        PlasmaComponents3.MenuItem {
            enabled: itemMenu.index > 0
            text: i18n("Move up")
            icon.name: "go-up"
            onTriggered: qv.ma.moveQueueItem(qv.queueId, itemMenu.itemId, -1)
        }
        PlasmaComponents3.MenuItem {
            enabled: itemMenu.index >= 0 && itemMenu.index < qv.items.length - 1
            text: i18n("Move down")
            icon.name: "go-down"
            onTriggered: qv.ma.moveQueueItem(qv.queueId, itemMenu.itemId, 1)
        }
        PlasmaComponents3.MenuSeparator {}
        PlasmaComponents3.MenuItem {
            enabled: !itemMenu.isCurrent
            text: i18n("Remove from queue")
            icon.name: "list-remove"
            onTriggered: qv.ma.deleteQueueItem(qv.queueId, itemMenu.itemId)
        }
    }
}
