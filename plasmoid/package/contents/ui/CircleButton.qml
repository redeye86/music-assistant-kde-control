// SPDX-License-Identifier: MIT
// A round icon button for the dark popup (transport controls, header actions).
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

QQC2.AbstractButton {
    id: button

    property string iconName
    property int iconSize: Kirigami.Units.iconSizes.smallMedium
    property int size: Kirigami.Units.gridUnit * 2.4
    // "plain": icon only; "soft": translucent circle; "accent": tinted circle; "primary": light circle
    property string variant: "plain"
    property color iconColor: root.style.text

    implicitWidth: size
    implicitHeight: size
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    Accessible.name: text
    opacity: enabled ? 1 : 0.4

    background: Rectangle {
        radius: width / 2
        color: {
            switch (button.variant) {
            case "primary": return root.style.playButton;
            case "accent": return root.style.accentSoft;
            case "soft": return root.style.surface;
            default: return button.hovered ? root.style.surfaceSubtle : "transparent";
            }
        }
        border.width: button.visualFocus ? 2 : 0
        border.color: root.style.accent
        scale: button.pressed ? 0.94 : 1
        Behavior on scale { NumberAnimation { duration: Kirigami.Units.shortDuration } }
    }

    contentItem: Item {
        Kirigami.Icon {
            anchors.centerIn: parent
            width: button.iconSize
            height: button.iconSize
            source: button.iconName
            isMask: true
            color: button.variant === "primary" ? root.style.playButtonIcon
                 : (button.variant === "accent" ? root.style.accent : button.iconColor)
        }
    }

    PlasmaComponents3.ToolTip {
        text: button.text
        visible: button.hovered && button.text.length > 0
    }
}
