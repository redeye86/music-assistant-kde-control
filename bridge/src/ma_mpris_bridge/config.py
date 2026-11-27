"""Configuration handling for ma-mpris-bridge.

The config lives in ``$XDG_CONFIG_HOME/ma-mpris-bridge/config.toml``.
Environment variables ``MA_SERVER_URL`` and ``MA_TOKEN`` override the file.
"""

from __future__ import annotations

import json
import os
import tomllib
from dataclasses import dataclass, field, fields
from pathlib import Path

APP_NAME = "ma-mpris-bridge"


def default_config_path() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / APP_NAME / "config.toml"


@dataclass
class Config:
    server_url: str = "http://localhost:8095"
    token: str = ""
    # Player names or ids to expose. Empty list = all players.
    players: list[str] = field(default_factory=list)
    # Player names or ids that are never exposed.
    exclude_players: list[str] = field(default_factory=list)
    # Only expose players that are playing or paused (plus a grace period after stopping).
    hide_idle: bool = True
    # Seconds an idle player stays visible after playback stopped (only with hide_idle).
    idle_timeout: int = 300
    # Hide players that are synced to (members of) another player - the group leader controls them.
    hide_group_members: bool = True

    @classmethod
    def load(cls, path: Path | None = None) -> Config:
        path = path or default_config_path()
        data: dict = {}
        if path.exists():
            with path.open("rb") as fh:
                data = tomllib.load(fh)
        known = {f.name for f in fields(cls)}
        unknown = set(data) - known
        if unknown:
            raise ValueError(f"Unknown option(s) in {path}: {', '.join(sorted(unknown))}")
        cfg = cls(**data)
        if env_url := os.environ.get("MA_SERVER_URL"):
            cfg.server_url = env_url
        if env_token := os.environ.get("MA_TOKEN"):
            cfg.token = env_token
        cfg.server_url = cfg.server_url.rstrip("/")
        return cfg

    def save(self, path: Path | None = None) -> Path:
        path = path or default_config_path()
        path.parent.mkdir(parents=True, exist_ok=True)
        lines = ["# ma-mpris-bridge configuration", ""]
        for f in fields(self):
            # json.dumps produces valid TOML for str, bool, int and list[str]
            lines.append(f"{f.name} = {json.dumps(getattr(self, f.name))}")
        # the file contains an access token: create it private
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write("\n".join(lines) + "\n")
        os.chmod(path, 0o600)
        return path
