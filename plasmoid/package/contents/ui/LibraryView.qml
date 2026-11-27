// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: lib

    property bool active: false
    readonly property var ma: root.client
    property var favorites: []
    property var results: []
    property bool loading: false
    readonly property bool searching: search.text.trim().length > 0

    spacing: Kirigami.Units.smallSpacing

    function sectionName(kind) {
        switch (kind) {
        case "radio": return i18n("Radio");
        case "playlist": return i18n("Playlists");
        case "album": return i18n("Albums");
        case "artist": return i18n("Artists");
        case "track": return i18n("Tracks");
        default: return kind;
        }
    }

    function subtitle(item) {
        if (item.artists && item.artists.length) return item.artists.map(a => a.name).join(", ");
        if (item.owner) return item.owner;
        return "";
    }

    function flatten(groups) {
        const out = [];
        for (const g of groups) for (const item of (g.items || [])) {
            out.push({ kind: g.kind, section: sectionName(g.kind), item: item });
        }
        return out;
    }

    function loadFavorites() {
        if (!active || !ma.connected) return;
        loading = true;
        ma.fetchFavorites(function (fav) {
            lib.favorites = lib.flatten([
                { kind: "radio", items: fav.radios },
                { kind: "playlist", items: fav.playlists },
                { kind: "album", items: fav.albums },
            ]);
            lib.loading = false;
        });
    }

    function runSearch() {
        const text = search.text.trim();
        if (!text) { results = []; return; }
        loading = true;
        ma.search(text, function (r) {
            if (text !== search.text.trim()) return;
            r = r || {};
            lib.results = lib.flatten([
                { kind: "artist", items: r.artists },
                { kind: "album", items: r.albums },
                { kind: "track", items: r.tracks },
                { kind: "playlist", items: r.playlists },
                { kind: "radio", items: r.radio },
            ]);
            lib.loading = false;
        });
    }

    onActiveChanged: if (active && favorites.length === 0) loadFavorites()
    Connections {
        target: lib.ma
        function onConnectedChanged() { if (lib.ma.connected) lib.loadFavorites(); }
    }

    PlasmaExtras.SearchField {
        id: search
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        placeholderText: i18n("Search Music Assistant…")
        onTextChanged: searchTimer.restart()
        Timer { id: searchTimer; interval: 400; onTriggered: lib.runSearch() }
    }

    PlasmaComponents3.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        contentWidth: availableWidth

        ListView {
            id: list
            model: lib.searching ? lib.results : lib.favorites
            clip: true
            reuseItems: true
            section.property: "section"
            section.delegate: PlasmaExtras.ListSectionHeader {
                required property string section
                width: ListView.view.width
                text: section
            }

            delegate: PlasmaComponents3.ItemDelegate {
                id: row
                required property var modelData
                readonly property var item: modelData.item
                width: ListView.view.width

                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Item {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                        Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                        Kirigami.Icon {
                            anchors.fill: parent
                            visible: thumb.status !== Image.Ready
                            source: {
                                switch (row.modelData.kind) {
                                case "radio": return "radio";
                                case "playlist": return "view-media-playlist";
                                case "artist": return "view-media-artist";
                                case "track": return "audio-x-generic";
                                default: return "media-album-cover";
                                }
                            }
                        }
                        Image {
                            id: thumb
                            anchors.fill: parent
                            source: lib.ma.imageUrl(row.item, 64)
                            sourceSize.width: 64
                            sourceSize.height: 64
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: row.item.name
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: lib.subtitle(row.item)
                            visible: text.length > 0
                            elide: Text.ElideRight
                            opacity: 0.7
                            font: Kirigami.Theme.smallFont
                            textFormat: Text.PlainText
                        }
                    }
                    PlasmaComponents3.ToolButton {
                        visible: row.hovered && row.modelData.kind !== "radio"
                        icon.name: "media-playlist-append"
                        display: PlasmaComponents3.AbstractButton.IconOnly
                        text: i18n("Add to queue")
                        onClicked: lib.ma.playMedia(root.playerId, row.item.uri, "add")
                        PlasmaComponents3.ToolTip { text: parent.text }
                    }
                    PlasmaComponents3.ToolButton {
                        visible: row.hovered && row.modelData.kind !== "radio"
                        icon.name: "media-playlist-play"
                        display: PlasmaComponents3.AbstractButton.IconOnly
                        text: i18n("Play next")
                        onClicked: lib.ma.playMedia(root.playerId, row.item.uri, "next")
                        PlasmaComponents3.ToolTip { text: parent.text }
                    }
                }
                // click: replace the queue and play
                onClicked: lib.ma.playMedia(root.playerId, row.item.uri, "replace")
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        Layout.alignment: Qt.AlignCenter
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.gridUnit
        visible: list.count === 0 && !lib.loading
        iconName: lib.searching ? "edit-find" : "view-media-favorite"
        text: lib.searching ? i18n("Nothing found") : i18n("No favorites yet")
        explanation: lib.searching ? "" : i18n("Mark radio stations, playlists or albums as favorite in Music Assistant to see them here.")
    }
}
