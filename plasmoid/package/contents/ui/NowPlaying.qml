// SPDX-License-Identifier: MIT
// Cover, titles, progress, transport and volume of the selected speaker.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: np

    readonly property var ma: root.client
    readonly property string pid: root.playerId
    readonly property var player: root.player
    readonly property var media: root.media
    readonly property real duration: media && media.duration ? media.duration : 0
    readonly property var queue: (ma.revision, ma.activeQueue(pid))

    // one line (cover, title, play/pause, next) to give the lists below more room
    property bool collapsed: false
    signal toggleCollapsed()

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

    // library item of the current track (for the favorite star); null if unknown
    readonly property string mediaUri: media && media.uri && media.media_type !== "radio" ? media.uri : ""
    property var mediaItem: null
    property bool favorite: false
    function refreshItem() {
        const uri = mediaUri;
        if (!uri || !ma.connected) { mediaItem = null; return; }
        ma.fetchItem(uri, function (item) {
            if (uri !== np.mediaUri) return;
            np.mediaItem = item && item.uri ? item : null;
            np.favorite = !!item && item.favorite === true;
        });
    }
    function toggleFavorite() {
        if (!mediaItem) return;
        const want = !favorite;
        ma.setFavorite(mediaItem, want, function (ok) { np.refreshItem(); });
        favorite = want;        // immediate feedback; refreshItem corrects it
    }
    onMediaUriChanged: { mediaItem = null; favorite = false; favoriteTimer.restart(); }
    // fetch once the track settled (skipping through tracks sends many changes)
    Timer { id: favoriteTimer; interval: 300; onTriggered: np.refreshItem() }
    Component.onCompleted: refreshItem()

    spacing: Kirigami.Units.smallSpacing

    // ------------------------------------------------------------ collapsed: one line
    ColumnLayout {
        Layout.fillWidth: true
        visible: np.collapsed
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            Kirigami.ShadowedRectangle {
                Layout.preferredWidth: Kirigami.Units.gridUnit * 2.6
                Layout.preferredHeight: Layout.preferredWidth
                radius: Kirigami.Units.cornerRadius * 1.5
                color: Qt.rgba(1, 1, 1, 0.08)
                Kirigami.Icon {
                    anchors.centerIn: parent
                    width: Kirigami.Units.iconSizes.smallMedium
                    height: width
                    source: np.media && np.media.media_type === "radio" ? "radio" : "media-album-cover"
                    visible: miniArt.status !== Image.Ready
                    isMask: true
                    color: root.style.textMuted
                }
                Kirigami.ShadowedImage {
                    id: miniArt
                    anchors.fill: parent
                    radius: parent.radius
                    source: np.collapsed && np.media ? np.ma.absoluteUrl(np.media.image_url) : ""
                    sourceSize.width: 256
                    sourceSize.height: 256
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: status === Image.Ready
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    text: root.hasMedia ? root.mediaTitle() : i18n("Nothing playing")
                    color: root.style.text
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
                Text {
                    Layout.fillWidth: true
                    text: root.mediaArtist()
                    visible: text.length > 0
                    color: root.style.textSecondary
                    font: Kirigami.Theme.smallFont
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }
            CircleButton {
                variant: "primary"
                size: Kirigami.Units.gridUnit * 2.2
                iconSize: Kirigami.Units.iconSizes.small
                enabled: !!np.player
                iconName: root.playing ? "media-playback-pause" : "media-playback-start"
                text: root.playing ? i18n("Pause") : i18n("Play")
                onClicked: np.ma.playPause(np.pid)
            }
            CircleButton {
                size: Kirigami.Units.gridUnit * 1.8
                iconSize: Kirigami.Units.iconSizes.small
                iconName: "media-skip-forward"
                text: i18n("Next Track")
                enabled: root.hasMedia
                onClicked: np.ma.next(np.pid)
            }
            CircleButton {
                objectName: "expandButton"
                size: Kirigami.Units.gridUnit * 1.6
                iconSize: Kirigami.Units.iconSizes.small
                iconColor: root.style.textMuted
                iconName: "arrow-down"
                text: i18n("Show the player")
                onClicked: np.toggleCollapsed()
            }
        }
        // thin progress line
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 3
            visible: np.duration > 0
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.12)
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, np.position / Math.max(1, np.duration)))
                height: parent.height
                radius: parent.radius
                color: root.style.accent
            }
        }
    }

    // ------------------------------------------------------------ artwork + titles
    RowLayout {
        Layout.fillWidth: true
        visible: !np.collapsed
        spacing: Kirigami.Units.largeSpacing * 2

        Kirigami.ShadowedRectangle {
            Layout.preferredWidth: Kirigami.Units.gridUnit * 6.5
            Layout.preferredHeight: Layout.preferredWidth
            radius: Kirigami.Units.cornerRadius * 2
            color: Qt.rgba(1, 1, 1, 0.08)
            shadow.size: Kirigami.Units.gridUnit
            shadow.yOffset: Kirigami.Units.smallSpacing * 2
            shadow.color: Qt.rgba(0, 0, 0, 0.45)

            Kirigami.Icon {
                anchors.centerIn: parent
                width: Kirigami.Units.iconSizes.large
                height: width
                source: np.media && np.media.media_type === "radio" ? "radio" : "media-album-cover"
                visible: art.status !== Image.Ready
                isMask: true
                color: root.style.textMuted
            }
            Kirigami.ShadowedImage {
                id: art
                anchors.fill: parent
                radius: parent.radius
                source: np.media ? np.ma.absoluteUrl(np.media.image_url) : ""
                sourceSize.width: 256
                sourceSize.height: 256
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: status === Image.Ready
                onStatusChanged: if (status === Image.Ready) artColors.update()
                onSourceChanged: if (!source.toString()) { root.style.imageTint = "transparent"; root.style.imageAccent = "transparent"; }
            }
            Kirigami.ImageColors {
                id: artColors
                source: art
                onPaletteChanged: {
                    root.style.imageTint = artColors.dominant;
                    root.style.imageAccent = artColors.highlight;
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing
                Text {
                    Layout.fillWidth: true
                    text: root.playing ? i18n("Now playing") : (root.hasMedia ? i18n("Paused") : "")
                    color: root.style.accent
                    font.pixelSize: Kirigami.Theme.smallFont.pixelSize > 0 ? Kirigami.Theme.smallFont.pixelSize : 11
                    font.pointSize: -1
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.8
                }
                CircleButton {
                    visible: !!np.mediaItem
                    size: Kirigami.Units.gridUnit * 1.6
                    iconSize: Kirigami.Units.iconSizes.small
                    iconName: np.favorite ? "starred-symbolic" : "non-starred-symbolic"
                    iconColor: np.favorite ? root.style.accent : root.style.textMuted
                    text: np.favorite ? i18n("Remove from favorites") : i18n("Add to favorites")
                    onClicked: np.toggleFavorite()
                }
                CircleButton {
                    objectName: "collapseButton"
                    size: Kirigami.Units.gridUnit * 1.6
                    iconSize: Kirigami.Units.iconSizes.small
                    iconColor: root.style.textMuted
                    iconName: "arrow-up"
                    text: i18n("Make the player smaller")
                    onClicked: np.toggleCollapsed()
                }
            }
            Text {
                Layout.fillWidth: true
                Layout.topMargin: 2
                text: root.hasMedia ? root.mediaTitle() : i18n("Nothing playing")
                color: root.style.text
                font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.45
                font.weight: Font.ExtraBold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Text {
                Layout.fillWidth: true
                text: root.mediaArtist()
                visible: text.length > 0
                color: root.style.textSecondary
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Text {
                Layout.fillWidth: true
                text: np.media && np.media.album ? np.media.album : ""
                visible: text.length > 0
                color: root.style.textMuted
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            // chip: queue position or source
            Rectangle {
                readonly property string label: {
                    if (!np.player) return "";
                    if (np.player.synced_to && np.ma.players[np.player.synced_to])
                        return i18n("Synced to %1", np.ma.players[np.player.synced_to].name);
                    if (np.queue && np.queue.items > 0 && np.queue.current_index !== null
                        && np.queue.current_index !== undefined)
                        return i18n("Queue · %1 / %2", np.queue.current_index + 1, np.queue.items);
                    const src = np.ma.activeSource(np.player);
                    if (src && src.id !== np.player.player_id) return i18n("Source: %1", src.name);
                    return "";
                }
                visible: label.length > 0
                Layout.topMargin: Kirigami.Units.smallSpacing
                implicitWidth: chip.implicitWidth + Kirigami.Units.largeSpacing * 2
                implicitHeight: chip.implicitHeight + Kirigami.Units.smallSpacing
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.1)
                Text {
                    id: chip
                    anchors.centerIn: parent
                    text: parent.label
                    color: root.style.textSecondary
                    font: Kirigami.Theme.smallFont
                }
            }
        }
    }

    // ------------------------------------------------------------ progress
    ColumnLayout {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
        visible: np.duration > 0 && !np.collapsed
        spacing: 0

        ThinSlider {
            id: seek
            Layout.fillWidth: true
            from: 0
            to: Math.max(1, np.duration)
            Accessible.name: i18n("Position")
            enabled: !!np.player && (np.queue !== null
                     || (np.player.supported_features || []).indexOf("seek") >= 0)
            Binding on value {
                when: !seek.pressed
                value: np.position
                restoreMode: Binding.RestoreNone
            }
            onPressedChanged: if (!pressed) np.ma.seek(np.pid, value)
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: seek.leftPadding
            Layout.rightMargin: seek.rightPadding
            Text {
                text: np.formatTime(seek.pressed ? seek.value : np.position)
                color: root.style.textMuted
                font: Kirigami.Theme.smallFont
            }
            Item { Layout.fillWidth: true }
            Text {
                text: np.formatTime(np.duration)
                color: root.style.textMuted
                font: Kirigami.Theme.smallFont
            }
        }
    }

    // ------------------------------------------------------------ transport controls
    RowLayout {
        Layout.alignment: Qt.AlignHCenter
        visible: !np.collapsed
        spacing: Kirigami.Units.largeSpacing
        enabled: !!np.player

        readonly property string repeatMode: (np.ma.revision, np.ma.repeatMode(np.pid))
        readonly property bool canShuffleRepeat: (np.ma.revision, np.ma.canShuffleRepeat(np.pid))

        CircleButton {
            id: shuffleButton
            readonly property bool on: (np.ma.revision, np.ma.shuffleEnabled(np.pid))
            iconName: "media-playlist-shuffle"
            iconSize: Kirigami.Units.iconSizes.small
            variant: on ? "accent" : "plain"
            iconColor: root.style.textMuted
            text: on ? i18n("Shuffle: on") : i18n("Shuffle: off")
            opacity: parent.canShuffleRepeat ? 1 : 0.3
            enabled: parent.canShuffleRepeat
            onClicked: np.ma.setShuffle(np.pid, !on)
        }
        CircleButton {
            iconName: "media-skip-backward"
            text: i18n("Previous Track")
            enabled: root.hasMedia
            onClicked: np.ma.previous(np.pid)
        }
        CircleButton {
            variant: "primary"
            size: Kirigami.Units.gridUnit * 3.4
            iconSize: Kirigami.Units.iconSizes.medium
            iconName: root.playing ? "media-playback-pause" : "media-playback-start"
            text: root.playing ? i18n("Pause") : i18n("Play")
            onClicked: np.ma.playPause(np.pid)
        }
        CircleButton {
            iconName: "media-skip-forward"
            text: i18n("Next Track")
            enabled: root.hasMedia
            onClicked: np.ma.next(np.pid)
        }
        CircleButton {
            readonly property string mode: parent.repeatMode
            iconName: mode === "one" ? "media-repeat-single" : "media-repeat-all"
            iconSize: Kirigami.Units.iconSizes.small
            variant: mode !== "off" ? "accent" : "plain"
            iconColor: root.style.textMuted
            text: mode === "one" ? i18n("Repeat: track") : (mode === "all" ? i18n("Repeat: all") : i18n("Repeat: off"))
            opacity: parent.canShuffleRepeat ? 1 : 0.3
            enabled: parent.canShuffleRepeat
            // off -> all -> one -> off
            onClicked: np.ma.setRepeat(np.pid, mode === "off" ? "all" : (mode === "all" ? "one" : "off"))
        }
    }

    // ------------------------------------------------------------ volume
    VolumeRow {
        Layout.fillWidth: true
        visible: !np.collapsed
        playerId: np.pid
        group: true
    }
}
