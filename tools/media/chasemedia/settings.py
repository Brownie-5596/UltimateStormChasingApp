"""Settings: a TOML file merged onto built-in defaults.

Unknown keys are ignored and values of the wrong type fall back to the default, so an old or
hand-edited settings file never stops a tool from running.
"""

from __future__ import annotations

import copy
import os
import sys
import tomllib
from pathlib import Path
from typing import Any

TOOLS_DIR = Path(__file__).resolve().parent.parent

DEFAULTS: dict[str, Any] = {
    "timezone": "America/Chicago",
    "programs": {"ffmpeg": "", "ffprobe": "", "exiftool": "", "hwaccel": ""},
    "flashes": {
        "sensitivity": "normal",
        "max_flash_seconds": 1.5,
        "max_stills": 40,
        "contact_sheet_count": 10,
        "keep_cars": False,
    },
    "sprites": {"sensitivity": "normal", "top_fraction": 1.0, "max_stills": 40},
    "audio": {
        "loud_db": 12.0,
        "thunder_db": 10.0,
        "hail_hits_per_second": 2.5,
        "hail_min_seconds": 2.0,
    },
    "cameras": {
        "iphone": {"match": ["iPhone"], "offset_seconds": 0.0, "clock": "utc"},
        "insta360": {
            "match": ["Insta360", ".insv", "VID_", "LRV_", "X5"],
            "offset_seconds": 0.0,
            "clock": "utc",
        },
        "a57": {"match": ["SLT-A57", "A57", ".ARW"], "offset_seconds": 0.0, "clock": "local"},
    },
    "geotag": {
        "max_gap_minutes": 30.0,
        "max_outside_minutes": 5.0,
        "sidecars": True,
        "keep_backups": True,
    },
    "casekit": {
        "library": "~/Documents/Chase Case Library",
        "pad_hours": 1.0,
        "radars": 2,
        "radar_max_km": 230.0,
        "sounding_sites": 3,
        "sounding_max_km": 450.0,
        "models": ["rap", "hrrr"],
        "reports_km": 80.0,
        "nexrad_bucket": "unidata-nexrad-level2",
    },
}

CAMERA_DEFAULT = {"match": [], "offset_seconds": 0.0, "clock": "utc", "timezone": ""}


def _same_kind(default: Any, value: Any) -> bool:
    if isinstance(default, bool):
        return isinstance(value, bool)
    if isinstance(default, (int, float)):
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    return isinstance(value, type(default))


def _merge(defaults: dict, user: dict, path: str, warnings: list[str]) -> dict:
    out = copy.deepcopy(defaults)
    for key, value in user.items():
        where = f"{path}{key}"
        if key not in defaults:
            continue
        default = defaults[key]
        if isinstance(default, dict):
            if isinstance(value, dict):
                out[key] = _merge(default, value, where + ".", warnings)
            else:
                warnings.append(f"settings: '{where}' should be a section; using the default")
        elif _same_kind(default, value):
            out[key] = float(value) if isinstance(default, float) else value
        else:
            warnings.append(f"settings: '{where}' has the wrong type; using the default")
    return out


def _merge_cameras(user: Any, warnings: list[str]) -> dict:
    if not isinstance(user, dict):
        return copy.deepcopy(DEFAULTS["cameras"])
    cams: dict[str, dict] = {}
    for name, cam in user.items():
        if not isinstance(cam, dict):
            warnings.append(f"settings: camera '{name}' should be a section; skipped")
            continue
        base = copy.deepcopy(DEFAULTS["cameras"].get(name, CAMERA_DEFAULT))
        base.setdefault("timezone", "")
        cams[name] = _merge({**CAMERA_DEFAULT, **base}, cam, f"cameras.{name}.", warnings)
    return cams


def default_settings_path() -> Path:
    env = os.environ.get("CHASEMEDIA_SETTINGS")
    if env:
        return Path(env)
    return TOOLS_DIR / "settings.toml"


def load_settings(path: str | os.PathLike | None = None, quiet: bool = False) -> dict:
    """Load settings from ``path`` (or the default location), merged onto the defaults."""
    p = Path(path) if path else default_settings_path()
    user: dict = {}
    warnings: list[str] = []
    if p.is_file():
        try:
            with open(p, "rb") as f:
                user = tomllib.load(f)
        except (tomllib.TOMLDecodeError, OSError) as e:
            warnings.append(f"settings: could not read {p} ({e}); using defaults")
    settings = _merge(DEFAULTS, user, "", warnings)
    settings["cameras"] = _merge_cameras(user.get("cameras", DEFAULTS["cameras"]), warnings)
    if not quiet:
        for w in warnings:
            print(w, file=sys.stderr)
    return settings
