"""A small fake Music Assistant server for tests and widget development.

It speaks enough of the Music Assistant WebSocket API (auth, players, queues,
basic library listings and player commands) to drive the bridge and the widget
without real speakers.

Run standalone:  python tools/mock_ma_server.py --port 8095 --token devtoken
"""

from __future__ import annotations

import argparse
import asyncio
import copy
import json
import struct
import time
import zlib
from typing import Any

from aiohttp import WSMsgType, web

SCHEMA_VERSION = 101
DEFAULT_TOKEN = "testtoken"
LOGIN_USER = ("admin", "secret")


def _cover_png(seed: int, size: int = 96) -> bytes:
    """A simple gradient 'album cover' as PNG (no imaging libraries needed)."""
    r0, g0, b0 = (seed * 67) % 200 + 30, (seed * 131) % 200 + 30, (seed * 29) % 200 + 30
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            t = (x + y) / (2 * size)
            row += bytes((int(r0 * (1 - t) + 240 * t) % 256, int(g0 * (1 - t) + 120 * t) % 256,
                          int(b0 * (1 - t) + 60 * t) % 256))
        rows.append(bytes(row))
    raw = zlib.compress(b"".join(rows))

    def chunk(kind: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))

    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", raw)
            + chunk(b"IEND", b""))


def _player(player_id: str, name: str, **extra: Any) -> dict[str, Any]:
    base: dict[str, Any] = {
        "player_id": player_id,
        "provider": "mock",
        "type": "player",
        "name": name,
        "available": True,
        "device_info": {"model": "Mock speaker", "manufacturer": "Mock"},
        "supported_features": [
            "power", "volume_set", "volume_mute", "pause", "set_members", "seek",
            "next_previous",
        ],
        "playback_state": "idle",
        "elapsed_time": None,
        "elapsed_time_last_updated": None,
        "powered": True,
        "volume_level": 30,
        "volume_muted": False,
        "group_members": [],
        "static_group_members": [],
        "can_group_with": [],
        "synced_to": None,
        "active_source": None,
        "source_list": [],
        "active_group": None,
        "current_media": None,
        "enabled": True,
        "hide_in_ui": False,
        "icon": "speaker",
        "group_volume": None,
        "group_volume_muted": None,
    }
    base.update(extra)
    return base


def _images(key: str) -> dict[str, Any]:
    return {"images": [{"type": "thumb", "path": key, "provider": "library",
                        "proxy_id": key, "remotely_accessible": False}]}


def _track(n: int) -> dict[str, Any]:
    return {
        "item_id": str(n),
        "provider": "library",
        "name": f"Song {n}",
        "uri": f"library://track/{n}",
        "media_type": "track",
        "duration": 180 + n,
        "artists": [{"item_id": "1", "provider": "library", "name": f"Artist {n}",
                     "media_type": "artist", "uri": "library://artist/1"}],
        "album": {"item_id": "1", "provider": "library", "name": "Mock Album",
                  "media_type": "album", "uri": "library://album/1"},
    }


def _queue_item(queue_id: str, n: int) -> dict[str, Any]:
    return {
        "queue_id": queue_id,
        "queue_item_id": f"qi{n}",
        "name": f"Artist {n} - Song {n}",
        "duration": 180 + n,
        "sort_index": n,
        "media_item": _track(n),
        "image": None,
        "index": n,
        "available": True,
    }


