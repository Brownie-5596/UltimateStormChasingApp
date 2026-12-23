"""Settings: config.yaml (what to watch, how often) + .env (secrets and topic names). Both are git-ignored.

Loading never fails on a missing or wrong field: the file is merged onto DEFAULTS (like the app's SettingsIO), and a
value of the wrong type falls back to the default with a warning. Only broken YAML is an error.
"""
from __future__ import annotations

import copy
import os
import re
import secrets
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

from .util import ENGINE_DIR

CONFIG_FILE = ENGINE_DIR / "config.yaml"
EXAMPLE_CONFIG_FILE = ENGINE_DIR / "config.example.yaml"
ENV_FILE = ENGINE_DIR / ".env"
EXAMPLE_ENV_FILE = ENGINE_DIR / ".env.example"

DEFAULTS: dict[str, Any] = {
    "engine": {"log_level": "INFO"},
    "home": {
        # States the place finder prefers when a town name exists in several states.
        "states": ["ND", "SD", "NE", "MN", "IA", "KS"],
        # Towns used for "near home" checks when the app hasn't sent a position (winter alerts, warnings).
        "places": [],
        "near_home_miles": 40,
    },
    "chasing": {
        # The app's position counts as "chasing" for this long after it was sent.
        "position_max_age_minutes": 30,
        # Watch a source with an area only when you're within this many miles of it.
        "watch_radius_miles": 150,
        # Also read positions from the ntfy topic. Off: the app sends them straight to this PC instead.
        "position_via_ntfy": False,
    },
    # The confirmed source lists in engine/sources (sheriffs, emergency management, DOTs…).
    "trusted_sources": {
        "states": ["ND", "SD", "NE", "MN", "IA", "KS"],
        "near_miles": 45,                  # watch listed sources this close to you, in any direction…
        "ahead_miles": 100,                # …and this far ahead, the way you're heading
        "storm_day": True,                 # watch official ones the evening before a storm day (SPC Slight+, winter alerts)
        "home_radius_miles": 150,          # storm days count within this distance of your home places or you
        "max_facebook_pages": 12,          # at most this many listed Facebook pages are watched at once
    },
    "web": {"host": "127.0.0.1", "port": 8765, "open_browser": True},
    "tray": True,
    "publish": {
        "file": True,                      # data/feeds/<feed>.json (served at /feeds/<feed>.json)
        "folder": "",                      # optional extra folder to copy the feed files to
        "ntfy_feed": True,                 # also send new items to the feed topic (NTFY_FEED_TOPIC)
        "keep_hours": 24,
        "max_items": 300,
        "min_seconds_between_ntfy": 60,
        "status_every_minutes": 60,
    },
    "ntfy": {
        "daily_budget": 220,               # ntfy.sh allows 250 messages a day per internet address (no account)
        "reserve_for_pings": 40,           # feed messages stop before eating into this
    },
    "pings": {
        "enabled": True,
        "quiet_hours": {"start": "", "end": "", "let_through_priority": 5},
        "daily_limit": 60,
        "max_age_minutes": 60,             # never ping about posts older than this
        "types": {
            "local-urgent": {"on": True, "near_miles": 30},
            "local-damage": {"on": False, "near_miles": 15},
            # Reports found through the source lists: all off until you turn them on.
            "trusted-urgent": {"on": False, "near_miles": 30},
            "trusted-damage": {"on": False, "near_miles": 30},
            "road-closed": {"on": False, "near_miles": 30},
            "nws-winter": {"on": True},
            "nws-warning": {"on": False},
            "nws-graphics": {"on": True},
            "first-storm": {"on": True},
            "lightning": {"on": True},
            "module": {"on": True},
            "engine-health": {"on": True},
            "test": {"on": True},
        },
    },
    "urgency": {
        "top": ["trapped", "entrap*", "injur*", "collaps*", "rollover", "rolled over", "power lines down",
                "power line down", "lines down", "wires down", "tornado on the ground", "tornado touchdown",
                "confirmed tornado", "fatal*", "pinned", "cpr"],
        "high": ["trees down", "tree down", "tree on", "limbs down", "hail", "flood*", "water over the road",
                 "road closed", "roof", "damage*", "funnel", "wall cloud", "blown over", "jackknif*", "in the ditch",
                 "in a ditch", "stranded", "stuck", "whiteout", "zero visibility", "no travel", "power out*",
                 "outage*", "spotters", "sirens"],
        "weather": ["storm*", "tornad*", "wind*", "gust*", "rain", "snow*", "blizzard", "ice", "icy", "visibility",
                    "lightning", "thunder*", "warning", "watch", "shelter", "debris", "drift*", "slippery"],
        "negations": ["no", "not", "non", "without", "zero", "minor"],
    },
    "dedupe": {"window_minutes": 30, "distance_miles": 6, "similarity": 0.5},
    "browser": {
        "channel": "chrome",               # use installed Google Chrome; falls back to Playwright's Chromium
        "headless": False,
        "profile_dir": ".profile",
        "min_seconds_between_loads": 75,   # across every X and Facebook page
        "idle_close_minutes": 20,
        "pause_hours_on_warning": 2,
        "active_hours": {"start": "", "end": ""},
    },
    "sources": [],
}

