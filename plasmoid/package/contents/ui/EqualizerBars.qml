// SPDX-License-Identifier: MIT
// Three bars that bounce while playing and lie flat when paused.
import QtQuick

Item {
    id: eq

    property bool running: false
    property color color: "white"

    Row {
        anchors.fill: parent
        spacing: eq.width * 0.14

        Repeater {
            model: [0.55, 1.0, 0.75]
            delegate: Item {
                id: slot
                required property real modelData
                required property int index
                width: (eq.width - 2 * eq.width * 0.14) / 3
                height: eq.height

                // animated level (0..1); the height binding stays intact
                property real level: slot.modelData
                SequentialAnimation on level {
                    running: eq.running
                    loops: Animation.Infinite
                    PauseAnimation { duration: slot.index * 110 }
                    NumberAnimation { to: 0.3; duration: 380 + slot.index * 70; easing.type: Easing.InOutSine }
                    NumberAnimation { to: slot.modelData; duration: 380 + slot.index * 70; easing.type: Easing.InOutSine }
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    radius: width / 3
                    color: eq.color
                    height: slot.height * (eq.running ? slot.level : 0.28)
                }
            }
        }
    }
}
