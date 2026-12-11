"""Chase-day case kit: everything needed to study a chase day later, in one dated folder.

From a chase export (GPX track) it works out the time window and area, then downloads:
- radar/<SITE>/   Level II radar volumes for the nearest radars over the chase window, from the free
                  NOAA/Unidata archive on AWS. GR2Analyst opens these (File > Open Files, or point
                  its archive folder here).
- soundings/observed/  weather balloon soundings near the track (00Z and 12Z, plus 18Z and 06Z
                  specials when they exist) from the Iowa Environmental Mesonet, as CSV and as
                  SHARPpy/SounderPy text.
- soundings/model/     BUFKIT model soundings (RAP and HRRR by default) for nearby sites from the Iowa
                  State archive. Open in BUFKIT or SHARPpy.
- reports/        SPC storm reports for the convective day(s) and NWS local storm reports, plus a
                  "near my track" list of each.
- track/          a copy of the chase export.
- README.txt and case.json describing the case.
All sources are free and need no key.
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import shutil
import time
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import quote

from .chase import Point, Track, distance_km, fmt_local, parse_time, read_export, zone
from .common import open_folder, pick_files, pick_folder, say
from .markers import write_csv

DATA = Path(__file__).resolve().parent / "data"
UA = "chasemedia-casekit/1.0 (personal storm case library)"
IEM = "https://mesonet.agron.iastate.edu"
MTARCHIVE = "https://mtarchive.geol.iastate.edu"
SPC = "https://www.spc.noaa.gov/climo/reports"


@dataclass
class Site:
    id: str
    name: str
    lat: float
    lon: float
    km: float = 0.0
    state: str = ""


def load_sites(name: str) -> list[Site]:
    with open(DATA / name, newline="", encoding="utf-8") as f:
        return [Site(r["id"], r["name"], float(r["lat"]), float(r["lon"]), state=r.get("state", ""))
                for r in csv.DictReader(f)]


def _sample(points: list[Point], n: int = 400) -> list[Point]:
    if len(points) <= n:
        return points
    step = len(points) / n
    return [points[int(i * step)] for i in range(n)] + [points[-1]]


def min_distance(points: list[Point], lat: float, lon: float) -> float:
    return min(distance_km(p.lat, p.lon, lat, lon) for p in points) if points else float("inf")


def nearest_sites(points: list[Point], sites: list[Site], max_km: float, count: int) -> list[Site]:
    pts = _sample(points)
    out = []
    for s in sites:
        d = min_distance(pts, s.lat, s.lon)
        if d <= max_km:
            out.append(Site(s.id, s.name, s.lat, s.lon, round(d, 1), s.state))
    out.sort(key=lambda s: s.km)
    return out[:count]


# --------------------------------------------------------------------------------------------
# Network (one small class so tests can swap it out)
# --------------------------------------------------------------------------------------------


class Fetcher:
    def __init__(self) -> None:
        import requests

        self.s = requests.Session()
        self.s.headers["User-Agent"] = UA

    def text(self, url: str, timeout: float = 60) -> str | None:
        """GET a page; None if it doesn't exist (404). Retries other failures a few times."""
        import requests

        for attempt in range(4):
            try:
                r = self.s.get(url, timeout=timeout)
                if r.status_code == 404:
                    return None
                r.raise_for_status()
                return r.text
            except requests.RequestException as e:
                if attempt == 3:
                    say(f"    could not get {url}: {e}")
                    return None
                time.sleep(2 ** attempt)
        return None

    def download(self, url: str, dest: Path, size: int | None = None) -> bool:
        import requests

        if dest.is_file() and (size is None or dest.stat().st_size == size):
            return True
        tmp = dest.with_name(dest.name + ".part")
        for attempt in range(4):
            try:
                with self.s.get(url, stream=True, timeout=120) as r:
                    if r.status_code == 404:
                        return False
                    r.raise_for_status()
                    with open(tmp, "wb") as f:
                        for chunk in r.iter_content(1 << 20):
                            f.write(chunk)
                tmp.replace(dest)
                return True
            except (requests.RequestException, OSError) as e:
                if attempt == 3:
                    say(f"    download failed {url}: {e}")
                    return False
                time.sleep(2 ** attempt)
        return False