# Sources every setup gets, also with a config.yaml from before they existed. An entry with `enabled: false` turns one off.
STANDARD_SOURCES = [{"kind": "plows", "name": "Plow recorder"}, {"kind": "nws_graphics", "name": "NWS graphics"}]

SOURCE_DEFAULTS: dict[str, Any] = {
    "enabled": True,
    "name": "",
    "every_minutes": None,      # each kind has its own default
    "active_when": None,        # always | chasing | chasing_or_warnings (kind default)
    "area": {},
    "include_keywords": [],
    "exclude_keywords": [],
}

ENV_DEFAULTS: dict[str, str] = {
    "NTFY_SERVER": "https://ntfy.sh",
    "NTFY_PING_TOPIC": "",
    "NTFY_FEED_TOPIC": "",
    "NTFY_POSITION_TOPIC": "",
    "NTFY_TOKEN": "",
    "NWS_CONTACT": "",
    "EMAIL_IMAP_HOST": "imap.gmail.com",
    "EMAIL_IMAP_PORT": "993",
    "EMAIL_USER": "",
    "EMAIL_PASSWORD": "",
    "X_BEARER_TOKEN": "",
    "ENGINE_API_TOKEN": "",
    "ENGINE_APP_KEY": "",
    "ENGINE_WEB_PASSWORD": "",
}


@dataclass
class Config:
    data: dict[str, Any]
    env: dict[str, str]
    warnings: list[str] = field(default_factory=list)
    path: Path = CONFIG_FILE

    def get(self, *keys: str, default: Any = None) -> Any:
        cur: Any = self.data
        for k in keys:
            if not isinstance(cur, dict) or k not in cur:
                return default
            cur = cur[k]
        return cur

    @property
    def sources(self) -> list[dict[str, Any]]:
        return self.data.get("sources", [])

    def secret(self, name: str) -> str:
        return (self.env.get(name) or "").strip()


def merge(defaults: Any, value: Any, path: str, warnings: list[str]) -> Any:
    """Lenient merge: keep defaults for missing keys; fall back to the default on a type mismatch."""
    if value is None:
        return copy.deepcopy(defaults)
    if isinstance(defaults, dict):
        if not isinstance(value, dict):
            warnings.append(f"'{path}' should be a section; using the default.")
            return copy.deepcopy(defaults)
        out = copy.deepcopy(defaults)
        for k, v in value.items():
            out[k] = merge(defaults[k], v, f"{path}.{k}" if path else str(k), warnings) if k in defaults else v
        return out
    if isinstance(defaults, bool):
        if isinstance(value, bool):
            return value
        if isinstance(value, str) and value.strip().lower() in ("yes", "on", "no", "off"):
            return value.strip().lower() in ("yes", "on")
        warnings.append(f"'{path}' should be true or false; using {defaults}.")
        return defaults
    if isinstance(defaults, (int, float)):
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            return value
        warnings.append(f"'{path}' should be a number; using {defaults}.")
        return defaults
    if isinstance(defaults, str):
        if isinstance(value, (str, int, float)) and not isinstance(value, bool):
            return str(value)
        warnings.append(f"'{path}' should be text; using the default.")
        return defaults
    if isinstance(defaults, list):
        if isinstance(value, list):
            return value
        warnings.append(f"'{path}' should be a list; using the default.")
        return copy.deepcopy(defaults)
    return value


_ID = re.compile(r"[^a-z0-9]+")


def normalize_sources(raw: Any, warnings: list[str]) -> list[dict[str, Any]]:
    if raw in (None, ""):
        return []
    if not isinstance(raw, list):
        warnings.append("'sources' should be a list; no sources loaded.")
        return []
    out: list[dict[str, Any]] = []
    seen: set[str] = set()
    for i, s in enumerate(raw, 1):
        if not isinstance(s, dict) or not s.get("kind"):
            warnings.append(f"Source #{i} has no 'kind'; skipped.")
            continue
        src = copy.deepcopy(SOURCE_DEFAULTS)
        src.update(s)
        src["kind"] = str(src["kind"]).strip().lower()
        if not isinstance(src.get("area"), dict):
            warnings.append(f"Source #{i}: 'area' should be a section; ignored.")
            src["area"] = {}
        for key in ("include_keywords", "exclude_keywords"):
            if not isinstance(src.get(key), list):
                src[key] = [str(src[key])] if src.get(key) else []
        base = str(src.get("id") or src.get("name") or src["kind"])
        sid = _ID.sub("-", base.lower()).strip("-") or src["kind"]
        n, unique = 2, sid
        while unique in seen:
            unique = f"{sid}-{n}"
            n += 1
        seen.add(unique)
        src["id"] = unique
        if not src.get("name"):
            src["name"] = base
        out.append(src)
    return out


def parse_env(text: str) -> dict[str, str]:
    env: dict[str, str] = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip().removeprefix("export ").strip()
        v = v.strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
            v = v[1:-1]
        env[k] = v
    return env


