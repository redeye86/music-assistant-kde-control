// SPDX-License-Identifier: MIT
// Three bars that bounce while playing and lie flat when paused.
// motion: "animated" (bounce while playing) or "static" (fixed bars of different heights);
// users can also pick "hidden", which the callers handle by not showing the bars.
import QtQuick

Item {
    id: eq

    property bool running: false
    property color color: "white"
    property string motion: "animated"
    readonly property bool animate: running && motion === "animated"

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
                    running: eq.animate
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
                    height: slot.height * (eq.animate ? slot.level
                                          : eq.running ? slot.modelData : 0.28)
                }
            }
        }
    }
}
