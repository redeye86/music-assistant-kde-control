// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as QQC2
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
        // vertical scrolling only; a horizontal bar would be pointless
        QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

        ListView {
            id: list
            flickableDirection: Flickable.VerticalFlick
            model: qv.items
            clip: true
            reuseItems: true
            currentIndex: qv.currentIndex
            spacing: 2

            delegate: QQC2.ItemDelegate {
                id: row
                required property var modelData
                required property int index
                readonly property var mi: modelData.media_item || null
                readonly property bool current: index === qv.currentIndex
                width: ListView.view.width
                padding: Kirigami.Units.smallSpacing * 2
                topInset: upNext.visible ? upNext.height : 0
                topPadding: padding + topInset
                hoverEnabled: true

                // "Up next" caption above the first upcoming track
                Text {
                    id: upNext
                    visible: row.index === qv.currentIndex + 1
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
                        Rectangle {
                            anchors.fill: parent
                            visible: row.current && root.playing
                            color: Qt.rgba(0, 0, 0, 0.45)
                            EqualizerBars {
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
