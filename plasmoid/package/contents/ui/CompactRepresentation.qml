// SPDX-License-Identifier: MIT
// Panel item: equalizer icon, title (and artist), play/pause and next buttons.
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

MouseArea {
    id: compact

    readonly property bool horizontal: Plasmoid.formFactor === PlasmaCore.Types.Horizontal
    // title and buttons stay while a track is loaded, also when paused or stopped
    readonly property bool active: root.playing || root.hasMedia
    readonly property bool showTitle: horizontal && Plasmoid.configuration.showTitleInPanel && active
                                      && root.mediaTitle().length > 0
    readonly property bool showArtist: showTitle && Plasmoid.configuration.showArtistInPanel
                                       && root.mediaArtist().length > 0
    readonly property bool showControls: horizontal && Plasmoid.configuration.showControlsInPanel && active

    readonly property bool expandedLayout: showTitle || showControls

    // track progress (0..1); -1 when there is nothing to show
    readonly property real duration: root.media && root.media.duration ? root.media.duration : 0
    readonly property bool showProgress: Plasmoid.configuration.showProgressInPanel && active && duration > 0
    property real now: Date.now() / 1000
    readonly property real progress: showProgress
        ? Math.max(0, Math.min(1, (root.client.revision, root.client.elapsed(root.playerId, now)) / duration)) : -1
    Timer {
        interval: 1000
        repeat: true
        running: compact.showProgress && root.playing
        triggeredOnStart: true
        onTriggered: compact.now = Date.now() / 1000
    }

    // inner padding on both sides of the expanded panel item
    readonly property int sidePadding: Kirigami.Units.smallSpacing * 2

    Layout.minimumWidth: expandedLayout ? row.implicitWidth + sidePadding * 2
                                        : (horizontal ? height : Kirigami.Units.iconSizes.small)
    Layout.preferredWidth: Layout.minimumWidth

    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.BackButton | Qt.ForwardButton

    property bool wasExpanded: false
    onPressed: function (mouse) { wasExpanded = root.expanded; }
    onClicked: function (mouse) {
        switch (mouse.button) {
        case Qt.MiddleButton:
            if (root.player) root.client.playPause(root.playerId);
            break;
        case Qt.BackButton:
            if (root.hasMedia) root.client.previous(root.playerId);
            break;
        case Qt.ForwardButton:
            if (root.hasMedia) root.client.next(root.playerId);
            break;
        default:
            root.expanded = !wasExpanded;
        }
    }

    // scroll: volume of the selected player
    property int wheelDelta: 0
    onWheel: function (wheel) {
        if (!root.player) return;
        wheelDelta += (wheel.inverted ? -1 : 1) * (wheel.angleDelta.y || wheel.angleDelta.x);
        const steps = Math.trunc(wheelDelta / 120);
        if (steps === 0) return;
        wheelDelta -= steps * 120;
        const current = root.client.volumeOf(root.player);
        root.client.setVolume(root.playerId, current + steps * 5);
    }

    // subtle pill behind the item while playing / hovered
    Rectangle {
        id: pill
        anchors.fill: parent
        anchors.topMargin: Math.max(0, (parent.height - Kirigami.Units.gridUnit * 1.9) / 2)
        anchors.bottomMargin: anchors.topMargin
        visible: compact.expandedLayout
        radius: Kirigami.Units.cornerRadius * 1.5
        color: Kirigami.Theme.textColor
        opacity: compact.containsMouse ? 0.14 : (root.playing ? 0.08 : 0)
        Behavior on opacity { NumberAnimation { duration: Kirigami.Units.shortDuration } }
    }

    // thin progress line along the bottom of the pill
    Item {
        id: progressBar
        visible: compact.progress >= 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: compact.expandedLayout ? pill.radius : Kirigami.Units.smallSpacing
        anchors.rightMargin: anchors.leftMargin
        anchors.bottom: parent.bottom
        anchors.bottomMargin: pill.anchors.bottomMargin + 1
        height: 2
        Rectangle {
            anchors.fill: parent
            radius: 1
            color: Kirigami.Theme.textColor
            opacity: 0.15
        }
        Rectangle {
            width: parent.width * Math.max(0, compact.progress)
            height: parent.height
            radius: 1
            color: root.playing ? Kirigami.Theme.highlightColor : Kirigami.Theme.disabledTextColor
        }
    }

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: compact.expandedLayout ? compact.sidePadding : 0
        anchors.rightMargin: compact.expandedLayout ? compact.sidePadding : 0
        spacing: Kirigami.Units.smallSpacing

        // icon: animated bars while something plays, speaker otherwise
        // (or always the speaker when the playing indicator is switched off)
        Item {
            id: iconSlot
            readonly property bool showBars: compact.active && Plasmoid.configuration.barsAnimation !== "hidden"
            Layout.fillHeight: true
            Layout.preferredWidth: compact.expandedLayout ? Kirigami.Units.iconSizes.small
                                   : (compact.horizontal ? compact.height : compact.width)
            Layout.fillWidth: !compact.expandedLayout

            EqualizerBars {
                motion: Plasmoid.configuration.barsAnimation
                anchors.centerIn: parent
                width: Math.min(parent.width, parent.height, Kirigami.Units.iconSizes.medium) * 0.8
                height: width
                visible: iconSlot.showBars
                running: root.playing
                color: Kirigami.Theme.highlightColor
            }
            Kirigami.Icon {
                anchors.fill: parent
                visible: !iconSlot.showBars
                source: "audio-speakers-symbolic"
                active: compact.containsMouse
            }
        }

        PlasmaComponents3.Label {
            visible: compact.showTitle
            Layout.fillHeight: true
            Layout.leftMargin: Kirigami.Units.smallSpacing
            Layout.maximumWidth: Kirigami.Units.gridUnit * (compact.showArtist ? 9 : 12)
            text: root.mediaTitle()
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            opacity: root.playing ? 1 : 0.7
        }
        PlasmaComponents3.Label {
            visible: compact.showArtist
            Layout.fillHeight: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 7
            text: "· " + root.mediaArtist()
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            opacity: root.playing ? 0.65 : 0.5
        }

        Rectangle {
            visible: compact.showControls && compact.showTitle
            Layout.preferredWidth: 1
            Layout.preferredHeight: Kirigami.Units.gridUnit
            Layout.leftMargin: Kirigami.Units.smallSpacing
            color: Kirigami.Theme.textColor
            opacity: 0.2
        }
        PlasmaComponents3.ToolButton {
            visible: compact.showControls
            Layout.preferredWidth: Kirigami.Units.gridUnit * 1.6
            Layout.preferredHeight: Kirigami.Units.gridUnit * 1.6
            icon.name: root.playing ? "media-playback-pause" : "media-playback-start"
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: root.playing ? i18n("Pause") : i18n("Play")
            onClicked: root.client.playPause(root.playerId)
            PlasmaComponents3.ToolTip { text: parent.text }
        }
        PlasmaComponents3.ToolButton {
            visible: compact.showControls
            Layout.preferredWidth: Kirigami.Units.gridUnit * 1.6
            Layout.preferredHeight: Kirigami.Units.gridUnit * 1.6
            icon.name: "media-skip-forward"
            display: PlasmaComponents3.AbstractButton.IconOnly
            text: i18n("Next Track")
            onClicked: root.client.next(root.playerId)
            PlasmaComponents3.ToolTip { text: parent.text }
        }
    }
}
