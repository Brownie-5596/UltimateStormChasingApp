"""Source plugins. Each module registers one or more kinds (see base.py)."""
from __future__ import annotations

import importlib
import logging

from .base import REGISTRY, SiteWarning, Source, SourceProblem, register

log = logging.getLogger("engine.sources")

SOURCE_MODULES = ["x_web", "facebook_web", "bluesky", "email_imap", "rss", "nws_alerts", "trusted", "glm_lightning", "x_api",
                  "plows", "nws_graphics"]


def load_plugins() -> dict[str, type[Source]]:
    for name in SOURCE_MODULES:
        try:
            importlib.import_module(f"{__name__}.{name}")
        except ImportError as e:  # an optional library is missing; that kind just isn't available
            log.warning("Source kind '%s' isn't available: %s", name, e)
    return REGISTRY


__all__ = ["REGISTRY", "SiteWarning", "Source", "SourceProblem", "register", "load_plugins"]
