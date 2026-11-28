"""'This PC as a speaker': run the Sendspin player and keep it running.

Sendspin is the player protocol of Music Assistant; its reference player (the
``sendspin`` package, installed with ``ma-mpris-bridge[sendspin]``) announces itself via
mDNS and Music Assistant then lists the PC as a speaker. Whether it should run, and
under which name, is set in the widget settings.
"""

from __future__ import annotations

import asyncio
import contextlib
import ctypes.util
import importlib.metadata
import logging
import shutil
import socket
import sys
from collections import deque
from collections.abc import Callable
from pathlib import Path
from typing import Any

from .config import SpeakerSettings, widget_speaker_settings

LOGGER = logging.getLogger("ma_mpris_bridge.speaker")


def sendspin_version() -> str | None:
    try:
        return importlib.metadata.version("sendspin")
    except importlib.metadata.PackageNotFoundError:
        return None


def sendspin_executable() -> str | None:
    """The sendspin command next to our interpreter (same venv), else from PATH."""
    local = Path(sys.executable).parent / "sendspin"
    if local.exists():
        return str(local)
    return shutil.which("sendspin")


def portaudio_found() -> bool:
    return ctypes.util.find_library("portaudio") is not None


def audio_devices() -> list[dict[str, Any]]:
    """Audio outputs Sendspin can use (needs the sendspin extra and PortAudio)."""
    try:
        from sendspin.audio_devices import query_devices
    except Exception:  # noqa: BLE001 - not installed, or PortAudio missing
        return []
    try:
        devices = query_devices()
    except Exception:
        LOGGER.exception("Could not list the audio devices")
        return []
    return [
        {"name": d.name, "default": d.is_default, "channels": d.output_channels} for d in devices
    ]


def default_name() -> str:
    return socket.gethostname().split(".")[0] or "Linux PC"


class LocalSpeaker:
    """Starts, stops and restarts ``sendspin daemon`` following the widget settings."""

    def __init__(
        self,
        provider: Callable[[], SpeakerSettings] | None = None,
        command: list[str] | None = None,
    ) -> None:
        self._provider = provider or widget_speaker_settings
        self._command = command
        self.poll_interval = 3.0
        self.restart_delay = 10.0
        self.max_restart_delay = 300.0
        self._proc: asyncio.subprocess.Process | None = None
        self._reader: asyncio.Task[None] | None = None
        self._running_settings: SpeakerSettings | None = None
        self._retry_at = 0.0
        self._delay = self.restart_delay
        self.output: deque[str] = deque(maxlen=20)
        self.error = ""
        self.wanted = False

    # ------------------------------------------------------------------ status
    @property
    def running(self) -> bool:
        return self._proc is not None and self._proc.returncode is None

    @property
    def name(self) -> str:
        settings = self._running_settings or self._settings()
        return settings.name or default_name()

    def status(self) -> dict[str, Any]:
        return {
            "wanted": self.wanted,
            "running": self.running,
            "name": self.name,
            "pid": self._proc.pid if self.running and self._proc else None,
            "error": self.error,
        }

    # ------------------------------------------------------------------ control
    def _settings(self) -> SpeakerSettings:
        try:
            return self._provider()
        except Exception:
            LOGGER.exception("Could not read the speaker settings")
            return self._running_settings or SpeakerSettings()

    def _base_command(self) -> list[str] | None:
        if self._command is not None:
            return list(self._command)
        exe = sendspin_executable()
        return [exe] if exe else None

    async def _start(self, settings: SpeakerSettings) -> None:
        base = self._base_command()
        if base is None:
            self.error = (
                "Sendspin is not installed - install the bridge with the sendspin extra "
                "(widget settings -> Integration)"
            )
            LOGGER.warning("%s", self.error)
            return
        if self._command is None and not portaudio_found():
            self.error = "The PortAudio library is missing (package portaudio / libportaudio2)"
            LOGGER.warning("%s", self.error)
            return
        name = settings.name or default_name()
        cmd = [
            *base,
            "daemon",
            "--name",
            name,
            # the bridge already shows Music Assistant players via MPRIS
            "--disable-mpris",
            # Music Assistant's volume changes this stream only, not the PC's main volume
            "--hardware-volume",
            "false",
        ]
        if settings.device:
            cmd += ["--audio-device", settings.device]
        if settings.delay_ms:
            cmd += ["--output-delay-ms", str(settings.delay_ms)]
        LOGGER.info("Starting the local speaker %r", name)
        self.output.clear()
        self._proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
            stdin=asyncio.subprocess.DEVNULL,
        )
        self._running_settings = settings
        self.error = ""
        self._reader = asyncio.create_task(self._read_output(self._proc))

    async def _read_output(self, proc: asyncio.subprocess.Process) -> None:
        assert proc.stdout is not None
        async for raw in proc.stdout:
            line = raw.decode(errors="replace").rstrip()
            if line:
                self.output.append(line)
                LOGGER.info("sendspin: %s", line)

    async def _stop(self) -> None:
        proc, self._proc = self._proc, None
        self._running_settings = None
        if proc is not None and proc.returncode is None:
            LOGGER.info("Stopping the local speaker")
            proc.terminate()
            try:
                await asyncio.wait_for(proc.wait(), 10)
            except TimeoutError:
                proc.kill()
                await proc.wait()
        if self._reader is not None:
            with contextlib.suppress(asyncio.CancelledError, Exception):
                await asyncio.wait_for(self._reader, 2)
            self._reader = None

    async def step(self) -> None:
        """Compare the settings with the running process once."""
        settings = self._settings()
        self.wanted = settings.enabled
        loop = asyncio.get_running_loop()
        if self._proc is not None and self._proc.returncode is not None:
            # the player exited on its own: remember why and retry later
            code = self._proc.returncode
            last = self.output[-1] if self.output else ""
            self.error = f"Sendspin exited ({code})" + (f": {last}" if last else "")
            LOGGER.warning("%s", self.error)
            await self._stop()
            self._retry_at = loop.time() + self._delay
            self._delay = min(self._delay * 2, self.max_restart_delay)
        if not settings.enabled:
            if self._proc is not None:
                await self._stop()
            self.error = ""
            self._delay = self.restart_delay
            self._retry_at = 0.0
            return
        if self._proc is not None and settings != self._running_settings:
            await self._stop()  # renamed: restart with the new name
            self._retry_at = 0.0
        if self._proc is None and loop.time() >= self._retry_at:
            await self._start(settings)
            if self._proc is None:  # could not start (missing parts): check again later
                self._retry_at = loop.time() + self.restart_delay

    async def run(self) -> None:
        try:
            while True:
                await self.step()
                # a player that keeps running for a while resets the back-off
                if self.running:
                    self._delay = self.restart_delay
                await asyncio.sleep(self.poll_interval)
        finally:
            await self._stop()
