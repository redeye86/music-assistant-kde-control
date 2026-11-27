// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

Item {
    id: qv

    property bool active: false
    readonly property var ma: root.client
    // the active queue, or the player's own (possibly inactive) queue
    readonly property var queue: (ma.revision, ma.activeQueue(root.playerId) || ma.queues[root.playerId] || null)
    readonly property string queueId: queue ? queue.queue_id : ""
    readonly property int currentIndex: queue && queue.current_index !== null && queue.current_index !== undefined
                                        ? queue.current_index : -1
    property var items: []
    property bool loading: false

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
        if (currentIndex >= 0) list.positionViewAtIndex(currentIndex, ListView.Contain);
    }
    // the item count changes when something is added / removed
    readonly property int itemCount: queue ? queue.items : 0
    onItemCountChanged: refreshTimer.restart()
    Connections {
        target: qv.ma
        function onQueueItemsChanged(id) { if (id === qv.queueId) refreshTimer.restart(); }
    }
    Timer { id: refreshTimer; interval: 300; onTriggered: qv.refresh() }

    PlasmaComponents3.ScrollView {
        anchors.fill: parent
        contentWidth: availableWidth

        ListView {
            id: list
            model: qv.items
            clip: true
            reuseItems: true
            currentIndex: qv.currentIndex
            highlight: PlasmaExtras.Highlight {}
            highlightMoveDuration: 0

            delegate: PlasmaComponents3.ItemDelegate {
                id: row
                required property var modelData
                required property int index
                readonly property var mi: modelData.media_item || null
                width: ListView.view.width
                highlighted: index === qv.currentIndex

                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Image {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                        Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                        source: qv.ma.imageUrl(row.modelData, 64)
                        sourceSize.width: 64
                        sourceSize.height: 64
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: row.mi && row.mi.name ? row.mi.name : row.modelData.name
                            elide: Text.ElideRight
                            font.bold: row.highlighted
                            textFormat: Text.PlainText
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: row.mi && row.mi.artists ? row.mi.artists.map(a => a.name).join(", ") : ""
                            visible: text.length > 0
                            elide: Text.ElideRight
                            opacity: 0.7
                            font: Kirigami.Theme.smallFont
                            textFormat: Text.PlainText
                        }
                    }
                    PlasmaComponents3.ToolButton {
                        visible: row.hovered && row.index !== qv.currentIndex
                        icon.name: "list-remove"
                        display: PlasmaComponents3.AbstractButton.IconOnly
                        text: i18n("Remove from queue")
                        onClicked: qv.ma.deleteQueueItem(qv.queueId, row.modelData.queue_item_id)
                        PlasmaComponents3.ToolTip { text: parent.text }
                    }
                }
                onClicked: qv.ma.playIndex(qv.queueId, row.index)
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 2
        visible: list.count === 0 && !qv.loading
        iconName: "view-media-playlist"
        text: qv.queueId ? i18n("The queue is empty") : i18n("This speaker is not playing from Music Assistant")
        explanation: i18n("Pick something in the Library tab.")
    }
}