# --------------------------------------------------------------------------------------------
# Radar (Level II on AWS)
# --------------------------------------------------------------------------------------------

_L2_RE = re.compile(r"([A-Z]{4})(\d{8})_(\d{6})")


@dataclass
class RadarFile:
    key: str
    size: int
    time: datetime

    @property
    def name(self) -> str:
        return self.key.rsplit("/", 1)[-1]


def parse_s3_listing(xml_text: str) -> tuple[list[tuple[str, int]], str | None]:
    root = ET.fromstring(xml_text)
    ns = ""
    if root.tag.startswith("{"):
        ns = root.tag.split("}")[0] + "}"
    items = []
    for c in root.findall(f"{ns}Contents"):
        key = c.findtext(f"{ns}Key") or ""
        size = int(c.findtext(f"{ns}Size") or 0)
        items.append((key, size))
    token = root.findtext(f"{ns}NextContinuationToken")
    truncated = (root.findtext(f"{ns}IsTruncated") or "").lower() == "true"
    return items, token if truncated else None


def list_radar(fetch: Fetcher, bucket: str, site: str, start: datetime, end: datetime) -> list[RadarFile]:
    files: list[RadarFile] = []
    day = start.astimezone(timezone.utc).date() - timedelta(days=1 if start.astimezone(timezone.utc).hour < 1 else 0)
    last_day = end.astimezone(timezone.utc).date()
    while day <= last_day:
        prefix = f"{day:%Y/%m/%d}/{site}/"
        token = None
        while True:
            url = f"https://{bucket}.s3.amazonaws.com/?list-type=2&prefix={quote(prefix)}"
            if token:
                url += f"&continuation-token={quote(token)}"
            text = fetch.text(url)
            if not text:
                break
            items, token = parse_s3_listing(text)
            for key, size in items:
                m = _L2_RE.search(key.rsplit("/", 1)[-1])
                if not m or key.endswith("_MDM") or key.endswith(".md5"):
                    continue
                t = datetime.strptime(m[2] + m[3], "%Y%m%d%H%M%S").replace(tzinfo=timezone.utc)
                files.append(RadarFile(key, size, t))
            if not token:
                break
        day += timedelta(days=1)
    files.sort(key=lambda f: f.time)
    inside = [f for f in files if start <= f.time <= end]
    before = [f for f in files if f.time < start]
    return ([before[-1]] if before else []) + inside


# --------------------------------------------------------------------------------------------
# Soundings
# --------------------------------------------------------------------------------------------


def sounding_times(start: datetime, end: datetime) -> list[datetime]:
    """00/06/12/18Z times from 12 h before the window to 6 h after it."""
    t = (start - timedelta(hours=12)).astimezone(timezone.utc).replace(minute=0, second=0, microsecond=0)
    t -= timedelta(hours=t.hour % 6)
    out = []
    while t <= end + timedelta(hours=6):
        if t >= start - timedelta(hours=12):
            out.append(t)
        t += timedelta(hours=6)
    return out


def sharppy_text(station: str, valid: datetime, profile: list[dict]) -> str:
    lines = ["%TITLE%", f" {station}   {valid:%y%m%d/%H%M}", "", "   LEVEL       HGHT       TEMP       DWPT       WDIR       WSPD",
             "-------------------------------------------------------------------", "%RAW%"]
    for lv in profile:
        vals = [lv.get(k) for k in ("pres", "hght", "tmpc", "dwpc", "drct", "sknt")]
        if vals[0] is None:
            continue
        lines.append(", ".join(f"{v:10.2f}" if isinstance(v, (int, float)) else f"{-9999.0:10.2f}" for v in vals))
    lines.append("%END%")
    return "\n".join(lines) + "\n"


