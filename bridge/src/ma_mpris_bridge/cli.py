"""Command line entry point: ``ma-mpris-bridge [run|login|players]``."""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import getpass
import logging
import signal
import socket
import sys
from pathlib import Path

import aiohttp
from music_assistant_client import MusicAssistantClient
from music_assistant_client.auth_helpers import login_with_token
from music_assistant_client.exceptions import CannotConnect
from music_assistant_models.errors import LoginFailed

from . import __version__
from .bridge import Bridge, FatalConfigError, Supervisor
from .config import Config, default_config_path

LOGGER = logging.getLogger("ma_mpris_bridge")


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="ma-mpris-bridge",
        description="Expose Music Assistant players as MPRIS media players.",
    )
    p.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    p.add_argument(
        "-c", "--config", type=Path, help=f"config file (default: {default_config_path()})"
    )
    p.add_argument("-v", "--verbose", action="count", default=0, help="more logging (-vv: debug)")
    sub = p.add_subparsers(dest="command")

    sub.add_parser("run", help="run the bridge (default)")

    login = sub.add_parser("login", help="log in and store a long-lived token in the config")
    login.add_argument("--server", help="server URL, e.g. http://192.168.1.10:8095")
    login.add_argument("--username", help="Music Assistant username")
    login.add_argument(
        "--token",
        help="store an existing long-lived token instead of logging in (create one in the "
        "Music Assistant web UI: profile picture at the bottom left -> Profile)",
    )

    sub.add_parser("players", help="list the players the server knows about")
    return p


def _setup_logging(verbosity: int) -> None:
    level = logging.WARNING
    if verbosity == 1:
        level = logging.INFO
    elif verbosity >= 2:
        level = logging.DEBUG
    logging.basicConfig(level=level, format="%(levelname)s %(name)s: %(message)s")
    # our own messages at INFO are useful in the journal even without -v
    LOGGER.setLevel(min(level, logging.INFO))


async def _cmd_run(cfg: Config) -> int:
    supervisor = Supervisor(cfg)
    loop = asyncio.get_running_loop()
    main = asyncio.current_task()
    assert main is not None
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, main.cancel)
    try:
        await supervisor.run()
    except FatalConfigError as err:
        LOGGER.error("%s", err)
        return 2
    except asyncio.CancelledError:
        pass
    return 0


def _prompt_login(cfg: Config, args: argparse.Namespace) -> tuple[str, str | None, str]:
    """Ask for missing login details (synchronously, before the event loop starts)."""
    server = args.server or input(f"Server URL [{cfg.server_url}]: ").strip() or cfg.server_url
    if args.token:
        return server.rstrip("/"), None, ""
    username = args.username or input("Username: ").strip()
    password = getpass.getpass("Password: ")
    return server.rstrip("/"), username, password


async def _cmd_login(
    cfg: Config, args: argparse.Namespace, path: Path | None, creds: tuple[str, str | None, str]
) -> int:
    server, username, password = creds
    if args.token:
        token = args.token
    else:
        assert username is not None
        token_name = f"ma-mpris-bridge ({socket.gethostname()})"
        try:
            async with aiohttp.ClientSession() as session:
                _user, token = await login_with_token(
                    server, username, password, token_name=token_name, aiohttp_session=session
                )
        except LoginFailed as err:
            print(f"Login failed: {err}", file=sys.stderr)
            return 1
        except CannotConnect as err:
            print(f"Cannot connect to {server}: {err}", file=sys.stderr)
            return 1
    # verify the token works before saving it
    try:
        async with (
            aiohttp.ClientSession() as session,
            MusicAssistantClient(server, session, token=token) as client,
        ):
            info = client.server_info
            print(f"Connected to Music Assistant {info.server_version if info else ''}".strip())
    except Exception as err:  # noqa: BLE001
        print(f"Token check failed: {err}", file=sys.stderr)
        return 1
    cfg.server_url = server
    cfg.token = token
    saved = cfg.save(path)
    print(f"Saved configuration to {saved}")
    return 0


async def _cmd_players(cfg: Config) -> int:
    from music_assistant_models.player import Player

    servers = cfg.credentials_list()
    if not servers:
        print(
            "No server configured - enter server address and token in the settings of the "
            "Music Assistant Plasma widget.",
            file=sys.stderr,
        )
        return 2
    rc = 0
    for creds in servers:
        print(f"\n{creds.server_url}  (from {creds.source})")
        try:
            async with (
                aiohttp.ClientSession() as session,
                MusicAssistantClient(creds.server_url, session, token=creds.token) as client,
            ):
                players = await client.send_command("players/all")
        except Exception as err:  # noqa: BLE001
            print(f"  cannot connect: {err}", file=sys.stderr)
            rc = 1
            continue
        bridge = Bridge(cfg)
        print(f"  {'NAME':30} {'ID':40} {'STATE':8} EXPOSED")
        for raw in sorted(players, key=lambda p: p.get("name", "").casefold()):
            player = Player.from_dict(raw)
            exposed = "yes" if bridge.should_expose(player) else "no"
            print(
                f"  {player.name[:30]:30} {player.player_id[:40]:40} "
                f"{player.playback_state:8} {exposed}"
            )
    return rc


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    _setup_logging(args.verbose)
    try:
        cfg = Config.load(args.config)
    except (ValueError, OSError) as err:
        print(f"Invalid configuration: {err}", file=sys.stderr)
        return 2
    command = args.command or "run"
    with contextlib.suppress(KeyboardInterrupt):
        if command == "login":
            creds = _prompt_login(cfg, args)
            return asyncio.run(_cmd_login(cfg, args, args.config, creds))
        if command == "players":
            return asyncio.run(_cmd_players(cfg))
        return asyncio.run(_cmd_run(cfg))
    return 130


if __name__ == "__main__":
    sys.exit(main())
