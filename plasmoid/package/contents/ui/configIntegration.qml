// SPDX-License-Identifier: MIT
//
// Integration page: status of the MPRIS bridge and of "this PC as a speaker" (Sendspin),
// with buttons that open a terminal running the installer, so every step stays visible.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as P5Support

KCM.SimpleKCM {
    id: page

    property alias cfg_localSpeaker: speakerBox.checked
    property alias cfg_localSpeakerName: nameField.text
    property string cfg_localSpeakerDevice
    property alias cfg_localSpeakerDelay: delayBox.value
    // outputs reported by `ma-mpris-bridge audio-devices --json`
    property var audioDevices: []
    // read for the "listed in Music Assistant" check, edited on the Connection page
    property string cfg_serverUrl
    property string cfg_token

    // output of `ma-mpris-bridge status --json`; null = not checked yet
    property var status: null
    // "unknown" | "checking" | "missing" | "ok"
    property string bridgeState: "unknown"
    property bool installing: false
    property string installError: ""

    readonly property bool bridgeInstalled: bridgeState === "ok"
    readonly property bool bridgeRunning: bridgeInstalled && !!status && status.bridge.running
    readonly property bool sendspinInstalled: bridgeInstalled && !!status && status.sendspin.installed
    readonly property bool portaudio: bridgeInstalled && !!status && status.sendspin.portaudio
    readonly property var speaker: status ? status.speaker : null
    readonly property string speakerName: nameField.text.trim()
        || (status && status.hostname ? status.hostname : "")
    readonly property string listedAs: {
        if (!probe.connected || !speakerName) return "";
        const players = (probe.revision, probe.players);
        for (const id in players) {
            if (String(players[id].name).toLowerCase() === speakerName.toLowerCase()) return players[id].name;
        }
        return "";
    }

    readonly property string scriptPath: decodeURIComponent(
        Qt.resolvedUrl("../code/install-bridge.sh").toString().replace(/^file:\/\//, ""))
    readonly property string bridgeCommand:
        'b="$HOME/.local/bin/ma-mpris-bridge"; [ -x "$b" ] || b="$(command -v ma-mpris-bridge)" || exit 127; '
    readonly property string statusCommand: bridgeCommand + 'exec "$b" status --json'
    readonly property string devicesCommand: bridgeCommand + 'exec "$b" audio-devices --json'

    function quote(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'"; }

    function installCommand(withSendspin) {
        return "bash " + quote(scriptPath) + (withSendspin ? " --sendspin" : "");
    }

    // a terminal window with the installer; returns when the window is closed
    function terminalCommand(withSendspin) {
        const cmd = installCommand(withSendspin);
        return "if command -v konsole >/dev/null; then exec konsole --separate -e " + cmd + "; "
             + "elif command -v x-terminal-emulator >/dev/null; then exec x-terminal-emulator -e " + cmd + "; "
             + "else exit 127; fi";
    }

    function refresh() {
        if (bridgeState === "unknown") bridgeState = "checking";
        exec.run(statusCommand);
    }

    function install(withSendspin) {
        installing = true;
        installError = "";
        exec.run(terminalCommand(withSendspin));
    }

    function copyToClipboard(text) {
        clipboardHelper.text = text;
        clipboardHelper.selectAll();
        clipboardHelper.copy();
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"

        function run(cmd) {
            disconnectSource(cmd);
            connectSource(cmd);
        }

        onNewData: function (sourceName, data) {
            disconnectSource(sourceName);
            const code = data["exit code"];
            if (sourceName === page.devicesCommand) {
                let list = [];
                if (code === 0) {
                    try { list = JSON.parse(data.stdout) || []; } catch (e) { list = []; }
                }
                page.audioDevices = list;
            } else if (sourceName === page.statusCommand) {
                let parsed = null;
                if (code === 0) {
                    try { parsed = JSON.parse(data.stdout); } catch (e) { parsed = null; }
                }
                const hadPortaudio = page.portaudio;
                page.status = parsed;
                page.bridgeState = parsed ? "ok" : "missing";
                // list the outputs once Sendspin can use them
                if (page.sendspinInstalled && page.portaudio && (!hadPortaudio || !page.audioDevices.length))
                    exec.run(page.devicesCommand);
            } else {
                page.installing = false;
                if (code === 127)
                    page.installError = i18n("No terminal program found. Run the installation yourself:");
                page.refresh();
            }
        }
    }

    TextEdit { id: clipboardHelper; visible: false }

    MaClient {
        id: probe
        serverUrl: page.cfg_serverUrl
        token: page.cfg_token
    }

    Timer {
        interval: 5000
        repeat: true
        running: page.visible && !page.installing
        onTriggered: page.refresh()
    }
    Component.onCompleted: refresh()

    component StatusLine: RowLayout {
        property string level: "ok"   // ok | warning | error | busy
        property alias text: label.text
        spacing: Kirigami.Units.smallSpacing
        Kirigami.Icon {
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Layout.preferredWidth
            source: parent.level === "ok" ? "emblem-ok-symbolic"
                  : parent.level === "warning" ? "emblem-warning"
                  : parent.level === "busy" ? "view-refresh" : "emblem-error"
        }
        QQC2.Label {
            id: label
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
        }
    }

    Kirigami.FormLayout {
        // ------------------------------------------------------------ bridge
        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Media keys and lock screen")
        }
        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            text: i18n("The MPRIS bridge shows Music Assistant in the media controls of Plasma: media keys, lock screen and KDE Connect. It runs in the background and uses the server and token from these settings.")
        }
        StatusLine {
            Kirigami.FormData.label: i18n("MPRIS bridge:")
            level: page.bridgeState === "checking" ? "busy"
                 : !page.bridgeInstalled ? "warning"
                 : page.bridgeRunning ? "ok" : "error"
            text: {
                if (page.bridgeState === "checking" || page.bridgeState === "unknown") return i18n("Checking…");
                if (!page.bridgeInstalled) return i18n("Not installed");
                const v = page.status.bridge.version;
                if (page.bridgeRunning) return i18n("Version %1, running", v);
                return i18n("Version %1, installed but not running (service: %2)", v, page.status.bridge.service);
            }
        }
        RowLayout {
            spacing: Kirigami.Units.smallSpacing
            QQC2.Button {
                text: page.bridgeInstalled ? i18n("Update…") : i18n("Install…")
                icon.name: "run-install"
                enabled: !page.installing
                onClicked: page.install(page.sendspinInstalled)
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: i18n("Opens a terminal window with the installer. Everything is installed into your home directory.")
            }
            QQC2.Button {
                text: i18n("Copy command")
                icon.name: "edit-copy"
                onClicked: page.copyToClipboard(page.installCommand(page.sendspinInstalled))
            }
        }

        // ------------------------------------------------------------ local speaker
        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("This PC as a speaker")
        }
        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            text: i18n("With the Sendspin player, the bridge adds this PC to Music Assistant as a speaker that can be grouped with the others. The volume set in Music Assistant only changes this stream, not the main volume of the PC.")
        }
        QQC2.CheckBox {
            id: speakerBox
            Kirigami.FormData.label: i18n("Speaker:")
            text: i18n("Play Music Assistant on this PC")
        }
        QQC2.TextField {
            id: nameField
            Kirigami.FormData.label: i18n("Name:")
            enabled: speakerBox.checked
            placeholderText: page.status && page.status.hostname ? page.status.hostname : i18n("Host name")
        }

        QQC2.ComboBox {
            id: deviceBox
            readonly property string automatic: i18nc("audio output", "Automatic")
            Kirigami.FormData.label: i18n("Output:")
            enabled: speakerBox.checked
            visible: page.sendspinInstalled
            editable: true
            Layout.preferredWidth: Kirigami.Units.gridUnit * 16
            model: [automatic, "pipewire", "pulse"].concat(
                page.audioDevices.map(d => d.name).filter(n => n !== "pipewire" && n !== "pulse"))
            Component.onCompleted: editText = page.cfg_localSpeakerDevice || automatic
            onEditTextChanged: {
                const value = editText.trim() === automatic ? "" : editText.trim();
                if (value !== page.cfg_localSpeakerDevice) page.cfg_localSpeakerDevice = value;
            }
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18n("Automatic uses the default output of the sound system. You can also type a device name.")
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Delay:")
            visible: page.sendspinInstalled
            spacing: Kirigami.Units.smallSpacing
            QQC2.SpinBox {
                id: delayBox
                enabled: speakerBox.checked
                from: 0
                to: 5000
                stepSize: 10
                editable: true
                textFromValue: function (value) { return i18nc("milliseconds", "%1 ms", value); }
                valueFromText: function (text) { return parseInt(text.replace(/[^0-9-]/g, "")) || 0; }
            }
            QQC2.Button {
                visible: delayBox.value !== 0
                enabled: speakerBox.checked
                icon.name: "edit-undo"
                text: i18n("Reset")
                display: QQC2.AbstractButton.IconOnly
                onClicked: delayBox.value = 0
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: text
            }
        }
        QQC2.Label {
            visible: page.sendspinInstalled
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            text: i18n("Music Assistant keeps grouped speakers in sync, but cannot know the delay of the sound output itself. If this PC plays later than the other speakers (for example over Bluetooth headphones), raise the value until they match. Typical: 0 ms for built-in speakers, 150–300 ms for Bluetooth. The player restarts briefly when you apply a change.")
        }

        StatusLine {
            Kirigami.FormData.label: i18n("Sendspin:")
            visible: page.bridgeInstalled
            level: !page.sendspinInstalled ? "warning" : (page.portaudio ? "ok" : "error")
            text: {
                if (!page.sendspinInstalled) return i18n("Not installed");
                if (!page.portaudio) return i18n("Version %1 installed, but the PortAudio library is missing", page.status.sendspin.version);
                return i18n("Version %1 installed", page.status.sendspin.version);
            }
        }
        StatusLine {
            Kirigami.FormData.label: i18n("Player:")
            visible: page.bridgeInstalled && speakerBox.checked
            level: page.speaker && page.speaker.running ? "ok"
                 : (page.speaker && page.speaker.error ? "error" : "warning")
            text: {
                if (!page.bridgeRunning) return i18n("Starts when the bridge is running");
                if (!page.speaker || !page.speaker.wanted) return i18n("Starts a few seconds after you apply the settings");
                if (page.speaker.running) return i18n("Running as \"%1\"", page.speaker.name);
                return page.speaker.error || i18n("Starting…");
            }
        }
        StatusLine {
            Kirigami.FormData.label: i18n("Music Assistant:")
            visible: page.bridgeInstalled && speakerBox.checked && probe.connected
            level: page.listedAs ? "ok" : "warning"
            text: page.listedAs ? i18n("Listed as speaker \"%1\"", page.listedAs)
                                : i18n("\"%1\" is not listed yet", page.speakerName)
        }

        RowLayout {
            spacing: Kirigami.Units.smallSpacing
            QQC2.Button {
                visible: !page.sendspinInstalled || !page.portaudio
                text: page.bridgeInstalled ? i18n("Install Sendspin…") : i18n("Install bridge with Sendspin…")
                icon.name: "run-install"
                enabled: !page.installing
                onClicked: page.install(true)
            }
            QQC2.Button {
                text: i18n("Sendspin guide")
                icon.name: "help-contents"
                onClicked: Qt.openUrlExternally("https://music-assistant.io/player-support/sendspin/")
            }
        }
        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            text: i18n("Without installing anything: open the Music Assistant web interface in a browser and play there.")
        }

        // ------------------------------------------------------------ install feedback
        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: page.installing || page.installError.length > 0
            type: page.installError ? Kirigami.MessageType.Warning : Kirigami.MessageType.Information
            text: page.installError
                ? page.installError + "\n" + page.installCommand(page.sendspinInstalled)
                : i18n("The installer runs in a terminal window. The status here updates when it is closed.")
        }
    }
}