class MockMusicAssistant:
    def __init__(self, token: str = DEFAULT_TOKEN) -> None:
        self.token = token
        self.long_lived_tokens: list[str] = []
        self.commands: list[tuple[str, dict[str, Any]]] = []
        self.clients: set[web.WebSocketResponse] = set()
        self.players: dict[str, dict[str, Any]] = {}
        self.queues: dict[str, dict[str, Any]] = {}
        self.queue_items: dict[str, list[dict[str, Any]]] = {}
        self.base_url = ""
        # simulate an unreachable server for the HTTP API (tests)
        self.http_down = False
        self.library: dict[str, list[dict[str, Any]]] = {}
        self._seed()

    # ------------------------------------------------------------------ fixture data
    def _seed(self) -> None:
        self.players = {
            "kitchen": _player("kitchen", "Kitchen"),
            "living_room": _player("living_room", "Living Room", volume_level=55),
            "office": _player("office", "Office", volume_level=20),
        }
        for pid in ("kitchen", "living_room", "office"):
            self.players[pid]["can_group_with"] = [p for p in self.players if p != pid]
        for pid, player in self.players.items():
            self.queues[pid] = {
                "queue_id": pid,
                "active": False,
                "display_name": player["name"],
                "available": True,
                "items": 0,
                "shuffle_enabled": False,
                "repeat_mode": "off",
                "current_index": None,
                "elapsed_time": 0,
                "elapsed_time_last_updated": time.time(),
                "state": "idle",
                "current_item": None,
                "next_item": None,
            }
            self.queue_items[pid] = []
        artists = [{"item_id": str(n), "provider": "library", "name": f"Artist {n}",
                    "uri": f"library://artist/{n}", "media_type": "artist",
                    "favorite": False} for n in range(1, 4)]
        self.library = {
            "artists": artists,
            "albums": [{"item_id": str(n), "provider": "library", "name": f"Album {n}",
                        "uri": f"library://album/{n}", "media_type": "album", "favorite": False,
                        "artists": [artists[(n - 1) % 3]], "metadata": _images(f"album{n}")}
                       for n in range(1, 6)],
            "tracks": [dict(_track(n), favorite=False) for n in range(1, 8)],
            "playlists": [{"item_id": "pl1", "provider": "library", "name": "Mock Playlist",
                           "uri": "library://playlist/pl1", "media_type": "playlist",
                           "favorite": True, "owner": "admin",
                           "metadata": _images("playlist1")}],
            "radios": [{"item_id": "r1", "provider": "library", "name": "Mock Radio",
                        "uri": "library://radio/r1", "media_type": "radio", "favorite": True}],
        }

    def start_playing(self, player_id: str, n_items: int = 5, index: int = 0) -> None:
        """Put a player into 'playing a queue' state (used by tests)."""
        items = [_queue_item(player_id, i) for i in range(n_items)]
        self.queue_items[player_id] = items
        q = self.queues[player_id]
        q.update(active=True, items=n_items)
        self._set_index(player_id, index)
        self._set_state(player_id, "playing")

    def _set_index(self, player_id: str, index: int) -> None:
        q = self.queues[player_id]
        items = self.queue_items[player_id]
        index = max(0, min(index, len(items) - 1))
        item = items[index]
        track = item["media_item"]
        q.update(
            current_index=index,
            current_item=item,
            next_item=items[index + 1] if index + 1 < len(items) else None,
            elapsed_time=0,
            elapsed_time_last_updated=time.time(),
        )
        p = self.players[player_id]
        p["active_source"] = player_id
        p["elapsed_time"] = 0
        p["elapsed_time_last_updated"] = time.time()
        p["current_media"] = {
            "uri": track["uri"],
            "media_type": "track",
            "title": track["name"],
            "artist": track["artists"][0]["name"],
            "album": track["album"]["name"],
            "image_url": f"{self.base_url}/imageproxy/mock{index}?size=512",
            "duration": track["duration"],
            "queue_item_id": item["queue_item_id"],
            "source_id": player_id,
        }

    def _item_by_uri(self, uri: str) -> dict[str, Any]:
        for items in self.library.values():
            for i in items:
                if i["uri"] == uri:
                    return i
        raise ValueError(f"unknown uri {uri}")

    def _set_state(self, player_id: str, state: str) -> None:
        p = self.players[player_id]
        q = self.queues[player_id]
        now = time.time()
        # freeze/unfreeze elapsed time
        if p["playback_state"] == "playing" and p["elapsed_time"] is not None:
            elapsed = p["elapsed_time"] + (now - (p["elapsed_time_last_updated"] or now))
            p["elapsed_time"] = q["elapsed_time"] = elapsed
        p["elapsed_time_last_updated"] = q["elapsed_time_last_updated"] = now
        p["playback_state"] = state
        q["state"] = state

    # ------------------------------------------------------------------ events
    async def broadcast(self, event: str, object_id: str | None, data: Any) -> None:
        msg = json.dumps({"event": event, "object_id": object_id, "data": data})
        for ws in list(self.clients):
            if not ws.closed:
                await ws.send_str(msg)

    async def push_player(self, player_id: str) -> None:
        await self.broadcast("player_updated", player_id, self.players[player_id])

    async def push_queue(self, queue_id: str) -> None:
        await self.broadcast("queue_updated", queue_id, self.queues[queue_id])

    async def push_all(self, player_id: str) -> None:
        await self.push_player(player_id)
        await self.push_queue(player_id)

    # ------------------------------------------------------------------ commands
    async def handle_command(self, command: str, args: dict[str, Any]) -> Any:  # noqa: C901
        self.commands.append((command, copy.deepcopy(args)))
        pid = args.get("player_id") or args.get("queue_id")
        p = self.players.get(pid) if pid else None
        match command:
            case "players/all":
                return list(self.players.values())
            case "player_queues/all":
                return list(self.queues.values())
            case "player_queues/items":
                limit = args.get("limit", 500)
                offset = args.get("offset", 0)
                return self.queue_items[args["queue_id"]][offset: offset + limit]
            case "players/cmd/play" | "player_queues/play":
                self._set_state(pid, "playing")
            case "players/cmd/pause" | "player_queues/pause":
                self._set_state(pid, "paused")
            case "players/cmd/play_pause" | "player_queues/play_pause":
                self._set_state(pid, "paused" if p["playback_state"] == "playing" else "playing")
            case "players/cmd/stop" | "player_queues/stop":
                self._set_state(pid, "idle")
            case "players/cmd/next" | "player_queues/next":
                self._set_index(pid, (self.queues[pid]["current_index"] or 0) + 1)
            case "players/cmd/previous" | "player_queues/previous":
                self._set_index(pid, (self.queues[pid]["current_index"] or 0) - 1)
            case "player_queues/play_index":
                self._set_index(pid, int(args["index"]))
                self._set_state(pid, "playing")
            case "players/cmd/seek" | "player_queues/seek":
                now = time.time()
                p["elapsed_time"] = self.queues[pid]["elapsed_time"] = args["position"]
                p["elapsed_time_last_updated"] = now
                self.queues[pid]["elapsed_time_last_updated"] = now
            case "players/cmd/volume_set":
                p["volume_level"] = int(args["volume_level"])
            case "players/cmd/group_volume":
                p["group_volume"] = int(args["volume_level"])
            case "players/cmd/volume_mute":
                p["volume_muted"] = bool(args["muted"])
            case "player_queues/shuffle":
                self.queues[pid]["shuffle_enabled"] = bool(args["shuffle_enabled"])
            case "player_queues/repeat":
                self.queues[pid]["repeat_mode"] = args["repeat_mode"]
            case "players/cmd/set_members":
                target = self.players[args["target_player"]]
                members = [m for m in target["group_members"] if m != target["player_id"]]
                for add in args.get("player_ids_to_add") or []:
                    if add not in members:
                        members.append(add)
                    self.players[add]["synced_to"] = target["player_id"]
                    await self.push_player(add)
                for rem in args.get("player_ids_to_remove") or []:
                    if rem in members:
                        members.remove(rem)
                    self.players[rem]["synced_to"] = None
                    await self.push_player(rem)
                target["group_members"] = [target["player_id"], *members] if members else []
                target["group_volume"] = target["volume_level"] if members else None
                await self.push_player(target["player_id"])
                return None
            case "player_queues/play_media":
                self.start_playing(args["queue_id"], 3)
                await self.push_all(args["queue_id"])
                return None
            case cmd if cmd.startswith("music/") and cmd.endswith("/library_items"):
                kind = cmd.split("/")[1]
                items = self.library.get(kind, [])
                if args.get("favorite"):
                    items = [i for i in items if i.get("favorite")]
                offset = int(args.get("offset", 0))
                return items[offset: offset + int(args.get("limit", 500))]
            case "music/albums/album_tracks" | "music/playlists/playlist_tracks":
                return [_track(n) for n in range(1, 5)]
            case "music/artists/artist_albums":
                return [a for a in self.library["albums"] if a["artists"][0]["item_id"]
                        == args["item_id"]]
            case "music/artists/artist_tracks":
                return [_track(n) for n in range(1, 3)]
            case "music/search":
                q = str(args.get("search_query", "")).casefold()
                limit = int(args.get("limit", 5))

                def found(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
                    return [i for i in items if q in i["name"].casefold()][:limit]

                return {
                    "tracks": found([_track(n) for n in range(1, 6)]),
                    "albums": found(self.library["albums"]),
                    "artists": found(self.library["artists"]),
                    "playlists": found(self.library["playlists"]),
                    "radio": found(self.library["radios"]),
                }
            case "music/item_by_uri":
                return self._item_by_uri(args["uri"])
            case "music/favorites/add_item":
                item = self._item_by_uri(args["item"])
                item["favorite"] = True
                return None
            case "music/favorites/remove_item":
                uri = f"library://{args['media_type']}/{args['library_item_id']}"
                for items in self.library.values():
                    for i in items:
                        if i["uri"] == uri:
                            i["favorite"] = False
                return None
            case "music/recently_played_items":
                return [{"item_id": "2", "provider": "library", "name": "Song 2",
                         "uri": "library://track/2", "media_type": "track"},
                        self.library["albums"][0]]
            case "player_queues/move_item":
                items = self.queue_items[args["queue_id"]]
                q = self.queues[args["queue_id"]]
                idx = next(i for i, it in enumerate(items)
                           if it["queue_item_id"] == args["queue_item_id"])
                shift = int(args["pos_shift"])
                new = (q["current_index"] or 0) + 1 if shift == 0 else idx + shift
                items.insert(max(0, min(new, len(items) - 1)), items.pop(idx))
                return None
            case "player_queues/delete_item":
                items = self.queue_items[args["queue_id"]]
                items[:] = [it for it in items if it["queue_item_id"] != args["item_id_or_index"]]
                self.queues[args["queue_id"]]["items"] = len(items)
                return None
            case "player_queues/transfer":
                src, dst = args["source_queue_id"], args["target_queue_id"]
                self.queue_items[dst] = [dict(i, queue_id=dst) for i in self.queue_items[src]]
                self.queues[dst].update(active=True, items=len(self.queue_items[dst]))
                self._set_index(dst, self.queues[src]["current_index"] or 0)
                self._set_state(dst, "playing")
                self._set_state(src, "idle")
                self.queues[src]["active"] = False
                return None
            case "auth/token/create":
                token = f"longlived-{len(self.long_lived_tokens) + 1}"
                self.long_lived_tokens.append(token)
                return token
            case "auth/me":
                return {"user_id": "u1", "username": "admin", "role": "admin"}
            case _:
                return []
        if p is not None:
            await self.push_all(pid)
        return None

    # ------------------------------------------------------------------ http
    def valid_token(self, token: str | None) -> bool:
        return token is not None and (
            token == self.token or token in self.long_lived_tokens or token == "session-token"
        )

    def server_info(self) -> dict[str, Any]:
        return {
            "server_id": "mock-server",
            "server_version": "2.99.0-mock",
            "schema_version": SCHEMA_VERSION,
            "min_supported_schema_version": 28,
            "base_url": self.base_url,
            "homeassistant_addon": False,
            "onboard_done": True,
        }

    async def info_handler(self, request: web.Request) -> web.Response:
        if self.http_down:
            return web.Response(status=503, text="down")
        return web.json_response(self.server_info())

    async def api_handler(self, request: web.Request) -> web.Response:
        """HTTP JSON-RPC API: POST /api {message_id, command, args} with a bearer token."""
        if self.http_down:
            return web.Response(status=503, text="down")
        data = await request.json()
        mid = data.get("message_id", "unknown")
        auth = request.headers.get("Authorization", "")
        token = auth[7:] if auth.lower().startswith("bearer ") else None
        if not self.valid_token(token):
            return web.json_response(
                {"message_id": mid, "error_code": 20 if token is None else 21,
                 "details": "Authentication required" if token is None
                 else "Authentication failed"},
                status=401,
            )
        try:
            result = await self.handle_command(data["command"], data.get("args") or {})
        except Exception as err:  # noqa: BLE001
            return web.json_response(
                {"message_id": mid, "error_code": 999, "details": str(err)}, status=500
            )
        return web.json_response(result)

    async def ws_handler(self, request: web.Request) -> web.WebSocketResponse:
        ws = web.WebSocketResponse(heartbeat=30)
        await ws.prepare(request)
        await ws.send_str(json.dumps(self.server_info()))
        authenticated = False
        try:
            async for msg in ws:
                if msg.type != WSMsgType.TEXT:
                    continue
                data = json.loads(msg.data)
                mid = data.get("message_id")
                command = data.get("command")
                args = data.get("args") or {}
                if not authenticated:
                    if command == "auth" and self.valid_token(args.get("token")):
                        authenticated = True
                        self.clients.add(ws)
                        await ws.send_str(json.dumps({"message_id": mid, "result": {
                            "authenticated": True,
                            "user": {"user_id": "u1", "username": "admin", "role": "admin"},
                        }}))
                    else:
                        await ws.send_str(json.dumps({
                            "message_id": mid, "error_code": 21,
                            "details": "Authentication failed"}))
                    continue
                try:
                    result = await self.handle_command(command, args)
                    reply = {"message_id": mid, "result": result}
                except Exception as err:  # noqa: BLE001
                    reply = {"message_id": mid, "error_code": 999, "details": str(err)}
                await ws.send_str(json.dumps(reply))
        finally:
            self.clients.discard(ws)
        return ws

    async def login_handler(self, request: web.Request) -> web.Response:
        body = await request.json()
        if (body.get("username"), body.get("password")) != LOGIN_USER:
            return web.json_response({"error": "invalid credentials"}, status=401)
        return web.json_response({
            "user": {"user_id": "u1", "username": "admin", "role": "admin"},
            "token": "session-token",
        })

    async def image_handler(self, request: web.Request) -> web.Response:
        seed = sum(request.match_info["tail"].encode())
        return web.Response(body=_cover_png(seed), content_type="image/png")

    def app(self) -> web.Application:
        app = web.Application()
        app.router.add_get("/ws", self.ws_handler)
        app.router.add_get("/info", self.info_handler)
        app.router.add_post("/api", self.api_handler)
        app.router.add_post("/auth/login", self.login_handler)
        app.router.add_get("/imageproxy/{tail:.*}", self.image_handler)
        return app

    async def start(self, host: str = "127.0.0.1", port: int = 0) -> web.AppRunner:
        runner = web.AppRunner(self.app())
        await runner.setup()
        site = web.TCPSite(runner, host, port)
        await site.start()
        sock = site._server.sockets[0]  # type: ignore[union-attr]
        self.port = sock.getsockname()[1]
        self.base_url = f"http://{host}:{self.port}"
        return runner

    async def close_all_clients(self) -> None:
        for ws in list(self.clients):
            await ws.close()


async def _main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8095)
    parser.add_argument("--token", default="devtoken")
    parser.add_argument("--playing", action="store_true", help="start with 'Kitchen' playing")
    args = parser.parse_args()
    server = MockMusicAssistant(args.token)
    await server.start(args.host, args.port)
    if args.playing:
        server.start_playing("kitchen")
    print(f"Mock Music Assistant on {server.base_url}  token={args.token}  "
          f"login={LOGIN_USER[0]}/{LOGIN_USER[1]}", flush=True)

    async def tick() -> None:
        while True:
            await asyncio.sleep(1)
            for pid, p in server.players.items():
                if p["playback_state"] == "playing" and p["elapsed_time"] is not None:
                    elapsed = p["elapsed_time"] + time.time() - p["elapsed_time_last_updated"]
                    await server.broadcast("queue_time_updated", pid, int(elapsed))

    await tick()


if __name__ == "__main__":
    asyncio.run(_main())
