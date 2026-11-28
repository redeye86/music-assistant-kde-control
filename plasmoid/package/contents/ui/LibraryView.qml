// SPDX-License-Identifier: MIT
// Library: favorites, recently played, the full library by category, search, and
// drill-down into artists, albums and playlists.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: lib

    property bool active: false
    readonly property var ma: root.client

    // "favorites" | "recent" | "artists" | "albums" | "tracks" | "playlists" | "radios"
    property string category: "playlists"
    readonly property var categories: [
        { id: "playlists", label: i18n("Playlists") },
        { id: "favorites", label: i18n("Favorites") },
        { id: "recent", label: i18nc("recently played", "Recent") },
        { id: "artists", label: i18n("Artists") },
        { id: "albums", label: i18n("Albums") },
        { id: "tracks", label: i18n("Tracks") },
        { id: "radios", label: i18n("Radio") },
    ]

    // rows of the current category: {kind, section, item}
    property var items: []
    property bool hasMore: false
    property var results: []
    property bool loading: false
    // opened artists / albums / playlists, innermost last: {item, rows}
    property var path: []
    readonly property var detail: path.length ? path[path.length - 1] : null
    // the search field searches Music Assistant, or filters an opened album / playlist / artist
    readonly property bool searching: !detail && search.text.trim().length > 0
    readonly property string filterText: detail ? search.text.trim() : ""
    readonly property int pageSize: 100
    property int _request: 0      // drops answers that arrive after the view changed

    // covers in a grid (remembered) - for plain listings; sections and tracks stay a list
    readonly property bool gridMode: Plasmoid.configuration.libraryGrid
    readonly property bool gridPossible: !searching && !detail
                                         && category !== "favorites" && category !== "tracks"
    readonly property bool useGrid: gridMode && gridPossible
    readonly property var currentRows: detail ? filterRows(detail.rows, filterText)
                                              : (searching ? results : items)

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
        if (item.artists && item.artists.length) {
            const names = item.artists.map(a => a.name).join(", ");
            if (item.media_type === "album" && item.year) return names + " · " + item.year;
            return names;
        }
        if (item.owner) return item.owner;
        return "";
    }

    function kindName(kind) {
        switch (kind) {
        case "artist": return i18n("Artist");
        case "album": return i18n("Album");
        case "playlist": return i18n("Playlist");
        default: return "";
        }
    }

    // case and accent insensitive
    function fold(text) {
        let t = String(text || "");
        try { t = t.normalize("NFD").replace(/[\u0300-\u036f]/g, ""); } catch (e) {}
        return t.toLowerCase();
    }

    function filterRows(list, text) {
        if (!text) return list;
        const words = fold(text).split(/\s+/).filter(w => w.length > 0);
        return list.filter(function (row) {
            const it = row.item || {};
            const hay = fold([it.name, it.version, subtitle(it), it.album ? it.album.name : ""].join(" "));
            return words.every(w => hay.indexOf(w) >= 0);
        });
    }

    function isContainer(item) {
        return item && ["artist", "album", "playlist"].indexOf(item.media_type) >= 0;
    }

    function rows(groups, withSections) {
        const out = [];
        for (const g of groups) {
            if (!g) continue;
            for (const item of (g.items || [])) {
                out.push({ kind: g.kind || item.media_type, item: item,
                           section: withSections ? (g.section || sectionName(g.kind)) : "" });
            }
        }
        return out;
    }

    // ------------------------------------------------------------ loading
    function reload() {
        if (!active || !ma.connected) return;
        const req = ++_request;
        loading = true;
        hasMore = false;
        const finish = function (list, more) {
            if (req !== lib._request) return;
            lib.items = list;
            lib.hasMore = !!more;
            lib.loading = false;
        };
        switch (category) {
        case "favorites":
            ma.fetchFavorites(function (fav) {
                finish(lib.rows([
                    { kind: "radio", items: fav.radios },
                    { kind: "playlist", items: fav.playlists },
                    { kind: "album", items: fav.albums },
                    { kind: "artist", items: fav.artists },
                    { kind: "track", items: fav.tracks },
                ], true));
            });
            break;
        case "recent":
            ma.fetchRecentlyPlayed(function (list) {
                finish(lib.rows([{ kind: "", items: list || [] }], false));
            });
            break;
        default:
            ma.fetchLibrary(category, 0, pageSize, function (list) {
                list = list || [];
                finish(lib.rows([{ kind: "", items: list }], false), list.length >= lib.pageSize);
            });
        }
    }

    function loadMore() {
        if (!hasMore || loading || category === "favorites" || category === "recent") return;
        const req = _request;
        loading = true;
        ma.fetchLibrary(category, items.length, pageSize, function (list) {
            if (req !== lib._request) return;
            list = list || [];
            lib.items = lib.items.concat(lib.rows([{ kind: "", items: list }], false));
            lib.hasMore = list.length >= lib.pageSize;
            lib.loading = false;
        });
    }

    function runSearch() {
        const text = search.text.trim();
        path = [];
        if (!text) { results = []; return; }
        loading = true;
        ma.search(text, function (r) {
            if (text !== search.text.trim()) return;
            r = r || {};
            lib.results = lib.rows([
                { kind: "artist", items: r.artists },
                { kind: "album", items: r.albums },
                { kind: "track", items: r.tracks },
                { kind: "playlist", items: r.playlists },
                { kind: "radio", items: r.radio },
            ], true);
            lib.loading = false;
        });
    }

    function open(item) {
        // the search text comes back when going back
        const entry = { item: item, rows: [], loading: true, query: search.text };
        path = path.concat([entry]);
        search.text = "";
        ma.fetchChildren(item, function (groups) {
            const idx = lib.path.indexOf(entry);
            if (idx < 0) return;
            const copy = lib.path.slice();
            copy[idx] = { item: item, loading: false, query: entry.query,
                          rows: lib.rows(groups, item.media_type === "artist") };
            lib.path = copy;
        });
    }

    function back() {
        const query = detail ? detail.query : "";
        path = path.slice(0, -1);
        search.text = query || "";
    }

    function selectCategory(id) {
        if (category === id && path.length === 0) return;
        path = [];
        category = id;
        items = [];
        reload();
    }

    // ------------------------------------------------------------ playing
    // a track inside an album or playlist plays that album/playlist from this track
    function play(item, option, context) {
        if (!item) return;
        if (context && item.media_type === "track" && option === "replace"
            && (context.media_type === "album" || context.media_type === "playlist")) {
            ma.playMedia(root.playerId, context.uri, "replace", item.uri);
            return;
        }
        ma.playMedia(root.playerId, item.uri, option);
    }

    function activate(row) {
        if (isContainer(row.item)) open(row.item);
        else if (row.kind === "track") play(row.item, detail ? "replace" : "play", detail ? detail.item : null);
        else play(row.item, "replace");
    }

    // favorite changes made here, by uri; the loaded items are not touched
    property var favoriteChanges: ({})
    function isFavorite(item) {
        if (!item) return false;
        const changed = favoriteChanges[item.uri];
        return changed !== undefined ? changed : item.favorite === true;
    }

    function toggleFavorite(item) {
        const want = !isFavorite(item);
        ma.setFavorite(item, want, function (ok) {
            if (!ok) return;
            const changes = Object.assign({}, lib.favoriteChanges);
            changes[item.uri] = want;
            lib.favoriteChanges = changes;
            if (lib.category === "favorites" && !lib.detail && !lib.searching) lib.reload();
        });
    }

    function showMenu(item, context) {
        itemMenu.target = item;
        itemMenu.context = context || null;
        itemMenu.favorite = isFavorite(item);
        itemMenu.popup();
    }

    onActiveChanged: if (active && items.length === 0) reload()
    Connections {
        target: lib.ma
        function onConnectedChanged() { if (lib.ma.connected) lib.reload(); }
    }

    // ------------------------------------------------------------ search
    PlasmaExtras.SearchField {
        id: search
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        placeholderText: lib.detail ? i18n("Search in “%1”…", lib.detail.item.name)
                                    : i18n("Search Music Assistant…")
        onTextChanged: if (!lib.detail) searchTimer.restart()
        Timer { id: searchTimer; interval: 400; onTriggered: lib.runSearch() }
    }

    // ------------------------------------------------------------ categories
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        visible: !lib.searching && !lib.detail
        spacing: Kirigami.Units.smallSpacing

        Flow {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: Kirigami.Units.smallSpacing

            Repeater {
                model: lib.categories
                delegate: QQC2.AbstractButton {
                    id: chip
                    required property var modelData
                    readonly property bool current: lib.category === modelData.id
                    text: modelData.label
                    hoverEnabled: true
                    focusPolicy: Qt.StrongFocus
                    Accessible.role: Accessible.RadioButton
                    Accessible.checked: current
                    leftPadding: Kirigami.Units.largeSpacing
                    rightPadding: Kirigami.Units.largeSpacing
                    topPadding: Kirigami.Units.smallSpacing
                    bottomPadding: Kirigami.Units.smallSpacing
                    background: Rectangle {
                        radius: height / 2
                        color: chip.current ? root.style.accentSoft
                             : (chip.hovered ? root.style.surface : root.style.surfaceSubtle)
                        border.width: chip.visualFocus ? 2 : 0
                        border.color: root.style.accent
                    }
                    contentItem: Text {
                        text: chip.text
                        color: chip.current ? root.style.accent : root.style.textSecondary
                        font: Kirigami.Theme.smallFont
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    onClicked: lib.selectCategory(modelData.id)
                }
            }
        }

        CircleButton {
            Layout.alignment: Qt.AlignTop
            opacity: lib.gridPossible ? 1 : 0.4
            enabled: lib.gridPossible
            size: Kirigami.Units.gridUnit * 1.6
            iconSize: Kirigami.Units.iconSizes.small
            iconName: lib.gridMode ? "view-list-details" : "view-list-icons"
            iconColor: root.style.textSecondary
            text: lib.gridMode ? i18n("Show as list") : i18n("Show as grid")
            onClicked: Plasmoid.configuration.libraryGrid = !lib.gridMode
        }
    }

    // ------------------------------------------------------------ opened item
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        visible: !!lib.detail
        spacing: Kirigami.Units.largeSpacing

        CircleButton {
            size: Kirigami.Units.gridUnit * 1.8
            iconSize: Kirigami.Units.iconSizes.small
            iconName: "go-previous"
            iconColor: root.style.textSecondary
            text: i18n("Back")
            onClicked: lib.back()
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Text {
                Layout.fillWidth: true
                text: lib.detail ? lib.detail.item.name : ""
                color: root.style.text
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Text {
                Layout.fillWidth: true
                text: lib.detail ? (lib.subtitle(lib.detail.item) || lib.kindName(lib.detail.item.media_type)) : ""
                color: root.style.textMuted
                font: Kirigami.Theme.smallFont
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }
        CircleButton {
            size: Kirigami.Units.gridUnit * 1.8
            iconSize: Kirigami.Units.iconSizes.small
            iconName: "overflow-menu"
            iconColor: root.style.textSecondary
            text: i18n("More options")
            onClicked: if (lib.detail) lib.showMenu(lib.detail.item, null)
        }
        CircleButton {
            size: Kirigami.Units.gridUnit * 1.8
            iconSize: Kirigami.Units.iconSizes.small
            iconName: "media-playlist-append"
            iconColor: root.style.textSecondary
            text: i18n("Add to queue")
            onClicked: if (lib.detail) lib.play(lib.detail.item, "add")
        }
        CircleButton {
            variant: "primary"
            size: Kirigami.Units.gridUnit * 1.8
            iconSize: Kirigami.Units.iconSizes.small
            iconName: "media-playback-start"
            text: i18n("Play")
            onClicked: if (lib.detail) lib.play(lib.detail.item, "replace")
        }
    }

    // ------------------------------------------------------------ list
    PlasmaComponents3.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !lib.useGrid
        contentWidth: availableWidth
        // vertical scrolling only; a horizontal bar would be pointless
        QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

        ListView {
            id: list
            flickableDirection: Flickable.VerticalFlick
            model: lib.useGrid ? [] : lib.currentRows
            clip: true
            reuseItems: true
            onAtYEndChanged: if (atYEnd && !lib.detail && !lib.searching) lib.loadMore()
            section.property: "section"
            section.delegate: Text {
                required property string section
                width: ListView.view.width
                height: section.length > 0 ? implicitHeight : 0
                visible: section.length > 0
                leftPadding: Kirigami.Units.smallSpacing * 2
                topPadding: Kirigami.Units.largeSpacing
                bottomPadding: Kirigami.Units.smallSpacing
                text: section
                color: root.style.textMuted
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize > 0 ? Kirigami.Theme.smallFont.pixelSize : 11
                font.pointSize: -1
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.8
            }

            delegate: QQC2.ItemDelegate {
                id: row
                required property var modelData
                readonly property var item: modelData.item
                width: ListView.view.width
                hoverEnabled: true
                padding: Kirigami.Units.smallSpacing * 2
                background: Rectangle {
                    radius: Kirigami.Units.cornerRadius * 1.5
                    color: row.hovered ? root.style.surfaceSubtle : "transparent"
                    border.width: row.visualFocus ? 2 : 0
                    border.color: root.style.accent
                }

                contentItem: RowLayout {
                    spacing: Kirigami.Units.largeSpacing
                    Rectangle {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.medium + 8
                        Layout.preferredHeight: Layout.preferredWidth
                        // artists get round pictures, like in Music Assistant
                        radius: row.modelData.kind === "artist" ? width / 2 : Kirigami.Units.cornerRadius
                        color: Qt.rgba(1, 1, 1, 0.08)
                        clip: true
                        Kirigami.Icon {
                            anchors.centerIn: parent
                            width: Kirigami.Units.iconSizes.smallMedium
                            height: width
                            isMask: true
                            color: root.style.textMuted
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
                        Kirigami.ShadowedImage {
                            id: thumb
                            anchors.fill: parent
                            radius: parent.radius
                            source: lib.ma.imageUrl(row.item, 80)
                            sourceSize.width: 80
                            sourceSize.height: 80
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            visible: status === Image.Ready
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            color: root.style.text
                            text: row.item.name
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                        Text {
                            Layout.fillWidth: true
                            text: lib.subtitle(row.item)
                            visible: text.length > 0
                            elide: Text.ElideRight
                            color: root.style.textMuted
                            font: Kirigami.Theme.smallFont
                            textFormat: Text.PlainText
                        }
                    }
                    Kirigami.Icon {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Layout.preferredWidth
                        visible: lib.isFavorite(row.item) && lib.category !== "favorites"
                        source: "starred-symbolic"
                        isMask: true
                        color: root.style.accent
                    }
                    CircleButton {
                        visible: row.hovered || row.visualFocus
                        size: Kirigami.Units.gridUnit * 1.6
                        iconSize: Kirigami.Units.iconSizes.small
                        iconColor: root.style.textSecondary
                        iconName: "media-playback-start"
                        text: i18n("Play now")
                        onClicked: lib.play(row.item, "replace", lib.detail ? lib.detail.item : null)
                    }
                    CircleButton {
                        visible: (row.hovered || row.visualFocus) && row.modelData.kind !== "radio"
                        size: Kirigami.Units.gridUnit * 1.6
                        iconSize: Kirigami.Units.iconSizes.small
                        iconColor: root.style.textSecondary
                        iconName: "media-playlist-append"
                        text: i18n("Add to queue")
                        onClicked: lib.play(row.item, "add")
                    }
                    CircleButton {
                        visible: row.hovered || row.visualFocus
                        size: Kirigami.Units.gridUnit * 1.6
                        iconSize: Kirigami.Units.iconSizes.small
                        iconColor: root.style.textSecondary
                        iconName: "overflow-menu"
                        text: i18n("More options")
                        onClicked: lib.showMenu(row.item, lib.detail ? lib.detail.item : null)
                    }
                }
                onClicked: lib.activate(row.modelData)

                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: lib.showMenu(row.item, lib.detail ? lib.detail.item : null)
                }
            }

            footer: Item {
                width: ListView.view.width
                height: lib.loading && list.count > 0 ? Kirigami.Units.gridUnit * 2 : 0
                PlasmaComponents3.BusyIndicator {
                    anchors.centerIn: parent
                    visible: parent.height > 0
                    running: visible
                    height: Kirigami.Units.gridUnit * 1.5
                    width: height
                }
            }
        }
    }

    PlasmaComponents3.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: lib.useGrid
        contentWidth: availableWidth
        QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

        GridView {
            id: grid
            readonly property int columns: Math.max(2, Math.floor(width / (Kirigami.Units.gridUnit * 6)))
            flickableDirection: Flickable.VerticalFlick
            model: lib.useGrid ? lib.currentRows : []
            clip: true
            reuseItems: true
            cellWidth: Math.floor(width / columns)
            cellHeight: cellWidth + Kirigami.Units.gridUnit * 2.6
            onAtYEndChanged: if (atYEnd) lib.loadMore()

            delegate: QQC2.ItemDelegate {
                id: tile
                required property var modelData
                readonly property var item: modelData.item
                width: grid.cellWidth
                height: grid.cellHeight
                hoverEnabled: true
                padding: Kirigami.Units.smallSpacing
                background: Rectangle {
                    radius: Kirigami.Units.cornerRadius * 2
                    color: tile.hovered ? root.style.surfaceSubtle : "transparent"
                    border.width: tile.visualFocus ? 2 : 0
                    border.color: root.style.accent
                }

                contentItem: ColumnLayout {
                    spacing: 2
                    Kirigami.ShadowedRectangle {
                        id: cover
                        Layout.fillWidth: true
                        Layout.preferredHeight: width
                        radius: tile.modelData.kind === "artist" ? width / 2 : Kirigami.Units.cornerRadius * 1.5
                        color: Qt.rgba(1, 1, 1, 0.08)
                        shadow.size: Kirigami.Units.smallSpacing * 2
                        shadow.yOffset: Kirigami.Units.smallSpacing
                        shadow.color: Qt.rgba(0, 0, 0, 0.35)

                        Kirigami.Icon {
                            anchors.centerIn: parent
                            width: Kirigami.Units.iconSizes.medium
                            height: width
                            isMask: true
                            color: root.style.textMuted
                            visible: tileImage.status !== Image.Ready
                            source: {
                                switch (tile.modelData.kind) {
                                case "radio": return "radio";
                                case "playlist": return "view-media-playlist";
                                case "artist": return "view-media-artist";
                                case "track": return "audio-x-generic";
                                default: return "media-album-cover";
                                }
                            }
                        }
                        Kirigami.ShadowedImage {
                            id: tileImage
                            anchors.fill: parent
                            radius: parent.radius
                            source: lib.ma.imageUrl(tile.item, 256)
                            sourceSize.width: 256
                            sourceSize.height: 256
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            visible: status === Image.Ready
                        }
                        Kirigami.Icon {
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.margins: Kirigami.Units.smallSpacing
                            width: Kirigami.Units.iconSizes.small
                            height: width
                            visible: lib.isFavorite(tile.item)
                            source: "starred-symbolic"
                            isMask: true
                            color: root.style.accent
                        }
                        CircleButton {
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: Kirigami.Units.smallSpacing
                            visible: tile.hovered || tile.visualFocus
                            variant: "primary"
                            size: Kirigami.Units.gridUnit * 1.8
                            iconSize: Kirigami.Units.iconSizes.small
                            iconName: "media-playback-start"
                            text: i18n("Play now")
                            onClicked: lib.play(tile.item, "replace")
                        }
                        CircleButton {
                            anchors.left: parent.left
                            anchors.bottom: parent.bottom
                            anchors.margins: Kirigami.Units.smallSpacing
                            visible: tile.hovered || tile.visualFocus
                            variant: "soft"
                            size: Kirigami.Units.gridUnit * 1.6
                            iconSize: Kirigami.Units.iconSizes.small
                            iconName: "overflow-menu"
                            text: i18n("More options")
                            onClicked: lib.showMenu(tile.item, null)
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.topMargin: Kirigami.Units.smallSpacing
                        text: tile.item.name
                        color: root.style.text
                        font: Kirigami.Theme.smallFont
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        horizontalAlignment: tile.modelData.kind === "artist" ? Text.AlignHCenter : Text.AlignLeft
                    }
                    Text {
                        Layout.fillWidth: true
                        text: lib.subtitle(tile.item)
                        visible: text.length > 0
                        color: root.style.textMuted
                        font: Kirigami.Theme.smallFont
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                    Item { Layout.fillHeight: true }
                }
                onClicked: lib.activate(modelData)

                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: lib.showMenu(tile.item, null)
                }
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        Layout.alignment: Qt.AlignCenter
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.gridUnit
        visible: lib.currentRows.length === 0 && !lib.loading && !(lib.detail && lib.detail.loading)
        iconName: lib.searching || lib.filterText ? "edit-find"
            : (lib.category === "favorites" ? "view-media-favorite" : "folder-music-symbolic")
        text: {
            if (lib.detail && lib.filterText) return i18n("No matches in here");
            if (lib.detail) return i18n("Nothing in here");
            if (lib.searching) return i18n("Nothing found");
            if (lib.category === "favorites") return i18n("No favorites yet");
            if (lib.category === "recent") return i18n("Nothing played yet");
            return i18n("Nothing in your library");
        }
        explanation: !lib.searching && !lib.detail && lib.category === "favorites"
            ? i18n("Mark radio stations, playlists, albums, artists or tracks as favorite to see them here.") : ""
    }

    // ------------------------------------------------------------ context menu
    PlasmaComponents3.Menu {
        id: itemMenu
        property var target: null
        property var context: null
        property bool favorite: false

        PlasmaComponents3.MenuItem {
            text: i18n("Play now")
            icon.name: "media-playback-start"
            onTriggered: lib.play(itemMenu.target, "replace", itemMenu.context)
        }
        PlasmaComponents3.MenuItem {
            text: i18n("Play next")
            icon.name: "media-playlist-play"
            onTriggered: lib.play(itemMenu.target, "next")
        }
        PlasmaComponents3.MenuItem {
            text: i18n("Add to queue")
            icon.name: "media-playlist-append"
            onTriggered: lib.play(itemMenu.target, "add")
        }
        PlasmaComponents3.MenuSeparator {}
        PlasmaComponents3.MenuItem {
            text: itemMenu.favorite ? i18n("Remove from favorites") : i18n("Add to favorites")
            icon.name: itemMenu.favorite ? "non-starred-symbolic" : "starred-symbolic"
            onTriggered: lib.toggleFavorite(itemMenu.target)
        }
    }
}