def load_env(path: Path = ENV_FILE) -> dict[str, str]:
    env = dict(ENV_DEFAULTS)
    try:
        env.update({k: v for k, v in parse_env(path.read_text(encoding="utf-8")).items()})
    except OSError:
        pass
    for k in ENV_DEFAULTS:  # real environment variables win (handy on a Linux server)
        if os.environ.get(k):
            env[k] = os.environ[k]
    return env


class _Loader(yaml.SafeLoader):
    """YAML where only true/false are yes-or-no values, so `on:` and `no:` stay words ({on: true} works)."""


_Loader.yaml_implicit_resolvers = {
    k: [(tag, rx) for tag, rx in v if tag != "tag:yaml.org,2002:bool"]
    for k, v in yaml.SafeLoader.yaml_implicit_resolvers.items()
}
_Loader.add_implicit_resolver("tag:yaml.org,2002:bool", re.compile(r"^(?:true|True|TRUE|false|False|FALSE)$"),
                              list("tTfF"))


class ConfigError(Exception):
    """The YAML itself is broken (the message says where)."""


def parse_config_text(text: str) -> tuple[dict[str, Any], list[str]]:
    try:
        raw = yaml.load(text, Loader=_Loader) if text.strip() else {}
    except yaml.YAMLError as e:
        mark = getattr(e, "problem_mark", None)
        where = f" (line {mark.line + 1}, column {mark.column + 1})" if mark else ""
        raise ConfigError(f"config.yaml isn't valid{where}: {getattr(e, 'problem', e)}") from e
    if raw is None:
        raw = {}
    if not isinstance(raw, dict):
        raise ConfigError("config.yaml should start with sections like 'home:' and 'sources:'.")
    warnings: list[str] = []
    sources_raw = raw.pop("sources", None)
    data = merge({k: v for k, v in DEFAULTS.items() if k != "sources"}, raw, "", warnings)
    data["sources"] = normalize_sources(sources_raw, warnings)
    return data, warnings


def load_config(path: Path = CONFIG_FILE, env_path: Path = ENV_FILE) -> Config:
    text = ""
    warnings: list[str] = []
    if path.exists():
        text = path.read_text(encoding="utf-8")
    elif EXAMPLE_CONFIG_FILE.exists() and path == CONFIG_FILE:
        warnings.append("config.yaml not found; using config.example.yaml. Run setup to make your own copy.")
        text = EXAMPLE_CONFIG_FILE.read_text(encoding="utf-8")
    data, w = parse_config_text(text)
    kinds = {s["kind"] for s in data["sources"]}
    data["sources"] += normalize_sources([s for s in STANDARD_SOURCES if s["kind"] not in kinds], w)
    return Config(data=data, env=load_env(env_path), warnings=warnings + w, path=path)


def random_topic(prefix: str) -> str:
    """A long random ntfy topic name. Anyone who knows it can read it, so it must be unguessable."""
    return f"{prefix}-{secrets.token_urlsafe(18).replace('_', 'x').replace('-', 'y')}"


def app_key() -> str:
    """The app's key: 20 letters and digits in groups of 4 (about 98 bits), without look-alikes, so it can be typed."""
    alphabet = "abcdefghjkmnpqrstuvwxyz23456789"
    return "-".join("".join(secrets.choice(alphabet) for _ in range(4)) for _ in range(5))


def init_files(engine_dir: Path = ENGINE_DIR) -> list[str]:
    """Creates config.yaml and .env from the examples if missing, and fills empty ntfy topics with random names."""
    done: list[str] = []
    cfg, cfg_example = engine_dir / "config.yaml", engine_dir / "config.example.yaml"
    if not cfg.exists() and cfg_example.exists():
        cfg.write_text(cfg_example.read_text(encoding="utf-8"), encoding="utf-8")
        done.append("Made config.yaml (edit it, or use the engine's web page).")
    env, env_example = engine_dir / ".env", engine_dir / ".env.example"
    if not env.exists():
        env.write_text(env_example.read_text(encoding="utf-8") if env_example.exists() else "", encoding="utf-8")
        done.append("Made .env (your private settings and passwords).")
    text = env.read_text(encoding="utf-8")
    values = parse_env(text)
    for key, prefix in (("NTFY_PING_TOPIC", "chase-pings"), ("NTFY_FEED_TOPIC", "chase-feed"),
                        ("NTFY_POSITION_TOPIC", "chase-pos"), ("ENGINE_API_TOKEN", "key"), ("ENGINE_APP_KEY", "")):
        if values.get(key):
            continue
        value = random_topic(prefix) if prefix else app_key()
        if re.search(rf"(?m)^\s*{key}\s*=.*$", text):
            text = re.sub(rf"(?m)^\s*{key}\s*=.*$", f"{key}={value}", text)
        else:
            text = text.rstrip("\n") + f"\n{key}={value}\n"
        done.append(f"Picked a random {key}.")
    env.write_text(text, encoding="utf-8")
    return done
