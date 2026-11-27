// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

RowLayout {
    id: vr

    property string playerId
    // true: control the group volume when the player leads a group
    property bool group: false

    readonly property var ma: root.client
    readonly property var player: (ma.revision, ma.player(playerId))
    readonly property bool useGroup: group && ma.usesGroupVolume(player)
    readonly property int level: !player ? 0 : (useGroup ? (player.group_volume || 0) : (player.volume_level || 0))
    readonly property bool muted: !!player && (useGroup ? !!player.group_volume_muted : !!player.volume_muted)
    readonly property var features: player ? (player.supported_features || []) : []
    readonly property bool canSet: useGroup || features.indexOf("volume_set") >= 0
                                   || (player && player.volume_control && player.volume_control !== "none")
    readonly property bool canMute: useGroup || features.indexOf("volume_mute") >= 0
                                    || (player && player.mute_control && player.mute_control !== "none")

    spacing: Kirigami.Units.smallSpacing
    enabled: !!player && canSet

    function apply(v) {
        if (useGroup) ma.setVolume(playerId, v);
        else ma.setMemberVolume(playerId, v);
    }

    CircleButton {
        size: Kirigami.Units.gridUnit * 1.8
        iconSize: Kirigami.Units.iconSizes.small
        iconColor: root.style.textMuted
        iconName: {
            if (vr.muted || vr.level === 0) return "audio-volume-muted";
            if (vr.level < 34) return "audio-volume-low";
            if (vr.level < 67) return "audio-volume-medium";
            return "audio-volume-high";
        }
        text: vr.muted ? i18n("Unmute") : i18n("Mute")
        enabled: vr.canMute
        onClicked: {
            if (vr.useGroup) vr.ma.setMuted(vr.playerId, !vr.muted);
            else vr.ma.send("players/cmd/volume_mute", { player_id: vr.playerId, muted: !vr.muted });
        }
    }

    ThinSlider {
        id: slider
        Layout.fillWidth: true
        from: 0
        to: 100
        stepSize: 1
        fillColor: root.style.textMuted
        handleColor: "#d6dadd"
        Accessible.name: i18n("Volume")
        Binding on value {
            when: !slider.pressed && !sendTimer.running
            value: vr.level
            restoreMode: Binding.RestoreNone
        }
        // throttle: at most one command every 150 ms while dragging
        onMoved: if (!sendTimer.running) { vr.apply(value); sendTimer.start(); } else sendTimer.dirty = true
        onPressedChanged: if (!pressed) vr.apply(value)
        Timer {
            id: sendTimer
            interval: 150
            property bool dirty: false
            onTriggered: if (dirty) { dirty = false; vr.apply(slider.value); }
        }
    }

    Text {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 1.5
        horizontalAlignment: Text.AlignRight
        text: Math.round(slider.value)
        font: Kirigami.Theme.smallFont
        color: root.style.textMuted
    }
}
