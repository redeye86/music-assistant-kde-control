/*
 * Music Assistant WebSocket API client.
 *
 * Deliberately depends only on QtQuick + QtWebSockets (no Plasma imports) so it can be
 * tested headless against a mock server. SPDX-License-Identifier: MIT
 */
import QtQuick
import QtWebSockets

Item {
    id: client

    // ---------------------------------------------------------------- configuration
    property string serverUrl: ""
    property string token: ""
    property bool connectionEnabled: true

    // ---------------------------------------------------------------- state (read-only for users)
    // "disconnected" | "connecting" | "authenticating" | "connected" | "authFailed" | "notConfigured"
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
    // bumps when the items of a queue change: the queue id
    signal queueItemsChanged(string queueId)
    signal commandFailed(string command, string message)

    // ---------------------------------------------------------------- internals
    property var _pending: ({})
    property int _nextId: 1
    property int _retryDelay: 2000

    readonly property string baseUrl: {
        let u = serverUrl.trim();
        while (u.endsWith("/")) u = u.slice(0, -1);
        if (u.length && u.indexOf("://") < 0) u = "http://" + u;
        return u;
    }
    readonly property string wsUrl: baseUrl.replace(/^http/, "ws") + "/ws"

    function _canConnect() {
        return connectionEnabled && baseUrl.length > 0 && token.length > 0;
    }

    function reconnect() {
        reconnectTimer.stop();
        socket.active = false;
        _reset();
        if (!_canConnect()) {
            status = connectionEnabled ? "notConfigured" : "disconnected";
            return;
        }
        _retryDelay = 2000;
        status = "connecting";
        socket.url = wsUrl;
        socket.active = true;
    }

    function _reset() {
        for (const id in _pending) {
            const p = _pending[id];
            if (p.reject) p.reject("connection closed");
        }
        _pending = {};
        // ids first: views index `players` by these ids
        playerIds = [];
        players = {};
        queues = {};
        serverInfo = null;
        revision++;
    }

    function _scheduleReconnect() {
        if (!_canConnect() || status === "authFailed") return;
        status = "connecting";
        reconnectTimer.interval = _retryDelay;
        _retryDelay = Math.min(_retryDelay * 2, 60000);
        reconnectTimer.restart();
    }

    /*
     * Send a command. `callback(result)` on success, `errorCallback(message)` on failure.
     */
    function command(cmd, args, callback, errorCallback) {
        if (socket.status !== WebSocket.Open) {
            if (errorCallback) errorCallback("not connected");
            return;
        }
        const id = String(_nextId++);
        const entry = { cmd: cmd, resolve: callback || null, reject: errorCallback || null, partial: null };
        const p = _pending;
        p[id] = entry;
        socket.sendTextMessage(JSON.stringify({ message_id: id, command: cmd, args: args || {} }));
    }

    // fire-and-forget command that reports failures through commandFailed()
    function send(cmd, args) {
        command(cmd, args, null, function (msg) { client.commandFailed(cmd, msg); });
    }

    function _handleMessage(text) {
        let msg;
        try {
            msg = JSON.parse(text);
        } catch (e) {
            console.warn("MaClient: invalid JSON", e);
            return;
        }
        if (msg.server_id !== undefined && msg.schema_version !== undefined) {
            serverInfo = msg;
            if (msg.schema_version < 28) {
                // servers before Music Assistant 2.7 have no authentication
                status = "connected";
                lastError = "";
                _retryDelay = 2000;
                _fetchInitialState();
                return;
            }
            status = "authenticating";
            command("auth", { token: token }, function (result) {
                if (!result) {
                    _authFailed("Authentication failed");
                    return;
                }
                status = "connected";
                lastError = "";
                _retryDelay = 2000;
                _fetchInitialState();
            }, function (err) { _authFailed(err); });
            return;
        }
        if (msg.message_id !== undefined) {
            const entry = _pending[msg.message_id];
            if (!entry) return;
            if (msg.error_code !== undefined) {
                delete _pending[msg.message_id];
                if (entry.reject) entry.reject(msg.details || ("error " + msg.error_code));
                return;
            }
            if (msg.partial) {
                entry.partial = (entry.partial || []).concat(msg.result || []);
                return;
            }
            delete _pending[msg.message_id];
            let result = msg.result;
            if (entry.partial) result = entry.partial.concat(result || []);
            if (entry.resolve) entry.resolve(result);
            return;
        }
        if (msg.event !== undefined) _handleEvent(msg.event, msg.object_id, msg.data);
    }

    function _authFailed(err) {
        lastError = String(err);
        status = "authFailed";
        socket.active = false;
    }

    function _fetchInitialState() {
        command("players/all", {}, function (list) {
            const map = {};
            for (const p of (list || [])) map[p.player_id] = p;
            players = map;
            _updatePlayerIds();
            revision++;
        });
        command("player_queues/all", {}, function (list) {
            const map = {};
            for (const q of (list || [])) map[q.queue_id] = q;
            queues = map;
            revision++;
        });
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

    function _handleEvent(event, objectId, data) {
        switch (event) {
        case "player_added":
        case "player_updated":
            if (!data || !data.player_id) return;
            players[data.player_id] = data;
            _updatePlayerIds();
            revision++;
            break;
        case "player_removed": {
            const id = objectId || (data && data.player_id);
            delete players[id];
            delete queues[id];
            _updatePlayerIds();
            revision++;
            break;
        }
        case "queue_added":
        case "queue_updated":
            if (!data || !data.queue_id) return;
            queues[data.queue_id] = data;
            revision++;
            break;
        case "queue_time_updated":
            if (queues[objectId]) {
                queues[objectId].elapsed_time = Number(data);
                queues[objectId].elapsed_time_last_updated = Date.now() / 1000;
                revision++;
            }
            break;
        case "queue_items_updated":
            queueItemsChanged(objectId || "");
            break;
        default:
            break;
        }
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
    function deleteQueueItem(queueId, itemId) { send("player_queues/delete_item", { queue_id: queueId, item_id_or_index: itemId }); }
    function clearQueue(queueId) { send("player_queues/clear", { queue_id: queueId }); }

    function playMedia(queueId, uri, option) {
        const args = { queue_id: queueId, media: uri };
        if (option) args.option = option;
        send("player_queues/play_media", args);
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
        const result = { radios: [], playlists: [], albums: [] };
        let left = 3;
        const done = function () { if (--left === 0) callback(result); };
        for (const kind of ["radios", "playlists", "albums"]) {
            command("music/" + kind + "/library_items", { favorite: true, limit: 50 },
                    function (items) { result[kind] = items || []; done(); },
                    function () { done(); });
        }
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
        if (img.proxy_id) return baseUrl + "/imageproxy/" + img.proxy_id + "?size=" + (size || 256);
        if (img.remotely_accessible) return img.path;
        return baseUrl + "/imageproxy?path=" + encodeURIComponent(encodeURIComponent(img.path))
            + "&provider=" + encodeURIComponent(img.provider) + "&size=" + (size || 256);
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
        const xhr = new XMLHttpRequest();
        xhr.open("POST", base + "/auth/login");
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            if (xhr.status === 401) { errorCallback("Invalid username or password"); return; }
            if (xhr.status !== 200) { errorCallback("Login failed (HTTP " + xhr.status + ")"); return; }
            let data;
            try { data = JSON.parse(xhr.responseText); } catch (e) { errorCallback("Invalid server response"); return; }
            const sessionToken = data.token || data.access_token;
            if (!sessionToken) { errorCallback("No token in server response"); return; }
            const helper = tokenSocketComponent.createObject(client, {
                url: base.replace(/^http/, "ws") + "/ws",
                sessionToken: sessionToken,
                tokenName: tokenName,
            });
            helper.finished.connect(function (ok, value) {
                helper.destroy();
                if (ok) callback(value); else errorCallback(value);
            });
            helper.active = true;
        };
        xhr.send(JSON.stringify({ username: username, password: password,
                                  credentials: { username: username, password: password } }));
    }

    Component {
        id: tokenSocketComponent
        WebSocket {
            id: ts
            property string sessionToken
            property string tokenName
            property int step: 0
            signal finished(bool ok, string value)
            active: false
            onTextMessageReceived: function (text) {
                const msg = JSON.parse(text);
                if (step === 0 && msg.server_id !== undefined) {
                    step = 1;
                    sendTextMessage(JSON.stringify({ message_id: "a", command: "auth", args: { token: sessionToken } }));
                } else if (step === 1 && msg.message_id === "a") {
                    if (msg.error_code !== undefined || !msg.result) { finished(false, msg.details || "Authentication failed"); return; }
                    step = 2;
                    sendTextMessage(JSON.stringify({ message_id: "t", command: "auth/token/create", args: { name: tokenName } }));
                } else if (step === 2 && msg.message_id === "t") {
                    step = 3;
                    if (msg.error_code !== undefined) finished(false, msg.details || "Could not create token");
                    else finished(true, String(msg.result));
                    active = false;
                }
            }
            onStatusChanged: function (st) {
                if ((st === WebSocket.Error || st === WebSocket.Closed) && step < 3) {
                    step = 3;
                    finished(false, errorString || "Connection failed");
                }
            }
        }
    }

    // ---------------------------------------------------------------- plumbing
    WebSocket {
        id: socket
        active: false
        onTextMessageReceived: function (message) { client._handleMessage(message); }
        onStatusChanged: function (st) {
            if (st === WebSocket.Error) {
                client.lastError = errorString;
                console.warn("MaClient: websocket error:", errorString);
            }
            if (st === WebSocket.Error || st === WebSocket.Closed) {
                const wasAuthFailed = client.status === "authFailed";
                active = false;
                client._reset();
                if (!wasAuthFailed) client._scheduleReconnect();
            }
        }
    }

    Timer {
        id: reconnectTimer
        repeat: false
        onTriggered: {
            if (!client._canConnect()) return;
            socket.url = client.wsUrl;
            socket.active = true;
        }
    }

    // application-level keepalive: detects dead connections (e.g. after suspend)
    Timer {
        interval: 30000
        repeat: true
        running: client.connected
        property bool waiting: false
        onTriggered: {
            if (waiting) {
                console.warn("MaClient: server not responding, reconnecting");
                waiting = false;
                client.reconnect();
                return;
            }
            waiting = true;
            const t = this;
            client.command("info", {}, function () { t.waiting = false; }, function () { t.waiting = false; });
        }
    }

    onServerUrlChanged: reconnectDebounce.restart()
    onTokenChanged: reconnectDebounce.restart()
    onConnectionEnabledChanged: reconnectDebounce.restart()
    Component.onCompleted: reconnect()

    Timer {
        id: reconnectDebounce
        interval: 500
        onTriggered: client.reconnect()
    }
}
