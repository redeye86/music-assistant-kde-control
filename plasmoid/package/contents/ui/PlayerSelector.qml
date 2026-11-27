// SPDX-License-Identifier: MIT
import QtQuick
import org.kde.plasma.components as PlasmaComponents3

PlasmaComponents3.ComboBox {
    id: selector

    readonly property var ma: root.client

    // rebuilt only when the set of players changes, so the popup is not reset every second
    model: ma.playerIds.map(id => ({ id: id, name: ma.players[id] ? ma.players[id].name : id }))
    textRole: "name"
    valueRole: "id"

    currentIndex: ma.playerIds.indexOf(root.playerId)
    displayText: {
        ma.revision;
        const p = root.player;
        if (!p) return "";
        const members = (p.group_members || []).filter(m => m !== p.player_id);
        if (!members.length) return p.name;
        return i18ncp("player name and number of grouped speakers", "%2 + %1 speaker", "%2 + %1 speakers",
                      members.length, p.name);
    }

    onActivated: function (index) { root.pick(ma.playerIds[index]); }
}
