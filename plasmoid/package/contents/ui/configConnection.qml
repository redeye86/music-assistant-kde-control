// SPDX-License-Identifier: MIT
//
// Connection page: server address, access token (pasted or created by logging in) and a
// live connection check with the values currently in the form.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: page

    property alias cfg_serverUrl: serverField.text
    property alias cfg_token: tokenField.text

    // live connection test with the values currently in the form
    MaClient {
        id: probe
        serverUrl: serverField.text
        token: tokenField.text
    }

    // creates a long-lived token from username/password; nothing of the login is stored
    Kirigami.Dialog {
        id: loginDialog
        title: i18n("Create a token by logging in")
        padding: Kirigami.Units.largeSpacing
        preferredWidth: Kirigami.Units.gridUnit * 22
        standardButtons: QQC2.Dialog.NoButton

        property bool busy: false
        readonly property bool canSubmit: !busy && serverField.text.length > 0
                                          && userField.text.length > 0 && passwordField.text.length > 0

        function submit() {
            if (!canSubmit) return;
            busy = true;
            loginError.visible = false;
            probe.loginAndCreateToken(serverField.text, userField.text, passwordField.text,
                i18n("KDE Plasma widget"),
                function (token) {
                    loginDialog.busy = false;
                    tokenField.text = token;
                    tokenMessage.visible = true;
                    loginDialog.close();
                },
                function (err) {
                    loginDialog.busy = false;
                    loginError.text = err;
                    loginError.visible = true;
                });
        }

        onOpened: {
            loginError.visible = false;
            userField.forceActiveFocus();
        }
        onClosed: passwordField.text = ""

        customFooterActions: [
            Kirigami.Action {
                text: i18n("Create token")
                icon.name: "dialog-ok"
                enabled: loginDialog.canSubmit
                onTriggered: loginDialog.submit()
            },
            Kirigami.Action {
                text: i18n("Cancel")
                icon.name: "dialog-cancel"
                onTriggered: loginDialog.close()
            }
        ]

        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            Kirigami.FormLayout {
                Layout.fillWidth: true
                QQC2.TextField {
                    id: userField
                    Kirigami.FormData.label: i18n("Username:")
                    Layout.fillWidth: true
                    enabled: !loginDialog.busy
                    onAccepted: passwordField.forceActiveFocus()
                }
                Kirigami.PasswordField {
                    id: passwordField
                    Kirigami.FormData.label: i18n("Password:")
                    Layout.fillWidth: true
                    enabled: !loginDialog.busy
                    onAccepted: loginDialog.submit()
                }
            }
            QQC2.BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                visible: loginDialog.busy
                running: visible
            }
            Kirigami.InlineMessage {
                id: loginError
                Layout.fillWidth: true
                type: Kirigami.MessageType.Error
                visible: false
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                opacity: 0.8
                text: i18n("Username and password are only used once to create the token and are not stored. When Music Assistant runs as a Home Assistant add-on, create the token in the Music Assistant web interface instead.")
            }
        }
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

        // token: paste one from the web interface (left) or create one by logging in (right)
        RowLayout {
            Kirigami.FormData.label: i18n("Access token:")
            Kirigami.FormData.buddyFor: tokenField
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                spacing: Kirigami.Units.smallSpacing
                Kirigami.PasswordField {
                    id: tokenField
                    Layout.fillWidth: true
                    placeholderText: i18n("Long-lived token")
                    onTextEdited: tokenMessage.visible = false
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 16
                    wrapMode: Text.Wrap
                    font: Kirigami.Theme.smallFont
                    opacity: 0.8
                    text: i18n("Create a long-lived token in the Music Assistant web interface (profile picture at the bottom left → Profile → long-lived tokens) and paste it here.")
                }
            }

            Kirigami.Separator {
                Layout.fillHeight: true
                Layout.preferredWidth: 1
            }

            QQC2.Button {
                id: loginButton
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: Kirigami.Units.gridUnit * 10
                padding: Kirigami.Units.largeSpacing
                enabled: serverField.text.length > 0
                onClicked: loginDialog.open()
                QQC2.ToolTip.visible: hovered && !enabled
                QQC2.ToolTip.text: i18n("Enter the server address first")
                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Kirigami.Icon {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                        Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                        Layout.alignment: Qt.AlignVCenter
                        source: "dialog-password"
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: i18n("Create access token automatically by logging in…")
                        enabled: loginButton.enabled
                    }
                }
            }
        }

        Kirigami.InlineMessage {
            id: tokenMessage
            Layout.fillWidth: true
            type: Kirigami.MessageType.Positive
            text: i18n("Token created. Click Apply to save it.")
            visible: false
            showCloseButton: true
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

        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            text: i18n("The MPRIS bridge (media keys, system tray media controls) uses these settings automatically.")
        }
    }
}
