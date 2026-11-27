/*
 * Music Assistant control widget for KDE Plasma 6.
 * SPDX-License-Identifier: MIT
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    MaClient {
        id: ma
        serverUrl: Plasmoid.configuration.serverUrl
        token: Plasmoid.configuration.token
        // poll every second while the popup is open or something plays, else every 5 s
        fastPolling: root.expanded || root.playing
    }
    readonly property alias client: ma

    // colors of the popup, tinted by the current artwork
    Style {
        id: style
        media: root.media
    }
    readonly property alias style: style

    // optional system notification on track changes
    Loader {
        active: Plasmoid.configuration.notifyTrackChange
        source: "TrackNotifier.qml"
        onLoaded: item.allPlayers = Qt.binding(() => Plasmoid.configuration.notifyAllPlayers)
        onStatusChanged: if (status === Loader.Error)
            console.warn("Music Assistant: notifications unavailable (org.kde.notification missing)")
    }

    // ------------------------------------------------------------ selected player
    property string pickedId: Plasmoid.configuration.lastPlayer || Plasmoid.configuration.defaultPlayer

    readonly property string playerId: {
        ma.revision;
        const ids = ma.playerIds;
        if (!ids.length) return "";
        const picked = root.pickedId && ids.indexOf(root.pickedId) >= 0 ? root.pickedId : "";
        const pickedPlayer = picked ? ma.players[picked] : null;
        const pickedBusy = pickedPlayer && pickedPlayer.playback_state !== "idle";
        // a player picked by hand in this session stays selected even while idle
        if (picked && (pickedBusy || root.manualPick || !Plasmoid.configuration.followPlaying)) return picked;
        // follow whatever is playing (prefer group leaders over their members)
        for (const id of ids) {
            const p = ma.players[id];
            if (p.playback_state === "playing" && !p.synced_to) return id;
        }
        if (picked) return picked;
        const def = Plasmoid.configuration.defaultPlayer;
        return def && ids.indexOf(def) >= 0 ? def : ids[0];
    }
    readonly property var player: (ma.revision, ma.player(playerId))
    readonly property var media: player ? player.current_media : null
    readonly property bool playing: !!player && player.playback_state === "playing"
    readonly property bool hasMedia: !!media

    property bool manualPick: false

    function pick(id) {
        root.manualPick = true;
        root.pickedId = id;
        Plasmoid.configuration.lastPlayer = id;
    }

    function mediaTitle() {
        if (!media) return "";
        let t = media.title || "";
        if (!media.artist && t.indexOf(" - ") > 0) t = t.split(" - ").slice(1).join(" - ");
        return t;
    }
    function mediaArtist() {
        if (!media) return "";
        if (media.artist) return media.artist;
        const t = media.title || "";
        return t.indexOf(" - ") > 0 ? t.split(" - ")[0] : "";
    }

    function statusText() {
        switch (ma.status) {
        case "notConfigured": return i18n("Not configured");
        case "connecting": return i18n("Connecting to Music Assistant…");
        case "authenticating": return i18n("Logging in…");
        case "authFailed": return i18n("Login failed – please check the access token");
        case "connected": return ma.playerIds.length ? "" : i18n("No players found");
        default: return i18n("Disconnected");
        }
    }

    // ------------------------------------------------------------ plasmoid integration
    Plasmoid.icon: playing ? "media-playback-playing" : "audio-speakers"
    Plasmoid.status: {
        if (playing) return PlasmaCore.Types.ActiveStatus;
        if (ma.connected && hasMedia) return PlasmaCore.Types.ActiveStatus;
        return PlasmaCore.Types.PassiveStatus;
    }
    toolTipMainText: hasMedia ? mediaTitle() : i18n("Music Assistant")
    toolTipSubText: {
        if (!ma.connected) return statusText();
        if (!player) return statusText();
        const parts = [];
        if (hasMedia && mediaArtist()) parts.push(mediaArtist());
        parts.push(player.name + (playing ? "" : " · " + (player.playback_state === "paused" ? i18n("Paused") : i18n("Idle"))));
        return parts.join("\n");
    }
    toolTipTextFormat: Text.PlainText

    switchWidth: Kirigami.Units.gridUnit * 14
    switchHeight: Kirigami.Units.gridUnit * 16

    compactRepresentation: CompactRepresentation {}
    fullRepresentation: FullRepresentation {}

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Play/Pause")
            icon.name: root.playing ? "media-playback-pause" : "media-playback-start"
            enabled: !!root.player
            onTriggered: ma.playPause(root.playerId)
        },
        PlasmaCore.Action {
            text: i18n("Next Track")
            icon.name: "media-skip-forward"
            enabled: root.hasMedia
            onTriggered: ma.next(root.playerId)
        },
        PlasmaCore.Action {
            text: i18n("Open Music Assistant")
            icon.name: "internet-web-browser"
            enabled: ma.baseUrl.length > 0
            onTriggered: Qt.openUrlExternally(ma.baseUrl)
        },
        PlasmaCore.Action {
            text: i18n("Reconnect")
            icon.name: "view-refresh"
            onTriggered: ma.reconnect()
        }
    ]

    Connections {
        target: ma
        function onCommandFailed(command, message) {
            console.warn("Music Assistant command failed:", command, message);
        }
    }
}
