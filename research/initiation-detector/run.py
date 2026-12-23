"""Storm initiation detector. Run `python run.py --help`, or see README.md."""
from __future__ import annotations

import argparse
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
CACHE = HERE / "cache"


def place(text: str) -> tuple[float, float]:
    from initdet.cases import TOWNS
    for name, spot in TOWNS.items():
        if text.strip().lower() in (name.lower(), name[:-3].lower()):
            return spot
    try:
        lat, lon = (float(x) for x in text.split(","))
    except ValueError:
        raise argparse.ArgumentTypeError(
            f"'{text}' isn't a place. Type latitude,longitude like 41.26,-95.94 or one of: {', '.join(TOWNS)}")
    if not (24 <= lat <= 50 and -125 <= lon <= -66):
        raise argparse.ArgumentTypeError("That's outside the lower 48 states (longitude needs a minus sign).")
    return lat, lon


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)

    a = sub.add_parser("live", help="watch a box now and print towers that are going up")
    a.add_argument("--at", type=place, required=True, help="middle of the box: 41.26,-95.94 or a test town's name")
    a.add_argument("--name", default="the middle of your box", help='what to call that spot, for example "you" or "Fargo"')
    a.add_argument("--engine", help="also ping your phone through the chase engine, for example http://127.0.0.1:8765")
    a.add_argument("--minutes", type=float, help="stop after this long (0 = one look)")

    a = sub.add_parser("date", help="replay one past day and check it against radar and lightning")
    a.add_argument("day", help="2026-07-03 (the UTC day the afternoon is in)")
    a.add_argument("--at", type=place, required=True)
    a.add_argument("--hours", default="17-24", help="UTC hours to ping in, 17-24 by default; 26-31 means 02-07 the next day")

    a = sub.add_parser("cases", help="the test in cases/PROTOCOL.md")
    a.add_argument("step", choices=["select", "fetch", "tune", "evaluate", "second-look", "report"])
    a.add_argument("--set", default="test", choices=["tune", "test", "night"])

    a = sub.add_parser("save-lightningcast", help="save the public LightningCast map file now (run every 5 min to build an archive)")
    a.add_argument("--folder", default=str(HERE / "lightningcast"))

    args = p.parse_args(argv)
    # The Windows console may not know every character.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace", line_buffering=True)
    return globals()["cmd_" + args.cmd.replace("-", "_")](args)


def cmd_live(args) -> int:
    from initdet import score
    from initdet.live import Live, now_utc, token_from_env
    scorer, settings = score.load()
    if now_utc().month not in (5, 6, 7, 8):
        print("Note: this was tuned and tested on May to August storms only. In other months, treat pings as untested.")
    token = token_from_env()
    if args.engine and not token:
        print("ENGINE_API_TOKEN isn't set, so the engine will refuse the pings. It's in the engine's .env file.")
    print(f"Watching 95 miles each way from {args.at[0]:.2f}, {args.at[1]:.2f}. The first look takes a minute or two. "
          "Press Ctrl+C to stop.")
    try:
        Live(*args.at, settings, scorer, args.name, args.engine, token).run(args.minutes)
    except KeyboardInterrupt:
        print("Stopped.")
    return 0


def cmd_date(args) -> int:
    from initdet import score, sources
    from initdet.evaluate import run_day, utc
    from initdet.replay import Day
    _, settings = score.load()
    try:
        d = datetime.strptime(args.day, "%Y-%m-%d").replace(tzinfo=timezone.utc)
        h0, h1 = (float(x) for x in args.hours.split("-"))
    except ValueError:
        print("Type the day like 2026-07-03 and the hours like 17-24.")
        return 2
    if d < datetime(2020, 10, 14, tzinfo=timezone.utc):
        print("The free radar archive starts on 2020-10-14.")
        return 2
    if not 0 < h1 - h0 <= 12 or d + timedelta(hours=h1 + 1) > datetime.now(timezone.utc):
        print("Pick up to 12 hours that ended at least an hour ago.")
        return 2
    start = d + timedelta(hours=h0)
    w = {"history": start - timedelta(minutes=30), "start": start, "end": d + timedelta(hours=h1),
         "truth_end": d + timedelta(hours=h1 + 1)}
    CACHE.mkdir(exist_ok=True)
    path = CACHE / f"date-{args.day}-{args.at[0]:.2f}-{args.at[1]:.2f}-{args.hours}.npz"
    if not path.exists():
        print("Downloading about 400 MB (only the boxed part is kept, about 20 MB). Takes around 5 minutes.")
        meta = sources.fetch_case(*args.at, w, str(path))
        for k, v in meta["missing"].items():
            if v > 0.1:
                print(f"  Careful: {v:.0%} of the {k} data is missing for this day.")
    day = Day(path)
    r = run_day(day, settings)
    from initdet import geo
    res = r["results"]["radar"]["infrared"]
    for ping, (kind, lead) in zip(r["pings"]["infrared"], res["details"]):
        mi, way = geo.miles_and_direction(ping["lat"], ping["lon"], *args.at)
        what = {"good": f"storm {lead / 60:.0f} min later" if lead else "", "false": "no storm in the next hour",
                "late": "late: a storm had already started"}[kind]
        print(f"{utc(ping['in_hand']):%H:%M}Z  tower {mi:.0f} mi {way}, top {ping['top_k'] - 273.15:.0f} C, "
              f"score {ping['score'] * 100:.0f}: {what}")
    print(f"New storms (35 dBZ at -10 C): {res['events']}. Caught ahead of time: {res['hits']}. Missed: {res['misses']}. "
          f"Pings: {res['pings']}, false: {res['false']}, late: {res['late']}. Lead times (min): {res['leads']}")
    return 0


def cmd_cases(args) -> int:
    from initdet import cases, evaluate, score, sources, tune
    chosen = [c for c in cases.load() if c["set"] == args.set] if args.step != "select" else []
    if args.step == "select":
        for c in cases.select():
            print(c["id"], c["group"])
    elif args.step == "fetch":
        CACHE.mkdir(exist_ok=True)
        for c in chosen:
            path = CACHE / f"{c['id']}.npz"
            if path.exists():
                continue
            print(c["id"])
            meta = sources.fetch_case(c["lat"], c["lon"], cases.window(c), str(path))
            for k in ("satellite", "radar"):
                if meta["missing"][k] > 0.1:
                    print(f"  {meta['missing'][k]:.0%} of the {k} data is missing: add this day to 'replaced' in "
                          "cases.json with the reason, and select again.")
    elif args.step == "tune":
        tune.save(tune.tune([CACHE / f"{c['id']}.npz" for c in cases.load() if c["set"] == "tune"]))
    elif args.step == "evaluate":
        evaluate.evaluate(chosen, CACHE, score.load()[1], HERE / "results" / args.set, args.set)
    elif args.step == "second-look":
        import json
        r = tune.second_look({c["id"]: str(CACHE / f"{c['id']}.npz") for c in cases.load()})
        (HERE / "results" / "second-look.json").write_text(json.dumps(r, indent=1) + "\n", encoding="utf-8")
    else:
        from initdet import report
        report.build(HERE / "results")
    return 0


def cmd_save_lightningcast(args) -> int:
    from initdet.live import save_lightningcast
    print("Saved", save_lightningcast(args.folder))
    return 0


if __name__ == "__main__":
    sys.exit(main())
