"""The local speaker (Sendspin) is started, renamed, restarted and stopped as configured."""

from __future__ import annotations

import asyncio
import contextlib
import sys
import textwrap
import time
from pathlib import Path

from ma_mpris_bridge.config import SpeakerSettings, widget_speaker_settings
from ma_mpris_bridge.speaker import LocalSpeaker

FAKE_SENDSPIN = textwrap.dedent("""
    import sys, time, pathlib
    log = pathlib.Path(sys.argv[1])
    log.open("a").write(" ".join(sys.argv[2:]) + "\\n")
    print("fake sendspin started", flush=True)
    if "--name" in sys.argv and sys.argv[sys.argv.index("--name") + 1] == "crash":
        sys.exit(3)
    time.sleep(60)
""")


async def wait_for(pred, timeout: float = 5.0) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if pred():
            return
        await asyncio.sleep(0.02)
    raise AssertionError("condition not met in time")


def make(tmp_path: Path, settings: list[SpeakerSettings]) -> tuple[LocalSpeaker, Path]:
    script = tmp_path / "fake_sendspin.py"
    script.write_text(FAKE_SENDSPIN)
    log = tmp_path / "calls.log"
    speaker = LocalSpeaker(lambda: settings[0], command=[sys.executable, str(script), str(log)])
    speaker.poll_interval = 0.05
    speaker.restart_delay = 0.2
    return speaker, log


async def test_start_rename_stop(tmp_path) -> None:
    settings = [SpeakerSettings(False, "")]
    speaker, log = make(tmp_path, settings)
    task = asyncio.create_task(speaker.run())
    try:
        await asyncio.sleep(0.2)
        assert not speaker.running and not log.exists()

        settings[0] = SpeakerSettings(True, "Office PC")
        await wait_for(lambda: speaker.running and log.exists())
        await wait_for(lambda: "fake sendspin started" in speaker.output)
        args = log.read_text().splitlines()[-1]
        assert args == "daemon --name Office PC --disable-mpris --hardware-volume false"
        assert speaker.status()["name"] == "Office PC"

        first = speaker.status()["pid"]
        settings[0] = SpeakerSettings(True, "Desk")
        await wait_for(lambda: speaker.running and speaker.status()["pid"] != first)
        await wait_for(lambda: "--name Desk" in log.read_text().splitlines()[-1])

        settings[0] = SpeakerSettings(True, "Desk", "pipewire", 150)
        await wait_for(
            lambda: (
                log.read_text()
                .splitlines()[-1]
                .endswith("--audio-device pipewire --output-delay-ms 150")
            )
        )

        settings[0] = SpeakerSettings(False, "Desk")
        await wait_for(lambda: not speaker.running)
    finally:
        task.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await task
    assert not speaker.running


async def test_crash_is_reported_and_retried(tmp_path) -> None:
    settings = [SpeakerSettings(True, "crash")]
    speaker, log = make(tmp_path, settings)
    task = asyncio.create_task(speaker.run())
    try:
        await wait_for(lambda: "exited (3)" in speaker.error)
        await wait_for(lambda: len(log.read_text().splitlines()) >= 2, timeout=5)
    finally:
        task.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await task


async def test_missing_sendspin_is_explained(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr("ma_mpris_bridge.speaker.sendspin_executable", lambda: None)
    speaker = LocalSpeaker(lambda: SpeakerSettings(True, ""))
    await speaker.step()
    assert not speaker.running
    assert "not installed" in speaker.error


def test_speaker_settings_from_widget(tmp_path) -> None:
    rc = tmp_path / "appletsrc"
    rc.write_text(
        textwrap.dedent("""
        [Containments][1][Applets][5]
        plugin=io.github.redeye86.musicassistant

        [Containments][1][Applets][5][Configuration][General]
        serverUrl=http://ma:8095
        token=abc
        localSpeaker=true
        localSpeakerName=Arbeitszimmer\\sPC
        localSpeakerDevice=pulse
        localSpeakerDelay=250
    """)
    )
    assert widget_speaker_settings(rc) == SpeakerSettings(True, "Arbeitszimmer PC", "pulse", 250)
    rc.write_text(rc.read_text().replace("localSpeaker=true", "localSpeaker=false"))
    assert widget_speaker_settings(rc) == SpeakerSettings(False, "")
