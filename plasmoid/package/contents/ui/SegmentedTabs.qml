// SPDX-License-Identifier: MIT
// Segmented control used as tab bar: equal-width segments on a translucent track.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Rectangle {
    id: tabs

    property var model: []          // labels
    property int currentIndex: 0

    implicitHeight: Kirigami.Units.gridUnit * 2.2
    radius: Kirigami.Units.cornerRadius * 2
    color: root.style.surfaceSubtle
    Accessible.role: Accessible.PageTabList

    RowLayout {
        anchors.fill: parent
        anchors.margins: 3
        spacing: 3

        Repeater {
            model: tabs.model
            delegate: QQC2.AbstractButton {
                id: seg
                required property string modelData
                required property int index
                readonly property bool selected: index === tabs.currentIndex
                Layout.fillWidth: true
                Layout.fillHeight: true
                text: modelData
                hoverEnabled: true
                focusPolicy: Qt.StrongFocus
                Accessible.role: Accessible.PageTab
                Accessible.name: text
                onClicked: tabs.currentIndex = index

                background: Rectangle {
                    radius: Kirigami.Units.cornerRadius * 1.5
                    color: seg.selected ? root.style.surfaceStrong
                         : (seg.hovered ? Qt.rgba(1, 1, 1, 0.04) : "transparent")
                    border.width: seg.visualFocus ? 2 : 0
                    border.color: root.style.accent
                }
                contentItem: Text {
                    text: seg.text
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    font.weight: seg.selected ? Font.DemiBold : Font.Normal
                    color: seg.selected ? root.style.text : root.style.textMuted
                }
            }
        }
    }
}
