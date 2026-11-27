// SPDX-License-Identifier: MIT
// Speaker picker in the header: a pill with the player name, a "+ N" badge for grouped
// speakers and a menu listing all players.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

QQC2.AbstractButton {
    id: pill

    readonly property var ma: root.client
    readonly property var player: root.player
    readonly property var members: {
        ma.revision;
        if (!player) return [];
        return (player.group_members || []).filter(m => m !== player.player_id)
            .map(m => ma.players[m] ? ma.players[m].name : m);
    }

    implicitHeight: Kirigami.Units.gridUnit * 2.2
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    text: player ? player.name : ""
    Accessible.name: i18n("Choose speaker: %1", text)
    onClicked: menu.popup(pill, 0, pill.height + 4)

    background: Rectangle {
        radius: height / 2
        color: pill.hovered || menu.visible ? root.style.surfaceStrong : root.style.surface
        border.width: pill.visualFocus ? 2 : 0
        border.color: root.style.accent
    }

    contentItem: RowLayout {
        spacing: Kirigami.Units.smallSpacing * 2
        Item { Layout.preferredWidth: Kirigami.Units.smallSpacing }
        Kirigami.Icon {
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
            source: "audio-speakers-symbolic"
            isMask: true
            color: root.style.text
        }
        Text {
            text: pill.text
            color: root.style.text
            font.weight: Font.DemiBold
            elide: Text.ElideRight
            Layout.maximumWidth: pill.width * 0.55
        }
        Rectangle {
            visible: pill.members.length > 0
            radius: height / 2
            color: root.style.surface
            implicitWidth: badge.implicitWidth + Kirigami.Units.smallSpacing * 3
            implicitHeight: badge.implicitHeight + 4
            Text {
                id: badge
                anchors.centerIn: parent
                text: pill.members.length === 1 ? "+ " + pill.members[0]
                    : i18nc("number of further grouped speakers", "+ %1", pill.members.length)
                color: root.style.textSecondary
                font: Kirigami.Theme.smallFont
            }
        }
        Item { Layout.fillWidth: true }
        Kirigami.Icon {
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
            source: "arrow-down"
            isMask: true
            color: root.style.text
        }
        Item { Layout.preferredWidth: Kirigami.Units.smallSpacing }
    }

    PlasmaComponents3.Menu {
        id: menu
        Instantiator {
            model: pill.ma.playerIds
            delegate: PlasmaComponents3.MenuItem {
                required property string modelData
                readonly property var p: pill.ma.players[modelData]
                text: p ? p.name : modelData
                icon.name: p && p.playback_state === "playing" ? "media-playback-playing" : ""
                checkable: true
                checked: modelData === root.playerId
                onTriggered: root.pick(modelData)
            }
            onObjectAdded: (index, object) => menu.insertItem(index, object)
            onObjectRemoved: (index, object) => menu.removeItem(object)
        }
    }
}
