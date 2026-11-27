// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

MouseArea {
    id: compact

    readonly property bool horizontal: Plasmoid.formFactor === PlasmaCore.Types.Horizontal
    readonly property bool showTitle: horizontal && Plasmoid.configuration.showTitleInPanel && root.hasMedia

    Layout.minimumWidth: showTitle ? row.implicitWidth : (horizontal ? height : Kirigami.Units.iconSizes.small)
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

    RowLayout {
        id: row
        anchors.fill: parent
        spacing: Kirigami.Units.smallSpacing

        Kirigami.Icon {
            Layout.fillHeight: true
            Layout.preferredWidth: height
            Layout.fillWidth: !compact.showTitle
            source: Plasmoid.icon
            active: compact.containsMouse
        }

        PlasmaComponents3.Label {
            visible: compact.showTitle
            Layout.fillHeight: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 12
            text: root.mediaTitle()
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
        }
    }
}
