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
    // speakers playing in sync are shown together: [{leader, members: [ids]}], in list order
    readonly property var blocks: {
        const ids = (ma.revision, ma.playerIds);
        const members = {};
        for (const id of ids) {
            const p = ma.player(id);
            if (p && p.synced_to && p.synced_to !== id && ids.indexOf(p.synced_to) >= 0)
                (members[p.synced_to] = members[p.synced_to] || []).push(id);
        }
        const out = [];
        for (const id of ids) {
            const p = ma.player(id);
            if (p && p.synced_to && members[p.synced_to] && members[p.synced_to].indexOf(id) >= 0)
                continue;  // shown inside its group
            out.push({ leader: id, members: members[id] || [] });
        }
        return out;
    }
    contentWidth: availableWidth
    // vertical scrolling only; a horizontal bar would be pointless
    QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

    ListView {
        id: list
        flickableDirection: Flickable.VerticalFlick
        model: sv.blocks
        clip: true
        spacing: Kirigami.Units.smallSpacing

        delegate: Item {
            id: block
            required property var modelData
            readonly property bool isGroup: modelData.members.length > 0
            readonly property var ids: [modelData.leader].concat(modelData.members)
            readonly property var leaderPlayer: (sv.ma.revision, sv.ma.player(modelData.leader))
            readonly property bool hasSelected: ids.indexOf(root.playerId) >= 0
            width: ListView.view.width
            height: blockColumn.implicitHeight + (isGroup ? frame.padding * 2 : 0)

            // frame around a group
            Rectangle {
                id: frame
                readonly property real padding: Kirigami.Units.smallSpacing
                anchors.fill: parent
                visible: block.isGroup
                radius: Kirigami.Units.cornerRadius * 2.5
                color: root.style.surfaceSubtle
                border.width: 1
                border.color: block.hasSelected ? root.style.accent : root.style.surfaceStrong
            }

            ColumnLayout {
                id: blockColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: block.isGroup ? frame.padding : 0
                spacing: Kirigami.Units.smallSpacing

                // group header: name and the volume of the whole group
                ColumnLayout {
                    visible: block.isGroup
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.smallSpacing * 2
                    Layout.rightMargin: Kirigami.Units.smallSpacing * 2
                    Layout.topMargin: Kirigami.Units.smallSpacing
                    spacing: 0
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        Kirigami.Icon {
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Layout.preferredWidth
                            source: "link"
                            isMask: true
                            color: root.style.textMuted
                        }
                        Text {
                            Layout.fillWidth: true
                            text: i18np("Group · %1 speaker", "Group · %1 speakers", block.ids.length)
                            color: root.style.textMuted
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize > 0 ? Kirigami.Theme.smallFont.pixelSize : 11
                            font.pointSize: -1
                            font.weight: Font.DemiBold
                            font.capitalization: Font.AllUppercase
                            font.letterSpacing: 0.8
                        }
                    }
                    VolumeRow {
                        objectName: "groupVolume"
                        Layout.fillWidth: true
                        playerId: block.modelData.leader
                        group: true
                        visible: !!block.leaderPlayer && block.leaderPlayer.powered !== false
                    }
                }

                Repeater {
                    model: block.ids
                    delegate: SpeakerRow {
                        Layout.fillWidth: true
                    }
                }
            }
        }
    }

    component SpeakerRow: QQC2.ItemDelegate {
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
                            // inside the group frame of its leader: no need to repeat it
                            if (p.synced_to && sv.ma.players[p.synced_to])
                                return sv.ma.playerIds.indexOf(p.synced_to) >= 0
                                    ? "" : i18n("Synced to %1", sv.ma.players[p.synced_to].name);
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

    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        visible: list.count === 0
        iconName: "audio-speakers"
        text: i18n("No speakers")
    }
}
