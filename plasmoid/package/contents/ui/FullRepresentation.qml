// SPDX-License-Identifier: MIT
// The popup: dark ground tinted with the artwork colors ("A dark" design).
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.Representation {
    id: full

    readonly property var ma: root.client
    readonly property bool ready: ma.connected && ma.playerIds.length > 0

    Layout.minimumWidth: Kirigami.Units.gridUnit * 18
    Layout.minimumHeight: Kirigami.Units.gridUnit * 24
    Layout.preferredWidth: Kirigami.Units.gridUnit * 22
    Layout.preferredHeight: Kirigami.Units.gridUnit * 36

    // the design draws its own full-bleed background and padding
    collapseMarginsHint: true

    // light-on-dark colors for the Plasma controls used inside
    Kirigami.Theme.colorSet: Kirigami.Theme.Complementary
    Kirigami.Theme.inherit: false

    background: Rectangle {
        color: root.style.background
        // match the rounded corners of the popup frame
        radius: Kirigami.Units.cornerRadius * 2

        // artwork tint, fading into the ground
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.min(parent.height * 0.5, Kirigami.Units.gridUnit * 18)
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(root.style.tint.r, root.style.tint.g, root.style.tint.b, 0.6) }
                GradientStop { position: 0.55; color: Qt.rgba(root.style.tint.r, root.style.tint.g, root.style.tint.b, 0.35) }
                GradientStop { position: 1.0; color: Qt.rgba(root.style.tint.r, root.style.tint.g, root.style.tint.b, 0) }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: Kirigami.Units.gridUnit
        anchors.rightMargin: Kirigami.Units.gridUnit
        anchors.topMargin: Kirigami.Units.largeSpacing * 1.5
        anchors.bottomMargin: Kirigami.Units.largeSpacing * 1.5
        spacing: Kirigami.Units.largeSpacing * 1.5

        // ---------------------------------------------------------------- header
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            PlayerPill {
                Layout.fillWidth: true
                visible: full.ready
            }
            Item { Layout.fillWidth: true; visible: !full.ready }

            CircleButton {
                variant: "soft"
                size: Kirigami.Units.gridUnit * 2.2
                iconSize: Kirigami.Units.iconSizes.small
                iconName: "internet-web-browser-symbolic"
                text: i18n("Open Music Assistant")
                enabled: full.ma.baseUrl.length > 0
                onClicked: Qt.openUrlExternally(full.ma.baseUrl)
            }
            CircleButton {
                visible: !(Plasmoid.containmentDisplayHints & PlasmaCore.Types.ContainmentDrawsPlasmoidHeading)
                variant: "soft"
                size: Kirigami.Units.gridUnit * 2.2
                iconSize: Kirigami.Units.iconSizes.small
                iconName: "configure"
                text: Plasmoid.internalAction("configure").text
                onClicked: Plasmoid.internalAction("configure").trigger()
            }
        }

        // ---------------------------------------------------------------- not connected
        PlasmaExtras.PlaceholderMessage {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: !full.ready
            iconName: full.ma.status === "connecting" ? "network-connect"
                : (full.ma.status === "connected" ? "audio-speakers" : "network-disconnect")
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
        // collapsed or not is remembered separately for the library and the other tabs
        NowPlaying {
            readonly property bool inLibrary: tabs.currentIndex === 2
            Layout.fillWidth: true
            visible: full.ready
            collapsed: inLibrary ? Plasmoid.configuration.nowPlayingCollapsedLibrary
                                 : Plasmoid.configuration.nowPlayingCollapsed
            onToggleCollapsed: {
                if (inLibrary)
                    Plasmoid.configuration.nowPlayingCollapsedLibrary = !collapsed;
                else
                    Plasmoid.configuration.nowPlayingCollapsed = !collapsed;
            }
        }

        SegmentedTabs {
            id: tabs
            Layout.fillWidth: true
            visible: full.ready
            model: [i18n("Queue"), i18n("Speakers"), i18n("Library")]
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Kirigami.Units.gridUnit * 6
            visible: full.ready
            currentIndex: tabs.currentIndex

            QueueView { active: tabs.currentIndex === 0 && root.expanded }
            SpeakersView {}
            LibraryView { active: tabs.currentIndex === 2 && root.expanded }
        }
    }
}
