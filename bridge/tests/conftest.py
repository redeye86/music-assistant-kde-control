from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

SESSION_CONF = """<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:dir={dir}</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
"""


@pytest.fixture
def session_bus(monkeypatch: pytest.MonkeyPatch):
    """Start a private D-Bus session bus and point DBUS_SESSION_BUS_ADDRESS at it."""
    daemon = os.environ.get("DBUS_DAEMON") or shutil.which("dbus-daemon")
    if not daemon:
        pytest.skip("dbus-daemon not available")
    # unix socket paths are limited to ~108 chars: keep the directory short
    sock_dir = tempfile.mkdtemp(prefix="mab", dir=os.environ.get("MAB_SOCKET_DIR", "/tmp"))
    conf = Path(sock_dir) / "session.conf"
    conf.write_text(SESSION_CONF.format(dir=sock_dir))
    proc = subprocess.Popen(
        [daemon, f"--config-file={conf}", "--print-address=1", "--nofork"],
        stdout=subprocess.PIPE,
        text=True,
    )
    assert proc.stdout is not None
    address = proc.stdout.readline().strip()
    if not address:
        proc.kill()
        pytest.skip("dbus-daemon failed to start")
    monkeypatch.setenv("DBUS_SESSION_BUS_ADDRESS", address)
    yield address
    proc.terminate()
    proc.wait(5)
    shutil.rmtree(sock_dir, ignore_errors=True)
