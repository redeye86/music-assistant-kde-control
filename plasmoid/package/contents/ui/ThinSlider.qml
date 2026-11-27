// SPDX-License-Identifier: MIT
// A slim slider: thin rounded track, light fill and a round handle.
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

QQC2.Slider {
    id: slider

    property color fillColor: root.style.text
    property color handleColor: root.style.text
    property int trackHeight: 4

    implicitHeight: Kirigami.Units.gridUnit * 1.4
    // keep the round handle inside the item, away from the popup edge
    leftPadding: 8
    rightPadding: 8
    hoverEnabled: true
    opacity: enabled ? 1 : 0.4

    background: Item {
        x: slider.leftPadding
        width: slider.availableWidth
        height: slider.height

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: slider.trackHeight
            radius: height / 2
            color: root.style.track

            Rectangle {
                width: slider.visualPosition * parent.width
                height: parent.height
                radius: parent.radius
                color: slider.fillColor
            }
        }
    }

    handle: Rectangle {
        readonly property int d: slider.pressed || slider.hovered || slider.visualFocus ? 14 : 12
        x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
        y: slider.topPadding + (slider.availableHeight - height) / 2
        width: d
        height: d
        radius: d / 2
        color: slider.handleColor
        border.width: slider.visualFocus ? 2 : 0
        border.color: root.style.accent
        Behavior on width { NumberAnimation { duration: Kirigami.Units.shortDuration } }
        Behavior on height { NumberAnimation { duration: Kirigami.Units.shortDuration } }
    }
}
