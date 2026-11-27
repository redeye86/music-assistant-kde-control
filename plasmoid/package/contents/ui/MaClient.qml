/*
 * Music Assistant API client (HTTP JSON-RPC: POST /api with a bearer token).
 *
 * Uses only QtQuick and the built-in XMLHttpRequest - no QtWebSockets module needed -
 * and polls the player/queue state. No Plasma imports, so it can be tested headless
 * against a mock server. SPDX-License-Identifier: MIT
 */
import QtQuick

Item {
    id: client

    // ---------------------------------------------------------------- configuration
    property string serverUrl: ""
    property string token: ""
    property bool connectionEnabled: true
    // poll every second while true (popup open / playing), otherwise every `slowInterval` ms
    property bool fastPolling: true
    property int fastInterval: 1000
    property int slowInterval: 5000
    property int requestTimeout: 10000

    // ---------------------------------------------------------------- state (read-only for users)
    // "disconnected" | "connecting" | "connected" | "authFailed" | "notConfigured"
    property string status: "disconnected"
    readonly property bool connected: status === "connected"
    property string lastError: ""
    property var serverInfo: null

    // player_id -> player object (as sent by the server)
    property var players: ({})
    // queue_id -> queue object
    property var queues: ({})
    // visible player ids, sorted by name. Only reassigned when the set changes.
    property var playerIds: []
    // bumps on every player/queue change; bind to it to re-evaluate derived values
    property int revision: 0
    // the items of a queue (probably) changed
    signal queueItemsChanged(string queueId)
    signal commandFailed(string command, string message)

    // ---------------------------------------------------------------- internals
    property int _generation: 0      // bumps on reconnect; stale responses are dropped
    property int _retryDelay: 2000
    property bool _polling: false
    property string _lastPlayersJson: ""
    property string _lastQueuesJson: ""
    property var _requests: []       // in-flight XMLHttpRequests with start times

    readonly property string baseUrl: {
        let u = serverUrl.trim();
        while (u.endsWith("/")) u = u.slice(0, -1);
        if (u.length && u.indexOf("://") < 0) u = "http://" + u;
        return u;
    }

    function _canConnect() {
        return connectionEnabled && baseUrl.length > 0 && token.length > 0;
    }

    function reconnect() {
        retryTimer.stop();
        _generation++;
        _abortAll();
        _reset();
        if (!_canConnect()) {
            status = connectionEnabled ? "notConfigured" : "disconnected";
            return;
        }
        _retryDelay = 2000;
        status = "connecting";
        _connect();
    }

    function _reset() {
        // ids first: views index `players` by these ids
        playerIds = [];
        players = {};
        queues = {};
        serverInfo = null;
        _lastPlayersJson = "";
        _lastQueuesJson = "";
        _polling = false;
        revision++;
    }

    function _abortAll() {
        const reqs = _requests;
        _requests = [];
        for (const r of reqs) {
            r.aborted = true;
            try { r.xhr.abort(); } catch (e) {}
        }
    }

    /*
     * Low level HTTP request. done(status, parsedBodyOrNull, rawText); status 0 = network error.
     */
    function _http(method, path, body, authToken, done) {
        const xhr = new XMLHttpRequest();
        const entry = { xhr: xhr, started: Date.now(), aborted: false };
        _requests.push(entry);
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            const idx = client._requests.indexOf(entry);
            if (idx >= 0) client._requests.splice(idx, 1);
            if (entry.aborted) return;
            let data = null;
            try { data = xhr.responseText ? JSON.parse(xhr.responseText) : null; } catch (e) { data = null; }
            done(xhr.status, data, xhr.responseText);
        };
        xhr.open(method, baseUrlFor(path));
        xhr.setRequestHeader("Content-Type", "application/json");
        if (authToken) xhr.setRequestHeader("Authorization", "Bearer " + authToken);
        xhr.send(body === null ? "" : JSON.stringify(body));
    }

    function baseUrlFor(path) {
        return path.indexOf("://") > 0 ? path : baseUrl + path;
    }

    function _errorText(status, data, raw) {
        if (data && data.details) return String(data.details);
        if (status === 0) return "Server not reachable";
        return "HTTP " + status + (raw && raw.length < 200 ? ": " + raw : "");
    }

    /*
     * Send a command. `callback(result)` on success, `errorCallback(message)` on failure.
     */
    function command(cmd, args, callback, errorCallback) {
        if (!_canConnect()) {
            if (errorCallback) errorCallback("not configured");
            return;
        }
        const gen = _generation;
        _http("POST", "/api", { message_id: String(Date.now()), command: cmd, args: args || {} }, token,
              function (st, data, raw) {
            if (gen !== client._generation) return;
            if (st === 200) {
                if (callback) callback(data);
                return;
            }
            if (st === 401) client._authFailed(client._errorText(st, data, raw));
            else if (st === 0 && client.connected) client._connectionLost(client._errorText(st, data, raw));
            if (errorCallback) errorCallback(client._errorText(st, data, raw));
        });
    }

    // fire-and-forget command that reports failures through commandFailed()
    function send(cmd, args) {
        command(cmd, args, function () { client.pollSoon(); },
                function (msg) { client.commandFailed(cmd, msg); });
    }

    function _connect() {
        const gen = _generation;
        // server info is public; it tells us the server is there at all
        _http("GET", "/info", null, "", function (st, data, raw) {
            if (gen !== client._generation) return;
            if (st !== 200 || !data) {
                client._connectionLost(client._errorText(st, data, raw));
                return;
            }
            client.serverInfo = data;
            client.poll();
        });
    }

    function _authFailed(err) {
        _generation++;
        _abortAll();
        lastError = String(err);
        status = "authFailed";
        retryTimer.stop();
    }

    function _connectionLost(err) {
        lastError = String(err);
        if (status === "authFailed") return;
        const wasConnected = connected;
        _generation++;
        _abortAll();
        _reset();
        if (wasConnected) console.warn("MaClient: connection lost:", err);
        if (!_canConnect()) return;
        status = "connecting";
        retryTimer.interval = _retryDelay;
        _retryDelay = Math.min(_retryDelay * 2, 30000);
        retryTimer.restart();
    }

    // fetch players and queues once
    function poll() {
        if (_polling || !_canConnect() || status === "authFailed") return;
        _polling = true;
        const gen = _generation;
        let left = 2;
        let gotPlayers = null, gotQueues = null;
        const finish = function () {
            if (--left > 0 || gen !== client._generation) return;
            client._polling = false;
            if (gotPlayers === null || gotQueues === null) return;
            client._applyState(gotPlayers, gotQueues);
            if (client.status !== "connected") {
                client.status = "connected";
                client.lastError = "";
                client._retryDelay = 2000;
            }
        };
        command("players/all", {}, function (list) { gotPlayers = list || []; finish(); },
                function () { finish(); });
        command("player_queues/all", {}, function (list) { gotQueues = list || []; finish(); },
                function () { finish(); });
    }

    function pollSoon() {
        soonTimer.restart();
    }

    function _applyState(playerList, queueList) {
        const pj = JSON.stringify(playerList);
        const qj = JSON.stringify(queueList);
        if (pj === _lastPlayersJson && qj === _lastQueuesJson) return;
        if (qj !== _lastQueuesJson) {
            const old = queues;
            const map = {};
            for (const q of queueList) {
                map[q.queue_id] = q;
                const o = old[q.queue_id];
                if (o && (o.items !== q.items || o.current_index !== q.current_index))
                    queueItemsChanged(q.queue_id);
            }
            queues = map;
        }
        if (pj !== _lastPlayersJson) {
            const map = {};
            for (const p of playerList) map[p.player_id] = p;
            players = map;
            _updatePlayerIds();
        }
        _lastPlayersJson = pj;
        _lastQueuesJson = qj;
        revision++;
    }

    function _isVisible(p) {
        return p && p.available !== false && p.enabled !== false && !p.hide_in_ui
            && p.type !== "protocol";
    }

    function _updatePlayerIds() {
        const ids = Object.keys(players).filter(id => _isVisible(players[id]));
        ids.sort((a, b) => String(players[a].name).localeCompare(String(players[b].name)));
        if (JSON.stringify(ids) !== JSON.stringify(playerIds)) playerIds = ids;
    }

    // ---------------------------------------------------------------- derived helpers
    function player(id) {
        return id ? players[id] || null : null;
    }

    // The Music Assistant queue currently feeding a player, or null.
    function activeQueue(id) {
        const p = players[id];
        if (!p) return null;
        for (const qid of [p.active_source, p.player_id]) {
            const q = qid ? queues[qid] : null;
            if (q && q.active) return q;
        }
        return null;
    }

    function activeSource(p) {
        if (!p || !p.active_source || !p.source_list) return null;
        for (const s of p.source_list) if (s.id === p.active_source) return s;
        return null;
    }

    function usesGroupVolume(p) {
        return !!p && (p.group_members || []).length > 1
            && p.group_volume !== null && p.group_volume !== undefined;
    }

    function volumeOf(p) {
        if (!p) return 0;
        return usesGroupVolume(p) ? (p.group_volume || 0) : (p.volume_level || 0);
    }

    function absoluteUrl(u) {
        if (!u) return "";
        if (/^(https?|file|data):/.test(u)) return u;
        return baseUrl + (u.startsWith("/") ? "" : "/") + u;
    }

    // Elapsed seconds of what a player is playing right now (extrapolated while playing).
    function elapsed(id, nowSeconds) {
        const p = players[id];
        if (!p) return 0;
        const q = activeQueue(id);
        let t = null, stamp = null, rate = 1;
        if (q) {
            t = q.elapsed_time; stamp = q.elapsed_time_last_updated; rate = q.playback_speed || 1;
        } else if (p.elapsed_time !== null && p.elapsed_time !== undefined) {
            t = p.elapsed_time; stamp = p.elapsed_time_last_updated;
        } else if (p.current_media && p.current_media.elapsed_time !== null
                   && p.current_media.elapsed_time !== undefined) {
            t = p.current_media.elapsed_time; stamp = p.current_media.elapsed_time_last_updated;
        }
        if (t === null || t === undefined) return 0;
        if (p.playback_state === "playing" && stamp) {
            const now = nowSeconds ? nowSeconds : Date.now() / 1000;
            t += Math.max(0, now - stamp) * rate;
        }
        const d = p.current_media ? (p.current_media.duration || 0) : 0;
        return d > 0 ? Math.min(t, d) : Math.max(0, t);
    }

    // ---------------------------------------------------------------- commands
    function playPause(id) { send("players/cmd/play_pause", { player_id: id }); }
    function play(id) { send("players/cmd/play", { player_id: id }); }
    function pause(id) { send("players/cmd/pause", { player_id: id }); }
    function stop(id) { send("players/cmd/stop", { player_id: id }); }
    function next(id) { send("players/cmd/next", { player_id: id }); }
    function previous(id) { send("players/cmd/previous", { player_id: id }); }

    function seek(id, seconds) {
        const q = activeQueue(id);
        const pos = Math.max(0, Math.round(seconds));
        if (q) send("player_queues/seek", { queue_id: q.queue_id, position: pos });
        else send("players/cmd/seek", { player_id: id, position: pos });
    }

    function setVolume(id, level) {
        const p = players[id];
        const v = Math.max(0, Math.min(100, Math.round(level)));
        if (usesGroupVolume(p)) send("players/cmd/group_volume", { player_id: id, volume_level: v });
        else send("players/cmd/volume_set", { player_id: id, volume_level: v });
    }

    // volume of a single member, never the group volume
    function setMemberVolume(id, level) {
        send("players/cmd/volume_set", { player_id: id, volume_level: Math.max(0, Math.min(100, Math.round(level))) });
    }

    function setMuted(id, muted) {
        const p = players[id];
        if (usesGroupVolume(p)) send("players/cmd/group_volume_mute", { player_id: id, muted: muted });
        else send("players/cmd/volume_mute", { player_id: id, muted: muted });
    }

    function setPower(id, powered) { send("players/cmd/power", { player_id: id, powered: powered }); }

    function setShuffle(id, enabled) {
        const q = activeQueue(id);
        if (q) send("player_queues/shuffle", { queue_id: q.queue_id, shuffle_enabled: enabled });
        else send("players/cmd/shuffle", { player_id: id, shuffle_enabled: enabled });
    }

    function setRepeat(id, mode) {
        const q = activeQueue(id);
        if (q) send("player_queues/repeat", { queue_id: q.queue_id, repeat_mode: mode });
        else send("players/cmd/repeat", { player_id: id, repeat_mode: mode });
    }

    function shuffleEnabled(id) {
        const q = activeQueue(id);
        if (q) return !!q.shuffle_enabled;
        const s = activeSource(players[id]);
        return !!(s && s.shuffle_enabled);
    }

    function repeatMode(id) {
        const q = activeQueue(id);
        if (q) return q.repeat_mode || "off";
        const s = activeSource(players[id]);
        return (s && s.repeat_mode) || "off";
    }

    function canShuffleRepeat(id) {
        if (activeQueue(id)) return true;
        const s = activeSource(players[id]);
        return !!(s && (s.can_shuffle || s.can_repeat));
    }

    function playIndex(queueId, index) { send("player_queues/play_index", { queue_id: queueId, index: index }); }
    function _sendQueueChange(queueId, cmd, args) {
        command(cmd, args, function () { client.queueItemsChanged(queueId); client.pollSoon(); },
                function (msg) { client.commandFailed(cmd, msg); });
    }
    function deleteQueueItem(queueId, itemId) { _sendQueueChange(queueId, "player_queues/delete_item", { queue_id: queueId, item_id_or_index: itemId }); }
    function clearQueue(queueId) { _sendQueueChange(queueId, "player_queues/clear", { queue_id: queueId }); }

    // startItem: uri of a track inside `uri` (album/playlist) to start from
    function playMedia(queueId, uri, option, startItem) {
        const args = { queue_id: queueId, media: uri };
        if (option) args.option = option;
        if (startItem) args.start_item = startItem;
        _sendQueueChange(queueId, "player_queues/play_media", args);
    }

    function setMembers(targetId, add, remove) {
        send("players/cmd/set_members", {
            target_player: targetId,
            player_ids_to_add: add && add.length ? add : null,
            player_ids_to_remove: remove && remove.length ? remove : null
        });
    }

    function fetchQueueItems(queueId, callback, limit) {
        command("player_queues/items", { queue_id: queueId, limit: limit || 200, offset: 0 }, callback,
                function (e) { callback([]); });
    }

    function fetchFavorites(callback) {
        const result = { radios: [], playlists: [], albums: [], artists: [], tracks: [] };
        const kinds = Object.keys(result);
        let left = kinds.length;
        const done = function () { if (--left === 0) callback(result); };
        for (const kind of kinds) {
            command("music/" + kind + "/library_items", { favorite: true, limit: 50 },
                    function (items) { result[kind] = items || []; done(); },
                    function () { done(); });
        }
    }

    // one page of a library listing; kind: artists, albums, tracks, playlists, radios
    function fetchLibrary(kind, offset, limit, callback, favoriteOnly) {
        const args = { limit: limit || 100, offset: offset || 0, order_by: "sort_name" };
        if (favoriteOnly) args.favorite = true;
        command("music/" + kind + "/library_items", args, function (items) { callback(items || []); },
                function () { callback(null); });
    }

    function fetchRecentlyPlayed(callback) {
        command("music/recently_played_items",
                { limit: 30, media_types: ["track", "album", "playlist", "radio", "artist"] },
                function (items) { callback(items || []); }, function () { callback(null); });
    }

    // contents of an artist, album or playlist; callback(list of {kind, items})
    function fetchChildren(item, callback) {
        const args = { item_id: String(item.item_id), provider_instance_id_or_domain: item.provider || "library" };
        const one = function (cmd, kind, done) {
            command(cmd, args, function (items) { done({ kind: kind, items: items || [] }); },
                    function () { done({ kind: kind, items: [] }); });
        };
        switch (item.media_type) {
        case "album":
            one("music/albums/album_tracks", "track", function (g) { callback([g]); });
            break;
        case "playlist":
            one("music/playlists/playlist_tracks", "track", function (g) { callback([g]); });
            break;
        case "artist": {
            const out = [null, null];
            let left = 2;
            const done = function () { if (--left === 0) callback(out); };
            one("music/artists/artist_albums", "album", function (g) { out[0] = g; done(); });
            one("music/artists/artist_tracks", "track", function (g) { out[1] = g; done(); });
            break;
        }
        default:
            callback([]);
        }
    }

    function fetchItem(uri, callback) {
        command("music/item_by_uri", { uri: uri }, callback, function () { callback(null); });
    }

    // add to / remove from favorites; done(ok) afterwards
    function setFavorite(item, favorite, done) {
        const ok = function () { if (done) done(true); };
        const fail = function (msg) { client.commandFailed("favorite", msg); if (done) done(false); };
        if (favorite) {
            command("music/favorites/add_item", { item: item.uri }, ok, fail);
        } else if (item.provider === "library") {
            command("music/favorites/remove_item",
                    { media_type: item.media_type, library_item_id: item.item_id }, ok, fail);
        } else {
            // provider items carry no library id; newer servers can do it by uri
            command("music/favorites/set_item", { item: item.uri, favorite: false }, ok, fail);
        }
    }

    // move what a queue is playing to another player
    function transferQueue(sourceQueueId, targetQueueId) {
        command("player_queues/transfer",
                { source_queue_id: sourceQueueId, target_queue_id: targetQueueId, auto_play: true },
                function () { client.queueItemsChanged(targetQueueId); client.pollSoon(); },
                function (msg) { client.commandFailed("player_queues/transfer", msg); });
    }

    function moveQueueItem(queueId, itemId, shift) {
        _sendQueueChange(queueId, "player_queues/move_item",
                         { queue_id: queueId, queue_item_id: itemId, pos_shift: shift });
    }

    function search(text, callback) {
        command("music/search", { search_query: text, media_types: ["artist", "album", "track", "playlist", "radio"], limit: 8 },
                callback, function () { callback(null); });
    }

    function imageUrl(item, size) {
        // media items carry metadata.images; queue items an `image`
        let img = item && item.image;
        if (!img && item && item.metadata && item.metadata.images && item.metadata.images.length) {
            img = item.metadata.images.find(i => i.type === "thumb") || item.metadata.images[0];
        }
        if (!img && item && item.media_item) return imageUrl(item.media_item, size);
        if (!img) return "";
        // the server only accepts these sizes (0 = original)
        const sizes = [80, 160, 256, 512, 1024];
        size = sizes.find(s => s >= (size || 256)) || 1024;
        if (img.proxy_id) return baseUrl + "/imageproxy/" + img.proxy_id + "?size=" + size;
        if (img.remotely_accessible) return img.path;
        return baseUrl + "/imageproxy?path=" + encodeURIComponent(encodeURIComponent(img.path))
            + "&provider=" + encodeURIComponent(img.provider) + "&size=" + size;
    }

    /*
     * Log in with username/password and create a long-lived token.
     * callback(token) on success, errorCallback(message) on failure. Does not touch the
     * main connection.
     */
    function loginAndCreateToken(url, username, password, tokenName, callback, errorCallback) {
        let base = url.trim();
        while (base.endsWith("/")) base = base.slice(0, -1);
        if (base.indexOf("://") < 0) base = "http://" + base;
        _http("POST", base + "/auth/login",
              { username: username, password: password,
                credentials: { username: username, password: password } }, "",
              function (st, data, raw) {
            if (st === 401) { errorCallback("Invalid username or password"); return; }
            if (st === 0) { errorCallback("Server not reachable"); return; }
            if (st !== 200 || !data) { errorCallback("Login failed (HTTP " + st + ")"); return; }
            const sessionToken = data.token || data.access_token;
            if (!sessionToken) { errorCallback("No token in server response"); return; }
            client._http("POST", base + "/api",
                         { message_id: "t", command: "auth/token/create", args: { name: tokenName } },
                         sessionToken, function (st2, data2, raw2) {
                if (st2 === 200 && data2) callback(String(data2));
                else errorCallback(client._errorText(st2, data2, raw2));
            });
        });
    }

    // ---------------------------------------------------------------- plumbing
    Timer {
        id: pollTimer
        interval: client.fastPolling ? client.fastInterval : client.slowInterval
        repeat: true
        running: client.connected
        onTriggered: client.poll()
    }

    // a quick refresh shortly after a command
    Timer {
        id: soonTimer
        interval: 250
        onTriggered: client.poll()
    }

    Timer {
        id: retryTimer
        repeat: false
        onTriggered: if (client._canConnect()) client._connect()
    }

    // abort requests that hang (e.g. server gone after suspend)
    Timer {
        interval: 2000
        repeat: true
        running: client.status === "connected" || client.status === "connecting"
        onTriggered: {
            const now = Date.now();
            for (const r of client._requests.slice()) {
                if (now - r.started > client.requestTimeout) {
                    try { r.xhr.abort(); } catch (e) {}
                }
            }
        }
    }

    onServerUrlChanged: reconnectDebounce.restart()
    onTokenChanged: reconnectDebounce.restart()
    onConnectionEnabledChanged: reconnectDebounce.restart()
    onFastPollingChanged: if (fastPolling && connected) poll()
    Component.onCompleted: reconnect()

    Timer {
        id: reconnectDebounce
        interval: 500
        onTriggered: client.reconnect()
    }
}
