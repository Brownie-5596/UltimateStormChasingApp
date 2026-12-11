import pytest

from stormengine.config import ConfigError, DEFAULTS, init_files, parse_config_text, parse_env


def test_empty_config_gives_defaults():
    data, warnings = parse_config_text("")
    assert data["web"]["port"] == 8765
    assert data["sources"] == []
    assert warnings == []


def test_wrong_types_fall_back_to_defaults_with_a_warning():
    data, warnings = parse_config_text("web:\n  port: lots\npings:\n  enabled: maybe\n")
    assert data["web"]["port"] == DEFAULTS["web"]["port"]
    assert data["pings"]["enabled"] is True
    assert len(warnings) == 2


def test_unknown_keys_are_kept_and_partial_sections_merge():
    data, _ = parse_config_text("pings:\n  types:\n    lightning: {on: false}\nextra: 1\n")
    assert data["pings"]["types"]["lightning"]["on"] is False
    assert data["pings"]["types"]["local-urgent"]["on"] is True
    assert data["extra"] == 1


def test_sources_get_unique_ids_and_defaults():
    data, warnings = parse_config_text("""
sources:
  - kind: rss
    name: My Feed
    url: https://example.com/a.xml
  - kind: rss
    name: My Feed
    url: https://example.com/b.xml
  - name: no kind
""")
    ids = [s["id"] for s in data["sources"]]
    assert ids == ["my-feed", "my-feed-2"]
    assert data["sources"][0]["enabled"] is True
    assert any("no 'kind'" in w for w in warnings)


def test_broken_yaml_is_an_error_with_a_line_number():
    with pytest.raises(ConfigError) as e:
        parse_config_text("sources:\n  - kind: rss\n   url: [oops\n")
    assert "line" in str(e.value)


def test_parse_env():
    env = parse_env('# note\nA=1\nB="two words"\nexport C=3\nnot a line\n')
    assert env == {"A": "1", "B": "two words", "C": "3"}


def test_init_files_makes_random_private_topics(tmp_path):
    (tmp_path / "config.example.yaml").write_text("home: {}\n")
    (tmp_path / ".env.example").write_text("NTFY_PING_TOPIC=\nNTFY_FEED_TOPIC=\nEMAIL_USER=\n")
    done = init_files(tmp_path)
    assert (tmp_path / "config.yaml").exists()
    env = parse_env((tmp_path / ".env").read_text())
    assert len(env["NTFY_PING_TOPIC"]) > 24 and env["NTFY_PING_TOPIC"].startswith("chase-pings-")
    assert env["NTFY_FEED_TOPIC"] != env["NTFY_PING_TOPIC"]
    assert env["NTFY_POSITION_TOPIC"] and env["ENGINE_API_TOKEN"]
    assert done
    # Running again keeps the same names.
    init_files(tmp_path)
    assert parse_env((tmp_path / ".env").read_text())["NTFY_PING_TOPIC"] == env["NTFY_PING_TOPIC"]


def test_example_config_loads_cleanly():
    from pathlib import Path
    text = (Path(__file__).resolve().parent.parent / "config.example.yaml").read_text(encoding="utf-8")
    data, warnings = parse_config_text(text)
    assert warnings == []
    kinds = {s["kind"] for s in data["sources"]}
    assert {"nws", "x", "facebook", "bluesky", "email", "rss", "glm"} <= kinds


def test_example_placeholders_need_setup():
    from conftest import make_config
    from stormengine.engine import Engine
    import tempfile
    from pathlib import Path
    cfg = make_config("""
sources:
  - {kind: x, url: "https://x.com/i/lists/PUT-YOUR-LIST-NUMBER-HERE"}
  - {kind: facebook, pages: [{url: "https://www.facebook.com/PUT-PAGE-NAME-HERE"}]}
""")
    with tempfile.TemporaryDirectory() as d:
        srcs = Engine(cfg, data_dir=Path(d))._build_sources()
    assert [s.state for s in srcs] == ["needs setup", "needs setup"]


def test_yes_no_words_and_on_keys():
    data, warnings = parse_config_text("tray: no\npings:\n  types:\n    lightning: {on: off}\n")
    assert data["tray"] is False and data["pings"]["types"]["lightning"]["on"] is False and not warnings
