// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: page

    property string cfg_defaultPlayer
    property alias cfg_followPlaying: followBox.checked
    property alias cfg_showTitleInPanel: titleBox.checked
    property alias cfg_showArtistInPanel: artistBox.checked
    property alias cfg_showControlsInPanel: controlsBox.checked
    property alias cfg_showProgressInPanel: progressBox.checked
    property string cfg_barsAnimation
    property alias cfg_notifyTrackChange: notifyBox.checked
    property alias cfg_notifyAllPlayers: notifyAllBox.checked
    // internal entries, not edited here
    property string cfg_lastPlayer
    // read to list the speakers, edited on the Connection page
    property string cfg_serverUrl
    property string cfg_token

    MaClient {
        id: probe
        serverUrl: page.cfg_serverUrl
        token: page.cfg_token
    }

    Kirigami.FormLayout {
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
        QQC2.ComboBox {
            id: barsBox
            Kirigami.FormData.label: i18n("Playing indicator:")
            textRole: "text"
            valueRole: "value"
            model: [
                { value: "animated", text: i18n("Animated bars") },
                { value: "static", text: i18n("Static bars") },
                { value: "hidden", text: i18n("Hidden") }
            ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(page.cfg_barsAnimation))
            onActivated: page.cfg_barsAnimation = currentValue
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
    }
}
