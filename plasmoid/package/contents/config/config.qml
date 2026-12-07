import QtQuick
import org.kde.plasma.configuration

ConfigModel {
    ConfigCategory {
        name: i18n("Connection")
        icon: "network-connect"
        source: "configConnection.qml"
    }
    ConfigCategory {
        name: i18n("General")
        icon: "audio-speakers"
        source: "configGeneral.qml"
    }
    ConfigCategory {
        name: i18n("Integration")
        icon: "preferences-desktop-multimedia"
        source: "configIntegration.qml"
    }
}
