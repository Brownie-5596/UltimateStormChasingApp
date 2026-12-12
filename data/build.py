#!/usr/bin/env python3
"""The data factory's command line. Run from the repository root or from data/.

  python data/build.py list
  python data/build.py build roads --state ND [--state NE] [--out data/out] [--work data/work] [--set osm=/x.osm.pbf]
  python data/build.py manifest roads --dir data/out/roads [--merge-published]
  python data/build.py publish roads --dir data/out/roads          # needs `gh` logged in with write access

`build` writes the files and a partial manifest per state (manifest-<st>.json); `manifest` merges them (and the
published manifest, so states not rebuilt are kept); `publish` uploads the files, then manifest.json, to the
GitHub release `layers-<package>`.
"""
from __future__ import annotations

import argparse
import importlib
import json
import logging
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from factory import manifest as mf  # noqa: E402
from factory import release, states  # noqa: E402
from factory.pipeline import BuildContext  # noqa: E402

log = logging.getLogger("factory")


def pipelines() -> list[str]:
    return sorted(p.name for p in (HERE / "pipelines").iterdir() if (p / "pipeline.py").exists())


def load(name: str):
    if name not in pipelines():
        raise SystemExit(f"No pipeline {name!r}. Pipelines: {', '.join(pipelines())}")
    return importlib.import_module(f"pipelines.{name}.pipeline")


def cmd_build(a) -> None:
    mod = load(a.pipeline)
    version = a.data_version or datetime.now(timezone.utc).strftime("%Y-%m-%d")
    opts = dict(kv.split("=", 1) for kv in a.set)
    out = Path(a.out) / mod.PACKAGE
    out.mkdir(parents=True, exist_ok=True)
    for code in a.state:
        st = states.get(code)
        started = time.time()
        ctx = BuildContext(state=st, work=Path(a.work) / mod.PACKAGE / st.key, out=out, data_version=version, options=opts)
        ctx.work.mkdir(parents=True, exist_ok=True)
        log.info("=== %s %s ===", mod.PACKAGE, st.code)
        outputs = mod.build(ctx)
        entries = [mf.entry_for(o.path, st.code, title=o.title, kind=o.kind, minzoom=o.minzoom, maxzoom=o.maxzoom,
                                bounds=o.bounds, version=version, layers=o.layers, notes=o.notes) for o in outputs]
        part = {"package": mod.PACKAGE, "title": mod.TITLE, "dataVersion": version,
                "files": [e.to_json() for e in entries]}
        (out / f"manifest-{st.key}.json").write_text(json.dumps(part, indent=1))
        log.info("=== %s %s done in %.0f s: %s ===", mod.PACKAGE, st.code, time.time() - started,
                 ", ".join(f"{e.name} {e.bytes / 1e6:.1f} MB" for e in entries))


def cmd_manifest(a) -> None:
    mod = load(a.pipeline)
    d = Path(a.dir)
    parts = sorted(d.glob("manifest-*.json"))
    if not parts:
        raise SystemExit(f"No manifest-<state>.json in {d}: run build first")
    files, version = [], None
    for p in parts:
        part = json.loads(p.read_text())
        version = max(version or "", part["dataVersion"])
        for f in part["files"]:
            files.append(mf.FileEntry(**{k: f.get(k) for k in mf.FileEntry.__dataclass_fields__ if k in f}))
    existing = release.current_manifest(mod.PACKAGE) if a.merge_published else None
    m = mf.merge(existing, mod.PACKAGE, mod.TITLE, files, data_version=version or "")
    problems = mf.validate(m)
    if problems:
        raise SystemExit("Manifest problems:\n  " + "\n  ".join(problems))
    mf.write(m, d / "manifest.json")
    log.info("manifest.json: %d files (%s)", len(m["files"]), ", ".join(f["name"] for f in m["files"]))


def cmd_publish(a) -> None:
    mod = load(a.pipeline)
    d = Path(a.dir)
    m = json.loads((d / "manifest.json").read_text())
    problems = mf.validate(m)
    if problems:
        raise SystemExit("Manifest problems:\n  " + "\n  ".join(problems))
    local = [d / f["name"] for f in m["files"] if (d / f["name"]).exists()]
    notes = (f"Offline map layers for the Ultimate Chase app: {mod.TITLE}. Built by the data factory "
             f"(data/pipelines/{a.pipeline}). The app's download manager reads manifest.json. "
             f"Data: OpenStreetMap contributors (ODbL) and public U.S. federal and state sources.")
    release.ensure_release(mod.PACKAGE, mod.TITLE, notes)
    release.upload(mod.PACKAGE, local)
    release.upload(mod.PACKAGE, [d / "manifest.json"])
    log.info("Published %d files + manifest.json to %s", len(local), release.tag(mod.PACKAGE))


def main(argv: list[str] | None = None) -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s", datefmt="%H:%M:%S")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("list").set_defaults(fn=lambda a: print("\n".join(pipelines())))
    b = sub.add_parser("build")
    b.add_argument("pipeline")
    b.add_argument("--state", action="append", required=True)
    b.add_argument("--out", default=str(HERE / "out"))
    b.add_argument("--work", default=str(HERE / "work"))
    b.add_argument("--data-version")
    b.add_argument("--set", action="append", default=[], help="pipeline option key=value")
    b.set_defaults(fn=cmd_build)
    m = sub.add_parser("manifest")
    m.add_argument("pipeline")
    m.add_argument("--dir", required=True)
    m.add_argument("--merge-published", action="store_true", help="keep states from the published manifest")
    m.set_defaults(fn=cmd_manifest)
    u = sub.add_parser("publish")
    u.add_argument("pipeline")
    u.add_argument("--dir", required=True)
    u.set_defaults(fn=cmd_publish)
    a = p.parse_args(argv)
    a.fn(a)


if __name__ == "__main__":
    main()
