// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.Representation {
    id: full

    readonly property var ma: root.client

    Layout.minimumWidth: Kirigami.Units.gridUnit * 18
    Layout.minimumHeight: Kirigami.Units.gridUnit * 22
    Layout.preferredWidth: Kirigami.Units.gridUnit * 22
    Layout.preferredHeight: Kirigami.Units.gridUnit * 32

    collapseMarginsHint: true

    header: PlasmaExtras.PlasmoidHeading {
        RowLayout {
            anchors.fill: parent
            spacing: Kirigami.Units.smallSpacing

            PlayerSelector {
                Layout.fillWidth: true
                enabled: full.ma.connected && full.ma.playerIds.length > 0
            }

            PlasmaComponents3.ToolButton {
                icon.name: "internet-web-browser"
                display: PlasmaComponents3.AbstractButton.IconOnly
                text: i18n("Open Music Assistant")
                enabled: full.ma.baseUrl.length > 0
                onClicked: Qt.openUrlExternally(full.ma.baseUrl)
                PlasmaComponents3.ToolTip { text: parent.text }
            }
            PlasmaComponents3.ToolButton {
                visible: !(Plasmoid.containmentDisplayHints & PlasmaCore.Types.ContainmentDrawsPlasmoidHeading)
                icon.name: "configure"
                display: PlasmaComponents3.AbstractButton.IconOnly
                text: Plasmoid.internalAction("configure").text
                onClicked: Plasmoid.internalAction("configure").trigger()
                PlasmaComponents3.ToolTip { text: parent.text }
            }
        }
    }

    // ---------------------------------------------------------------- not connected
    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 4
        visible: !full.ma.connected || full.ma.playerIds.length === 0
        iconName: full.ma.status === "connecting" || full.ma.status === "authenticating"
            ? "network-connect" : (full.ma.status === "connected" ? "audio-speakers" : "network-disconnect")
        text: root.statusText()
        explanation: {
            if (full.ma.status === "notConfigured")
                return i18n("Enter the address of your Music Assistant server and an access token in the settings.");
            if (full.ma.status === "connecting" && full.ma.lastError)
                return full.ma.lastError;
            return "";
        }
        helpfulAction: Kirigami.Action {
            enabled: full.ma.status === "notConfigured" || full.ma.status === "authFailed"
            icon.name: "configure"
            text: i18n("Configure…")
            onTriggered: Plasmoid.internalAction("configure").trigger()
        }
    }

    // ---------------------------------------------------------------- connected
    ColumnLayout {
        anchors.fill: parent
        visible: full.ma.connected && full.ma.playerIds.length > 0
        spacing: Kirigami.Units.smallSpacing

        NowPlaying {
            Layout.fillWidth: true
        }

        PlasmaComponents3.TabBar {
            id: tabs
            Layout.fillWidth: true
            PlasmaComponents3.TabButton {
                text: i18n("Queue")
                icon.name: "view-media-playlist"
            }
            PlasmaComponents3.TabButton {
                text: i18n("Speakers")
                icon.name: "audio-speakers"
            }
            PlasmaComponents3.TabButton {
                text: i18n("Library")
                icon.name: "view-media-favorite"
            }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Kirigami.Units.gridUnit * 6
            currentIndex: tabs.currentIndex

            QueueView { active: tabs.currentIndex === 0 && root.expanded }
            SpeakersView {}
            LibraryView { active: tabs.currentIndex === 2 && root.expanded }
        }
    }
}
