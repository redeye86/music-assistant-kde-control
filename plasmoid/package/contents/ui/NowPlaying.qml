// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: np

    readonly property var ma: root.client
    readonly property string pid: root.playerId
    readonly property var player: root.player
    readonly property var media: root.media
    readonly property real duration: media && media.duration ? media.duration : 0

    // re-evaluated every second while playing
    property real now: Date.now() / 1000
    Timer {
        interval: 1000
        repeat: true
        running: root.playing && root.expanded
        triggeredOnStart: true
        onTriggered: np.now = Date.now() / 1000
    }
    readonly property real position: (ma.revision, np.now, ma.elapsed(pid, np.now))

    function formatTime(seconds) {
        seconds = Math.max(0, Math.floor(seconds));
        const h = Math.floor(seconds / 3600);
        const m = Math.floor((seconds % 3600) / 60);
        const s = seconds % 60;
        const mm = h > 0 ? String(m).padStart(2, "0") : String(m);
        return (h > 0 ? h + ":" : "") + mm + ":" + String(s).padStart(2, "0");
    }

    spacing: Kirigami.Units.smallSpacing

    // ------------------------------------------------------------ artwork + titles
    RowLayout {
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.smallSpacing
        spacing: Kirigami.Units.largeSpacing

        Rectangle {
            Layout.preferredWidth: Kirigami.Units.gridUnit * 6
            Layout.preferredHeight: Layout.preferredWidth
            radius: Kirigami.Units.cornerRadius
            color: Kirigami.Theme.alternateBackgroundColor
            clip: true

            Kirigami.Icon {
                anchors.centerIn: parent
                width: Kirigami.Units.iconSizes.large
                height: width
                source: np.media && np.media.media_type === "radio" ? "radio" : "media-album-cover"
                visible: art.status !== Image.Ready
                opacity: 0.6
            }
            Image {
                id: art
                anchors.fill: parent
                source: np.media ? np.ma.absoluteUrl(np.media.image_url) : ""
                sourceSize.width: 256
                sourceSize.height: 256
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Kirigami.Heading {
                Layout.fillWidth: true
                level: 3
                text: root.hasMedia ? root.mediaTitle() : i18n("Nothing playing")
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                text: root.mediaArtist()
                visible: text.length > 0
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                text: np.media && np.media.album ? np.media.album : ""
                visible: text.length > 0
                elide: Text.ElideRight
                opacity: 0.7
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                font: Kirigami.Theme.smallFont
                opacity: 0.7
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: {
                    if (!np.player) return "";
                    if (np.player.synced_to && np.ma.players[np.player.synced_to])
                        return i18n("Synced to %1", np.ma.players[np.player.synced_to].name);
                    const src = np.ma.activeSource(np.player);
                    if (src && src.id !== np.player.player_id && !np.ma.activeQueue(np.pid))
                        return i18n("Source: %1", src.name);
                    return "";
                }
                visible: text.length > 0
            }
        }
    }

    // ------------------------------------------------------------ progress
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        visible: np.duration > 0
        spacing: Kirigami.Units.smallSpacing

        PlasmaComponents3.Label {
            text: np.formatTime(seek.pressed ? seek.value : np.position)
            font: Kirigami.Theme.smallFont
        }
        PlasmaComponents3.Slider {
            id: seek
            Layout.fillWidth: true
            from: 0
            to: Math.max(1, np.duration)
            enabled: np.player && (np.ma.activeQueue(np.pid) !== null
                     || (np.player.supported_features || []).indexOf("seek") >= 0)
            Binding on value {
                when: !seek.pressed
                value: np.position
                restoreMode: Binding.RestoreNone
            }
            onPressedChanged: if (!pressed) np.ma.seek(np.pid, value)
        }
        PlasmaComponents3.Label {
            text: np.formatTime(np.duration)
            font: Kirigami.Theme.smallFont
        }
    }

    // ------------------------------------------------------------ transport controls
    RowLayout {
        Layout.alignment: Qt.AlignHCenter
        spacing: Kirigami.Units.smallSpacing
        enabled: !!np.player

        PlasmaComponents3.ToolButton {
            icon.name: "media-playlist-shuffle"
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: i18n("Shuffle")
            // not checkable: `checked` stays bound to the server state
            visible: (np.ma.revision, np.ma.canShuffleRepeat(np.pid))
            checked: (np.ma.revision, np.ma.shuffleEnabled(np.pid))
            onClicked: np.ma.setShuffle(np.pid, !checked)
            PlasmaComponents3.ToolTip { text: parent.text }
        }
        PlasmaComponents3.ToolButton {
            icon.name: "media-skip-backward"
            icon.width: Kirigami.Units.iconSizes.medium
            icon.height: Kirigami.Units.iconSizes.medium
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: i18n("Previous Track")
            enabled: root.hasMedia
            onClicked: np.ma.previous(np.pid)
            PlasmaComponents3.ToolTip { text: parent.text }
        }
        PlasmaComponents3.ToolButton {
            icon.name: root.playing ? "media-playback-pause" : "media-playback-start"
            icon.width: Kirigami.Units.iconSizes.large
            icon.height: Kirigami.Units.iconSizes.large
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: root.playing ? i18n("Pause") : i18n("Play")
            onClicked: np.ma.playPause(np.pid)
            PlasmaComponents3.ToolTip { text: parent.text }
        }
        PlasmaComponents3.ToolButton {
            icon.name: "media-skip-forward"
            icon.width: Kirigami.Units.iconSizes.medium
            icon.height: Kirigami.Units.iconSizes.medium
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: i18n("Next Track")
            enabled: root.hasMedia
            onClicked: np.ma.next(np.pid)
            PlasmaComponents3.ToolTip { text: parent.text }
        }
        PlasmaComponents3.ToolButton {
            readonly property string mode: (np.ma.revision, np.ma.repeatMode(np.pid))
            icon.name: mode === "one" ? "media-repeat-single" : "media-repeat-all"
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: mode === "one" ? i18n("Repeat: track") : (mode === "all" ? i18n("Repeat: all") : i18n("Repeat: off"))
            checked: mode !== "off"
            visible: (np.ma.revision, np.ma.canShuffleRepeat(np.pid))
            // off -> all -> one -> off
            onClicked: np.ma.setRepeat(np.pid, mode === "off" ? "all" : (mode === "all" ? "one" : "off"))
            PlasmaComponents3.ToolTip { text: parent.text }
        }
    }

    // ------------------------------------------------------------ volume
    VolumeRow {
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        playerId: np.pid
        group: true
    }
}
