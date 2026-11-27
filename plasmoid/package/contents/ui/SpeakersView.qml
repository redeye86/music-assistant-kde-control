// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaComponents3.ScrollView {
    id: sv

    readonly property var ma: root.client
    readonly property var leader: root.player
    // queue of the selected speaker, if it has something to hand over
    readonly property var sourceQueue: {
        const q = (ma.revision, ma.activeQueue(root.playerId));
        return q && q.items > 0 ? q : null;
    }
    contentWidth: availableWidth
    // vertical scrolling only; a horizontal bar would be pointless
    QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

    ListView {
        id: list
        flickableDirection: Flickable.VerticalFlick
        model: sv.ma.playerIds
        clip: true
        spacing: Kirigami.Units.smallSpacing

        delegate: QQC2.ItemDelegate {
            id: row
            required property string modelData
            readonly property var p: (sv.ma.revision, sv.ma.player(modelData))
            readonly property bool isSelected: modelData === root.playerId
            readonly property bool inGroup: !!p && !!sv.leader && p.synced_to === sv.leader.player_id
            readonly property bool groupable: {
                if (!p || !sv.leader || isSelected) return false;
                if (sv.leader.synced_to) return false;  // selected player is itself a member
                const features = sv.leader.supported_features || [];
                if (features.indexOf("set_members") < 0) return false;
                const allowed = sv.leader.can_group_with || [];
                return allowed.length === 0 || allowed.indexOf(modelData) >= 0
                       || allowed.indexOf(p.provider) >= 0 || inGroup;
            }
            readonly property bool hasPower: !!p && ((p.supported_features || []).indexOf("power") >= 0
                                             || (p.power_control && p.power_control !== "none"))

            width: ListView.view.width

            hoverEnabled: true
            padding: Kirigami.Units.smallSpacing * 2
            background: Rectangle {
                radius: Kirigami.Units.cornerRadius * 2
                color: row.isSelected ? root.style.accentSoft
                     : (row.hovered ? root.style.surfaceStrong : root.style.surfaceSubtle)
                border.width: row.visualFocus ? 2 : 0
                border.color: root.style.accent
            }
            onClicked: root.pick(modelData)

            contentItem: ColumnLayout {
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    Kirigami.Icon {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                        Layout.preferredHeight: Layout.preferredWidth
                        isMask: true
                        color: row.p && row.p.playback_state === "playing" ? root.style.accent : root.style.textSecondary
                        source: {
                            if (!row.p) return "audio-speakers";
                            if (row.p.playback_state === "playing") return "media-playback-playing";
                            if (row.p.playback_state === "paused") return "media-playback-paused";
                            return (row.p.group_members || []).length > 1 ? "audio-speakers-symbolic" : "audio-speakers";
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            text: row.p ? row.p.name : row.modelData
                            color: root.style.text
                            font.weight: row.isSelected ? Font.DemiBold : Font.Normal
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                        Text {
                            Layout.fillWidth: true
                            font: Kirigami.Theme.smallFont
                            color: root.style.textMuted
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            visible: text.length > 0
                            text: {
                                const p = row.p;
                                if (!p) return "";
                                if (p.powered === false) return i18n("Off");
                                if (p.synced_to && sv.ma.players[p.synced_to])
                                    return i18n("Synced to %1", sv.ma.players[p.synced_to].name);
                                const m = p.current_media;
                                if (m && p.playback_state !== "idle")
                                    return [m.artist, m.title].filter(x => !!x).join(" – ");
                                return "";
                            }
                        }
                    }
                    PlasmaComponents3.CheckBox {
                        visible: row.groupable
                        text: i18nc("join the selected speaker's group", "Join")
                        checked: row.inGroup
                        onToggled: {
                            if (checked) sv.ma.setMembers(sv.leader.player_id, [row.modelData], []);
                            else sv.ma.setMembers(sv.leader.player_id, [], [row.modelData]);
                        }
                        PlasmaComponents3.ToolTip {
                            text: i18n("Play in sync with %1", sv.leader ? sv.leader.name : "")
                        }
                    }
                    CircleButton {
                        visible: !!sv.sourceQueue && !row.isSelected && !row.inGroup
                                 && !!row.p && !row.p.synced_to
                        size: Kirigami.Units.gridUnit * 1.8
                        iconSize: Kirigami.Units.iconSizes.small
                        iconName: "document-send"
                        iconColor: root.style.textMuted
                        text: i18n("Move playback here")
                        onClicked: {
                            sv.ma.transferQueue(sv.sourceQueue.queue_id, row.modelData);
                            root.pick(row.modelData);
                        }
                    }
                    CircleButton {
                        readonly property bool on: !!row.p && row.p.powered !== false
                        visible: row.hasPower
                        size: Kirigami.Units.gridUnit * 1.8
                        iconSize: Kirigami.Units.iconSizes.small
                        iconName: "system-shutdown"
                        variant: on ? "accent" : "plain"
                        iconColor: root.style.textMuted
                        text: on ? i18n("Turn off") : i18n("Turn on")
                        onClicked: sv.ma.setPower(row.modelData, !on)
                    }
                }

                VolumeRow {
                    Layout.fillWidth: true
                    playerId: row.modelData
                    group: false
                    visible: !!row.p && row.p.powered !== false
                }
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        visible: list.count === 0
        iconName: "audio-speakers"
        text: i18n("No speakers")
    }
}