def get_observed(fetch: Fetcher, sites: list[Site], times: list[datetime], dest: Path) -> list[str]:
    saved = []
    for s in sites:
        for t in times:
            url = f"{IEM}/json/raob.py?ts={t:%Y%m%d%H%M}&station={s.id}"
            text = fetch.text(url)
            if not text:
                continue
            try:
                profiles = json.loads(text).get("profiles", [])
            except json.JSONDecodeError:
                continue
            for prof in profiles:
                levels = [lv for lv in prof.get("profile", []) if lv.get("pres") is not None]
                if len(levels) < 5:
                    continue
                base = dest / f"{s.id}_{t:%Y-%m-%d_%H}Z"
                write_csv(base.with_suffix(".csv"), levels, ["pres", "hght", "tmpc", "dwpc", "drct", "sknt"])
                base.with_suffix(".txt").write_text(sharppy_text(s.id, t, levels), encoding="utf-8")
                saved.append(base.name)
                break
    return saved


def model_runs(model: str, start: datetime) -> list[datetime]:
    """The 12Z run on the chase day plus the last run before the chase window starts."""
    s = start.astimezone(timezone.utc)
    step = 1 if model in ("rap", "hrrr") else 6
    runs = {s.replace(hour=12, minute=0, second=0, microsecond=0)}
    before = (s - timedelta(hours=1)).replace(minute=0, second=0, microsecond=0)
    before -= timedelta(hours=before.hour % step)
    runs.add(before)
    return sorted(r for r in runs if r <= s + timedelta(hours=1)) or [before]


def bufkit_candidates(fetch: Fetcher, points: list[Point], raob: list[Site], radars: list[Site], max_km: float) -> list[Site]:
    """Sites that may have BUFKIT soundings, nearest first.

    BUFKIT files are named after upper-air sites (oax) and airports (koma). Airport positions come
    from the Iowa Environmental Mesonet's station lists for the states around the track.
    """
    cands = [Site(s.id[1:].lower(), s.name, s.lat, s.lon) for s in raob]  # KOAX -> oax
    cands += [Site(s.id.lower(), s.name, s.lat, s.lon) for s in radars]  # KFSD -> kfsd
    states = sorted({r.state for r in nearest_sites(points, radars, max_km, 50) if r.state})
    for st in states:
        text = fetch.text(f"{IEM}/geojson/network.py?network={st}_ASOS")
        if not text:
            continue
        try:
            feats = json.loads(text).get("features", [])
        except json.JSONDecodeError:
            continue
        for ft in feats:
            sid = str(ft.get("id", ""))
            try:
                lon, lat = ft["geometry"]["coordinates"][:2]
            except (KeyError, TypeError, ValueError):
                continue
            if len(sid) == 3 and sid.isalpha():
                cands.append(Site("k" + sid.lower(), ft.get("properties", {}).get("sname", sid), lat, lon))
    return nearest_sites(points, cands, max_km, 400)


def get_models(fetch: Fetcher, models: list[str], start: datetime, cands: list[Site], count: int, dest: Path) -> list[str]:
    saved = []
    for model in models:
        for run in model_runs(model, start):
            base = f"{MTARCHIVE}/{run:%Y/%m/%d}/bufkit/{run:%H}/{model}/"
            listing = fetch.text(base)
            if not listing:
                continue
            names = set(re.findall(r'href="([^"]+\.buf)"', listing))
            got = 0
            seen: set[str] = set()
            for c in cands:
                fname = f"{model}_{c.id}.buf"
                if fname not in names or fname in seen:
                    continue
                seen.add(fname)
                out = dest / f"{run:%Y%m%d_%H}Z_{fname}"
                if fetch.download(base + fname, out):
                    saved.append(out.name)
                    got += 1
                if got >= count:
                    break
    return saved


# --------------------------------------------------------------------------------------------
# Storm reports
# --------------------------------------------------------------------------------------------


def convective_days(start: datetime, end: datetime) -> list[datetime]:
    """SPC days run 12Z to 12Z and are named by the date they start on."""
    d = (start.astimezone(timezone.utc) - timedelta(hours=12)).date()
    last = (end.astimezone(timezone.utc) - timedelta(hours=12)).date()
    out = []
    while d <= last:
        out.append(datetime(d.year, d.month, d.day, 12, tzinfo=timezone.utc))
        d += timedelta(days=1)
    return out


