"""Command line entry point: ``ma-mpris-bridge [run|login|players]``."""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import getpass
import json
import logging
import os
import shutil
import signal
import socket
import subprocess
import sys
from pathlib import Path

import aiohttp
from music_assistant_client import MusicAssistantClient
from music_assistant_client.auth_helpers import login_with_token
from music_assistant_client.exceptions import CannotConnect
from music_assistant_models.errors import LoginFailed

from . import __version__
from .bridge import Bridge, FatalConfigError, Supervisor
from .config import Config, default_config_path, status_path
from .runner import DESKTOP_FILE
from .speaker import audio_devices, default_name, portaudio_found, sendspin_version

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

    sub.add_parser(
        "install-service",
        help="install and start the systemd user service (autostart) and the KRunner plugin",
    )
    sub.add_parser("install-krunner", help="only install the KRunner plugin (Alt+Space: ma …)")

    status = sub.add_parser("status", help="show what is installed and running")
    status.add_argument("--json", action="store_true", help="machine readable (for the widget)")

    devices = sub.add_parser(
        "audio-devices", help="list the audio outputs the local speaker (Sendspin) can use"
    )
    devices.add_argument("--json", action="store_true", help="machine readable (for the widget)")
    return p


SERVICE_UNIT = """[Unit]
Description=Music Assistant MPRIS bridge
Documentation=https://github.com/redeye86/music-assistant-kde-control
After=graphical-session.target network-online.target
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart={exe} run
Restart=on-failure
RestartSec=10
# exit code 2 = configuration problem (missing/invalid token): do not restart-loop
RestartPreventExitStatus=2

[Install]
WantedBy=graphical-session.target
"""


def krunner_plugin_path() -> Path:
    data_home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    return data_home / "krunner/dbusplugins/ma-mpris-bridge.desktop"


def _cmd_install_krunner() -> int:
    """KRunner finds D-Bus runners through a .desktop file; the bridge answers the queries."""
    path = krunner_plugin_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(DESKTOP_FILE, encoding="utf-8")
    print(f"Wrote {path} (KRunner: type 'ma <search>'; takes effect when KRunner restarts)")
    return 0


def _cmd_install_service() -> int:
    """Write the user unit pointing at this installation, enable and (re)start it."""
    exe = Path(sys.argv[0]).absolute()
    link = Path.home() / ".local/bin/ma-mpris-bridge"
    if link.exists() and link.resolve() == exe.resolve():
        exe = link  # survives re-creating the virtual environment
    config_home = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    _cmd_install_krunner()
    unit = config_home / "systemd/user/ma-mpris-bridge.service"
    unit.parent.mkdir(parents=True, exist_ok=True)
    unit.write_text(SERVICE_UNIT.format(exe=exe), encoding="utf-8")
    print(f"Wrote {unit}")
    if not shutil.which("systemctl"):
        print("systemctl not found - start the bridge yourself: ma-mpris-bridge run")
        return 1
    for cmd in (
        ["systemctl", "--user", "daemon-reload"],
        ["systemctl", "--user", "enable", "ma-mpris-bridge"],
        ["systemctl", "--user", "restart", "ma-mpris-bridge"],
    ):
        if subprocess.run(cmd, check=False).returncode != 0:
            print(f"Failed: {' '.join(cmd)}", file=sys.stderr)
            return 1
    print("Service enabled and started (log: journalctl --user -u ma-mpris-bridge -f)")
    return 0


def _service_state() -> str:
    if not shutil.which("systemctl"):
        return "unknown"
    try:
        out = subprocess.run(
            ["systemctl", "--user", "is-active", "ma-mpris-bridge"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return "unknown"
    return out.stdout.strip() or "unknown"


def _running_status() -> dict | None:
    """Status written by a running bridge, if its process still exists."""
    try:
        data = json.loads(status_path().read_text(encoding="utf-8"))
        os.kill(int(data["pid"]), 0)
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return data


def collect_status() -> dict:
    running = _running_status()
    return {
        "bridge": {
            "version": __version__,
            "service": _service_state(),
            "running": running is not None,
            "servers": running["servers"] if running else [],
        },
        "sendspin": {
            "installed": sendspin_version() is not None,
            "version": sendspin_version(),
            "portaudio": portaudio_found(),
        },
        "speaker": running["speaker"] if running else None,
        "hostname": default_name(),
    }


def _cmd_status(as_json: bool) -> int:
    st = collect_status()
    if as_json:
        print(json.dumps(st))
        return 0
    b, ss, sp = st["bridge"], st["sendspin"], st["speaker"]
    print(
        f"ma-mpris-bridge {b['version']}: service {b['service']}, "
        f"{'running' if b['running'] else 'not running'}"
    )
    for server in b["servers"]:
        print(f"  {server['url']}: {'connected' if server['connected'] else 'not connected'}")
    if ss["installed"]:
        print(
            f"Sendspin {ss['version']} installed, PortAudio "
            f"{'found' if ss['portaudio'] else 'MISSING'}"
        )
    else:
        print("Sendspin not installed (pip extra: ma-mpris-bridge[sendspin])")
    if sp:
        state = "running" if sp["running"] else ("enabled, not running" if sp["wanted"] else "off")
        error = f" - {sp['error']}" if sp["error"] else ""
        print(f"Local speaker {sp['name']!r}: {state}{error}")
    return 0


def _cmd_audio_devices(as_json: bool) -> int:
    devices = audio_devices()
    if as_json:
        print(json.dumps(devices))
        return 0
    if not devices:
        print("No audio devices found (needs Sendspin and the PortAudio library)", file=sys.stderr)
        return 1
    for dev in devices:
        print(f"{dev['name']}{'  (default)' if dev['default'] else ''}")
    return 0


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
        if command == "status":
            return _cmd_status(args.json)
        if command == "install-krunner":
            return _cmd_install_krunner()
        if command == "audio-devices":
            return _cmd_audio_devices(args.json)
        if command == "install-service":
            return _cmd_install_service()
        return asyncio.run(_cmd_run(cfg))
    return 130


if __name__ == "__main__":
    sys.exit(main())
