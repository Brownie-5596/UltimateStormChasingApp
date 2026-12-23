import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

FIXTURES = Path(__file__).resolve().parent / "fixtures"


@pytest.fixture(scope="session")
def gaz():
    from stormengine.geocode import Gazetteer
    return Gazetteer()


def make_config(yaml_text: str = "", env: dict | None = None):
    from stormengine.config import Config, ENV_DEFAULTS, parse_config_text
    data, warnings = parse_config_text(yaml_text)
    e = dict(ENV_DEFAULTS)
    e.update(env or {})
    return Config(data=data, env=e, warnings=warnings)


class FakeNtfy:
    """Stands in for ntfy.sh: remembers what was published."""

    def __init__(self):
        self.sent = []
        self.last_error = None

    async def publish(self, topic, message, *, title=None, priority=3, tags=None, click=None, attach=None):
        self.sent.append({"topic": topic, "message": message, "title": title, "priority": priority,
                          "tags": tags, "click": click, "attach": attach})
        return True

    async def poll(self, topic, since):
        return []

    async def messages_remaining(self):
        return None
