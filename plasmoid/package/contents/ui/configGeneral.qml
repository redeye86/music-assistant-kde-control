// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: page

    property alias cfg_serverUrl: serverField.text
    property alias cfg_token: tokenField.text
    property string cfg_defaultPlayer
    property alias cfg_followPlaying: followBox.checked
    property alias cfg_showTitleInPanel: titleBox.checked
    property alias cfg_showArtistInPanel: artistBox.checked
    property alias cfg_showControlsInPanel: controlsBox.checked
    property alias cfg_showProgressInPanel: progressBox.checked
    property alias cfg_notifyTrackChange: notifyBox.checked
    property alias cfg_notifyAllPlayers: notifyAllBox.checked
    // internal entries, not edited here
    property string cfg_lastPlayer

    // live connection test with the values currently in the form
    MaClient {
        id: probe
        serverUrl: serverField.text
        token: tokenField.text
    }

    Kirigami.FormLayout {
        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Server")
        }

        QQC2.TextField {
            id: serverField
            Kirigami.FormData.label: i18n("Server address:")
            Layout.fillWidth: true
            placeholderText: "http://192.168.1.10:8095"
            inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase
        }

        Kirigami.PasswordField {
            id: tokenField
            Kirigami.FormData.label: i18n("Access token:")
            Layout.fillWidth: true
            placeholderText: i18n("Long-lived token")
        }

        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            text: i18n("Create a long-lived token in the Music Assistant web interface (profile picture at the bottom left → Profile → long-lived tokens), or log in below to create one automatically.")
        }

        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            text: i18n("The MPRIS bridge (media keys, system tray media controls) uses these settings automatically.")
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Status:")
            spacing: Kirigami.Units.smallSpacing
            Kirigami.Icon {
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                source: probe.connected ? "data-success" : (probe.status === "authFailed" || probe.status === "connecting" && probe.lastError ? "data-error" : "data-information")
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: {
                    switch (probe.status) {
                    case "connected":
                        return i18n("Connected to Music Assistant %1 – %2 players",
                                    probe.serverInfo ? probe.serverInfo.server_version : "?", probe.playerIds.length);
                    case "authFailed": return i18n("The server rejected the token: %1", probe.lastError);
                    case "notConfigured": return i18n("Enter server address and token");
                    case "connecting":
                        return probe.lastError ? i18n("Cannot connect: %1", probe.lastError) : i18n("Connecting…");
                    default: return i18n("Disconnected");
                    }
                }
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Create a token by logging in")
        }

        QQC2.TextField {
            id: userField
            Kirigami.FormData.label: i18n("Username:")
            Layout.fillWidth: true
        }
        Kirigami.PasswordField {
            id: passwordField
            Kirigami.FormData.label: i18n("Password:")
            Layout.fillWidth: true
            onAccepted: loginButton.clicked()
        }
        RowLayout {
            QQC2.Button {
                id: loginButton
                text: i18n("Log in and create token")
                icon.name: "dialog-password"
                enabled: serverField.text.length > 0 && userField.text.length > 0 && passwordField.text.length > 0 && !busy
                property bool busy: false
                onClicked: {
                    busy = true;
                    loginMessage.text = "";
                    probe.loginAndCreateToken(serverField.text, userField.text, passwordField.text,
                        i18n("KDE Plasma widget"),
                        function (token) {
                            loginButton.busy = false;
                            tokenField.text = token;
                            passwordField.text = "";
                            loginMessage.type = Kirigami.MessageType.Positive;
                            loginMessage.text = i18n("Token created. Click Apply to save it.");
                        },
                        function (err) {
                            loginButton.busy = false;
                            loginMessage.type = Kirigami.MessageType.Error;
                            loginMessage.text = err;
                        });
                }
            }
            QQC2.BusyIndicator {
                visible: loginButton.busy
                running: visible
                Layout.preferredHeight: loginButton.height
            }
        }
        Kirigami.InlineMessage {
            id: loginMessage
            Layout.fillWidth: true
            visible: text.length > 0
            showCloseButton: true
        }
        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            text: i18n("Username and password are only used once to create the token and are not stored. When Music Assistant runs as a Home Assistant add-on, create the token in the Music Assistant web interface instead.")
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Behavior")
        }

        QQC2.ComboBox {
            id: defaultBox
            Kirigami.FormData.label: i18n("Default speaker:")
            Layout.fillWidth: true
            textRole: "name"
            valueRole: "id"
            model: [{ id: "", name: i18n("Whichever is playing") }].concat(
                probe.playerIds.map(id => ({ id: id, name: probe.players[id] ? probe.players[id].name : id })))
            Component.onCompleted: syncIndex()
            onModelChanged: syncIndex()
            function syncIndex() {
                const idx = indexOfValue(page.cfg_defaultPlayer);
                currentIndex = idx >= 0 ? idx : 0;
            }
            onActivated: page.cfg_defaultPlayer = currentValue
        }
        QQC2.CheckBox {
            id: followBox
            text: i18n("Switch to a speaker automatically when it starts playing")
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Panel")
        }
        QQC2.CheckBox {
            id: titleBox
            Kirigami.FormData.label: i18n("Horizontal panels:")
            text: i18n("Show the current title")
        }
        QQC2.CheckBox {
            id: artistBox
            enabled: titleBox.checked
            text: i18n("Show the artist after the title")
        }
        QQC2.CheckBox {
            id: controlsBox
            text: i18n("Show play/pause and next buttons")
        }
        QQC2.CheckBox {
            id: progressBox
            text: i18n("Show the track progress")
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Notifications")
        }
        QQC2.CheckBox {
            id: notifyBox
            Kirigami.FormData.label: i18n("Track change:")
            text: i18n("Show a system notification")
        }
        QQC2.RadioButton {
            enabled: notifyBox.checked
            text: i18n("Only for the selected speaker")
            checked: !notifyAllBox.checked
            onToggled: notifyAllBox.checked = !checked
        }
        QQC2.RadioButton {
            id: notifyAllBox
            enabled: notifyBox.checked
            text: i18n("For all speakers")
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("This PC as a speaker")
        }

        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            text: i18n("Music Assistant can also play on this PC. The quickest way is to open the Music Assistant web interface in a browser and play there. For a speaker that runs in the background, install the Sendspin player (for example with \"uv tool install sendspin\" or \"pipx install sendspin\") and start it with \"sendspin daemon\".")
        }
        RowLayout {
            spacing: Kirigami.Units.smallSpacing
            QQC2.Button {
                text: i18n("Open web interface")
                icon.name: "internet-web-browser"
                enabled: probe.baseUrl.length > 0
                onClicked: Qt.openUrlExternally(probe.baseUrl)
            }
            QQC2.Button {
                text: i18n("Sendspin guide")
                icon.name: "help-contents"
                onClicked: Qt.openUrlExternally("https://music-assistant.io/player-support/sendspin/")
            }
        }
    }
}