def parse_spc_csv(text: str, day: datetime) -> list[dict]:
    """The combined SPC file has tornado, wind and hail sections, each with its own header."""
    rows = []
    kind = None
    header: list[str] = []
    for rec in csv.reader(text.splitlines()):
        if not rec:
            continue
        if rec[0] == "Time":
            header = rec
            kind = {"F_Scale": "tornado", "Speed": "wind", "Size": "hail"}.get(rec[1], rec[1].lower())
            continue
        if not header or len(rec) < len(header):
            continue
        d = dict(zip(header, rec))
        try:
            hhmm = int(d["Time"])
            lat, lon = float(d["Lat"]), float(d["Lon"])
        except (ValueError, KeyError):
            continue
        t = day.replace(hour=hhmm // 100, minute=hhmm % 100)
        if hhmm < 1200:
            t += timedelta(days=1)
        rows.append({
            "time_utc": t.strftime("%Y-%m-%d %H:%MZ"), "type": kind, "magnitude": rec[1],
            "location": d.get("Location", ""), "county": d.get("County", ""), "state": d.get("State", ""),
            "lat": lat, "lon": lon, "comments": d.get("Comments", ""), "_t": t,
        })
    return rows


def get_reports(fetch: Fetcher, start: datetime, end: datetime, points: list[Point], near_km: float, dest: Path) -> dict:
    pts = _sample(points)
    spc_all, near = [], []
    for day in convective_days(start, end):
        name = f"{day:%y%m%d}_rpts_filtered.csv"
        text = fetch.text(f"{SPC}/{name}")
        if text is None:
            continue
        (dest / f"spc_{name}").write_text(text, encoding="utf-8")
        spc_all += parse_spc_csv(text, day)
    for r in spc_all:
        d = min_distance(pts, r["lat"], r["lon"]) if pts else 0.0
        if d <= near_km and start - timedelta(hours=1) <= r["_t"] <= end + timedelta(hours=1):
            near.append({**r, "km_from_track": round(d, 1)})
    fields = ["time_utc", "type", "magnitude", "location", "county", "state", "lat", "lon", "km_from_track", "comments"]
    write_csv(dest / "spc_reports_near_track.csv", near, fields)

    url = f"{IEM}/geojson/lsr.php?sts={start.astimezone(timezone.utc):%Y%m%d%H%M}&ets={end.astimezone(timezone.utc):%Y%m%d%H%M}"
    lsr_near = []
    text = fetch.text(url, timeout=120)
    if text:
        (dest / "lsr_all.geojson").write_text(text, encoding="utf-8")
        try:
            feats = json.loads(text).get("features", [])
        except json.JSONDecodeError:
            feats = []
        for ft in feats:
            try:
                lon, lat = ft["geometry"]["coordinates"][:2]
            except (KeyError, TypeError, ValueError):
                continue
            d = min_distance(pts, lat, lon) if pts else 0.0
            if d > near_km:
                continue
            p = ft.get("properties", {})
            lsr_near.append({
                "time_utc": str(p.get("valid", "")).replace("T", " "), "type": p.get("typetext", ""),
                "magnitude": "" if p.get("magf") is None else f"{p.get('magf')} {p.get('unit') or ''}".strip(),
                "city": p.get("city", ""), "county": p.get("county", ""), "state": p.get("state", ""),
                "lat": lat, "lon": lon, "km_from_track": round(d, 1), "source": p.get("source", ""),
                "wfo": p.get("wfo", ""), "remark": p.get("remark", ""),
            })
    lsr_near.sort(key=lambda r: r["time_utc"])
    write_csv(dest / "lsr_near_track.csv", lsr_near,
              ["time_utc", "type", "magnitude", "city", "county", "state", "lat", "lon", "km_from_track", "source", "wfo", "remark"])
    return {"spc_days": len(convective_days(start, end)), "spc_near": len(near), "lsr_near": len(lsr_near)}


# --------------------------------------------------------------------------------------------
# Putting it together
# --------------------------------------------------------------------------------------------


@dataclass
class Case:
    start: datetime
    end: datetime
    points: list[Point]
    sources: list[Path]


def case_from_args(args: argparse.Namespace, settings: dict) -> Case:
    tz = settings["timezone"]
    pad = timedelta(hours=float(args.pad_hours if args.pad_hours is not None else settings["casekit"]["pad_hours"]))
    sources = [Path(i.strip('"')) for i in args.inputs]
    points: list[Point] = []
    if sources:
        export = read_export(sources, tz)
        points = export.track.points
        if not points and export.marks:
            points = [Point(m.time, m.lat, m.lon) for m in export.marks if m.lat is not None and m.lon is not None]
    if args.near:
        try:
            lat, lon = (float(x) for x in args.near.split(","))
        except ValueError:
            raise SystemExit("--near needs 'lat,lon', e.g. 41.26,-96.01")
        if not args.date:
            raise SystemExit("--near also needs --date YYYY-MM-DD")
        s = parse_time(f"{args.date} {args.start or '12:00'}", tz)
        e = parse_time(f"{args.date} {args.end or '23:00'}", tz)
        if e <= s:
            e += timedelta(days=1)
        points = [Point(s, lat, lon), Point(e, lat, lon)]
    if not points:
        raise SystemExit("Need a chase export with a GPS track (or --near lat,lon --date YYYY-MM-DD).")
    track = Track(points)
    return Case(track.start - pad, track.end + pad, track.points, sources)


def build(case: Case, settings: dict, out_root: Path, fetch: Fetcher | None = None, dry_run: bool = False,
          radar: bool = True, name: str | None = None) -> Path:
    cfg = settings["casekit"]
    tz = settings["timezone"]
    fetch = fetch or Fetcher()
    radars = nearest_sites(case.points, load_sites("nexrad_sites.csv"), cfg["radar_max_km"], int(cfg["radars"]))
    raobs = nearest_sites(case.points, load_sites("raob_sites.csv"), cfg["sounding_max_km"], int(cfg["sounding_sites"]))
    local_day = case.points[0].time.astimezone(zone(tz)).strftime("%Y-%m-%d")
    label = name or "-".join(r.id for r in radars) or "case"
    folder = out_root / f"{local_day}_{re.sub(r'[^A-Za-z0-9_-]+', '_', label)}"
    say(f"Case window: {fmt_local(case.start, tz)} to {fmt_local(case.end, tz)}")
    say("Radars: " + (", ".join(f"{r.id} ({r.name}, {r.km:.0f} km)" for r in radars) or "none within range"))
    say("Sounding sites: " + (", ".join(f"{r.id} ({r.km:.0f} km)" for r in raobs) or "none within range"))

    radar_lists = {}
    if radar:
        for r in radars:
            radar_lists[r.id] = list_radar(fetch, cfg["nexrad_bucket"], r.id, case.start, case.end)
        total = sum(f.size for fs in radar_lists.values() for f in fs)
        say(f"Radar: {sum(len(v) for v in radar_lists.values())} volumes, about {total / 1e9:.2f} GB")
    if dry_run:
        say("Dry run: nothing downloaded.")
        return folder

    for sub in ("radar", "soundings/observed", "soundings/model", "reports", "track"):
        (folder / sub).mkdir(parents=True, exist_ok=True)
    for site, files in radar_lists.items():
        d = folder / "radar" / site
        d.mkdir(exist_ok=True)
        for i, f in enumerate(files, 1):
            say(f"  radar {site}: {i}/{len(files)} {f.name}")
            fetch.download(f"https://{cfg['nexrad_bucket']}.s3.amazonaws.com/{f.key}", d / f.name, f.size)

    say("Soundings...")
    observed = get_observed(fetch, raobs, sounding_times(case.start, case.end), folder / "soundings" / "observed")
    cands = bufkit_candidates(fetch, case.points, load_sites("raob_sites.csv"), load_sites("nexrad_sites.csv"), cfg["sounding_max_km"])
    modeled = get_models(fetch, list(cfg["models"]), case.start, cands, int(cfg["sounding_sites"]), folder / "soundings" / "model")
    say("Storm reports...")
    reports = get_reports(fetch, case.start, case.end, case.points, cfg["reports_km"], folder / "reports")
    for src in case.sources:
        if src.is_file():
            shutil.copy2(src, folder / "track" / src.name)
        elif src.is_dir():
            for f in src.iterdir():
                if f.is_file() and f.suffix.lower() in (".gpx", ".json", ".csv", ".kml"):
                    shutil.copy2(f, folder / "track" / f.name)

    meta = {
        "window_utc": [case.start.astimezone(timezone.utc).isoformat(), case.end.astimezone(timezone.utc).isoformat()],
        "radars": [r.__dict__ for r in radars],
        "radar_files": {k: len(v) for k, v in radar_lists.items()},
        "sounding_sites": [r.__dict__ for r in raobs],
        "observed_soundings": observed,
        "model_soundings": modeled,
        "reports": reports,
        "built": datetime.now(timezone.utc).isoformat(timespec="seconds"),
    }
    (folder / "case.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    readme = [
        f"Chase case {local_day}",
        f"Window: {fmt_local(case.start, tz)} to {fmt_local(case.end, tz)}",
        "",
        "radar/            Level II volumes. GR2Analyst: File > Open Files, pick the files in radar\\<SITE>,",
        "                  or set this folder as an archive folder.",
        *[f"                  {k}: {v} volumes" for k, v in meta["radar_files"].items()],
        "soundings/observed  Balloon soundings (.csv, and .txt for SHARPpy / SounderPy).",
        *[f"                  {x}" for x in observed],
        "soundings/model     BUFKIT model soundings (open in BUFKIT or SHARPpy).",
        *[f"                  {x}" for x in modeled],
        "reports/          SPC storm reports and NWS local storm reports, and the ones near your track:",
        f"                  {reports['spc_near']} SPC reports and {reports['lsr_near']} local storm reports within {cfg['reports_km']:.0f} km.",
        "track/            Your chase export.",
        "",
        "Sources: NOAA NEXRAD Level II on AWS (Unidata), Iowa Environmental Mesonet, Iowa State mtarchive, NOAA SPC.",
    ]
    (folder / "README.txt").write_text("\n".join(readme) + "\n", encoding="utf-8")
    return folder


def add_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("inputs", nargs="*", help="the chase export (folder, .gpx or .json)")
    p.add_argument("--near", help="no track? give a spot as 'lat,lon' with --date")
    p.add_argument("--date", help="YYYY-MM-DD (local) with --near")
    p.add_argument("--start", help="HH:MM local start with --near (default 12:00)")
    p.add_argument("--end", help="HH:MM local end with --near (default 23:00)")
    p.add_argument("--pad-hours", type=float, help="hours added before and after the track")
    p.add_argument("--radars", type=int, help="how many radars (default from settings)")
    p.add_argument("--no-radar", action="store_true", help="skip the radar download")
    p.add_argument("--name", help="name for the case folder (default: the radar IDs)")
    p.add_argument("--dry-run", action="store_true", help="show what would be downloaded and how big")


def main(args: argparse.Namespace, settings: dict) -> int:
    if not args.inputs and not args.near and args.pick:
        folder = pick_folder("Choose the chase export folder (Cancel to choose a file instead)")
        args.inputs = [folder] if folder else pick_files("Choose the chase export", [("Chase export", "*.gpx *.json *.csv")], False)
    if args.radars is not None:
        settings["casekit"]["radars"] = args.radars
    case = case_from_args(args, settings)
    root = Path(args.out) if args.out else Path(settings["casekit"]["library"]).expanduser()
    folder = build(case, settings, root, dry_run=args.dry_run, radar=not args.no_radar, name=args.name)
    if not args.dry_run:
        say(f"\nCase kit ready: {folder}")
        if args.open:
            open_folder(folder)
    return 0
