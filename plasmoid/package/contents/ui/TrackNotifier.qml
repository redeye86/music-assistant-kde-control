// SPDX-License-Identifier: MIT
//
// Optional system notification when the track changes. Loaded through a Loader so a
// missing org.kde.notification module only disables this feature, not the widget.
import QtQuick
import org.kde.notification

Item {
    id: notifier

    // true: every speaker, false: only the selected one
    property bool allPlayers: false

    readonly property var ma: root.client
    // player id -> last seen track key
    property var _seen: ({})

    function _key(media) {
        if (!media) return "";
        return media.uri || ((media.title || "") + "\u0001" + (media.artist || ""));
    }

    function _check() {
        if (!ma.connected) return;
        const ids = allPlayers ? ma.playerIds : (root.playerId ? [root.playerId] : []);
        const seen = Object.assign({}, notifier._seen);
        const show = [];
        for (const id of ids) {
            const p = ma.players[id];
            if (!p || p.synced_to) continue;              // the group leader reports it
            const media = p.current_media;
            const key = _key(media);
            const before = seen[id];
            seen[id] = key;
            if (before === undefined) continue;            // first sight: no notification
            if (!key || key === before || p.playback_state !== "playing") continue;
            // radio stations change their "now playing" text constantly
            if (media.media_type === "radio") continue;
            show.push([p, media]);
        }
        notifier._seen = seen;
        for (const [p, media] of show) _show(p, media);
    }

    function _show(p, media) {
        currentPlayer = p.player_id;
        const artist = media.artist || "";
        const album = media.album || "";
        note.title = media.title || p.name;
        note.text = [artist, album].filter(s => s.length > 0).join(" · ")
                    + "\n" + i18nc("speaker the track plays on", "on %1", p.name);
        note.close();
        note.sendEvent();
    }

    property string currentPlayer: ""

    Connections {
        target: notifier.ma
        function onRevisionChanged() { notifier._check(); }
        // the first state arrives just before the status flips to "connected"
        function onStatusChanged() { notifier._check(); }
    }
    // switching the selected speaker must not count as a track change
    function _restart() {
        _seen = ({});
        _check();       // remembers the current tracks without announcing them
    }
    onAllPlayersChanged: _restart()
    Component.onCompleted: _check()
    Connections {
        target: root
        function onPlayerIdChanged() { if (!notifier.allPlayers) notifier._restart(); }
    }

    Notification {
        id: note
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: "media-playback-playing"
        urgency: Notification.LowUrgency
        autoDelete: false
        actions: [
            NotificationAction {
                label: i18n("Pause")
                onActivated: notifier.ma.pause(notifier.currentPlayer)
            },
            NotificationAction {
                label: i18n("Next Track")
                onActivated: notifier.ma.next(notifier.currentPlayer)
            }
        ]
    }
}
