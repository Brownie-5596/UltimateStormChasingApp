#!/usr/bin/env python3
"""Builds the who-to-call files bundled with LocalCore (spec 04).

Output: Packages/LocalCore/Sources/LocalCore/Resources/whotocall_<ST>.json, one per state, keyed by county FIPS.

Sources (all public, free; see docs/research/04-local-reports.md):
  - NWS county -> office: StormRadioCore's CountyData.swift (from the NWS county table)
  - ND sheriffs: ND POST Board list          https://post.nd.gov/LawEnforcementAgencies/SheriffsDepartments.html
  - NE non-emergency: NE PSC PSAP contacts   https://psc.nebraska.gov/.../PSAP Contacts - Web Version 8.1.2025.pdf
  - Electric utilities per county: EIA-861 2025 Service_Territory_2025.xlsx (sheet Counties_States)
  - Hospitals with an emergency room: CMS Hospital General Information (xubh-q36u), geocoded once with the
    Census batch geocoder.

Run (Python 3.11+, `pip install -r requirements.txt`, `pdftotext` from poppler for the NE PDF):

    python build_whotocall.py --cache ./cache

Downloads go to --cache (not committed). The output files are meant to be edited by hand afterwards too; the app also
lets the owner override any number on the iPad.
"""
from __future__ import annotations

import argparse
import csv
import html
import io
import json
import re
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PKG = HERE.parent
REPO = PKG.parent.parent
OUT = PKG / "Sources" / "LocalCore" / "Resources"
COUNTY_SWIFT = REPO / "Packages" / "StormRadioCore" / "Sources" / "StormRadioCore" / "CountyData.swift"

STATES = ["ND", "SD", "NE", "MN", "IA", "KS"]

URLS = {
    "nd_sheriffs.html": "https://post.nd.gov/LawEnforcementAgencies/SheriffsDepartments.html",
    "ne_psap.pdf": "https://psc.nebraska.gov/sites/default/files/doc/PSAP%20Contacts%20-%20Web%20Version%208.1.2025.pdf",
    "eia861.zip": "https://www.eia.gov/electricity/data/eia861/zip/f8612025.zip",
    "gazetteer_places.zip":
        "https://www2.census.gov/geo/docs/maps-data/data/gazetteer/2025_Gazetteer/2025_Gaz_place_national.zip",
}
# Towns for "3 mi SW of Larimore": our states plus the neighbors within a chase day.
PLACE_STATES = STATES + ["MO", "WI", "CO", "WY", "MT"]
# Wholesale-only power agencies serve no homes: never the number to call for a downed line.
WHOLESALE = ("WAPA", "Western Area Power", "Basin Electric", "Southwest Power")
CMS_URL = "https://data.cms.gov/provider-data/api/1/datastore/query/xubh-q36u/0"
GEOCODER_URL = "https://geocoding.geo.census.gov/geocoder/locations/addressbatch"

# Electric utility outage lines, checked on each utility's own page (research §2). Matched against the EIA name.
OUTAGE_LINES = [
    ("Omaha Public Power", "OPPD", "1-800-554-6773", True),
    ("Otter Tail Power", "Otter Tail Power", "1-800-257-4044", True),
    ("MidAmerican Energy", "MidAmerican Energy", "1-800-799-4443", True),
    ("Black Hills", "Black Hills Energy", "1-888-890-5554", True),
    ("NorthWestern", "NorthWestern Energy", "1-800-245-6977", True),
    ("ALLETE", "Minnesota Power", "1-800-228-4966", True),
    ("Minnesota Power", "Minnesota Power", "1-800-228-4966", True),
    ("Montana-Dakota", "Montana-Dakota Utilities", "1-800-638-3278", False),
    ("Northern States Power", "Xcel Energy", "1-800-895-1999", False),
    ("Nebraska Public Power", "NPPD", "1-877-275-6773", False),
]

# State road-condition lines and highway patrol shortcuts (research §2, "Other who-to-call numbers").
STATE_INFO = {
    "ND": {"roads": {"name": "ND 511 road conditions", "phone": "511", "alt": "1-866-696-3511"}, "patrol": None},
    "SD": {"roads": {"name": "SD 511 road conditions", "phone": "511", "alt": "1-866-697-3511"}, "patrol": None},
    "NE": {"roads": {"name": "Nebraska 511 road conditions", "phone": "511", "alt": "1-800-906-9069"},
           "patrol": {"name": "Nebraska State Patrol Highway Helpline", "phone": "*55"}},
    "MN": {"roads": {"name": "MN 511 road conditions", "phone": "511", "alt": "1-800-542-0220"}, "patrol": None},
    "IA": {"roads": {"name": "Iowa 511 road conditions", "phone": "511", "alt": "1-800-288-1047"}, "patrol": None},
    "KS": {"roads": {"name": "KanDrive road conditions", "phone": "511", "alt": "1-800-585-7623"}, "patrol": None},
}

PHONE = re.compile(r"\(?(\d{3})\)?[ .-]*(\d{3})[ .-]*(\d{4})")


def fetch(url: str, dest: Path, data: bytes | None = None, headers: dict | None = None) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    req = urllib.request.Request(url, data=data, headers={"User-Agent": "UltimateChase-data-build", **(headers or {})})
    with urllib.request.urlopen(req, timeout=300) as r:
        dest.write_bytes(r.read())
    return dest


def norm_phone(text: str) -> str | None:
    m = PHONE.search(text or "")
    return f"{m.group(1)}-{m.group(2)}-{m.group(3)}" if m else None


def county_key(name: str) -> str:
    s = name.lower().replace("saint ", "st ").replace("st.", "st")
    s = re.sub(r"\b(county|parish|counties)\b", "", s)
    return re.sub(r"[^a-z]", "", s)


def load_counties() -> dict[str, dict]:
    """FIPS -> {name, state, lat, lon, offices} for our states."""
    out = {}
    for line in COUNTY_SWIFT.read_text().splitlines():
        f = line.split("|")
        if len(f) >= 5 and f[0].isdigit() and len(f[0]) == 5 and f[2] in STATES:
            out[f[0]] = {"name": f[1], "state": f[2], "lat": float(f[3]), "lon": float(f[4]),
                         "offices": f[5].split("/") if len(f) > 5 and f[5] else []}
    return out


def by_name(counties: dict[str, dict], state: str) -> dict[str, str]:
    return {county_key(c["name"]): fips for fips, c in counties.items() if c["state"] == state}


# ---------- ND sheriffs (ND POST Board page) ----------

def parse_nd_sheriffs(page: str) -> dict[str, dict]:
    """County key -> {name, phone}. Each office block starts with '<X> County Sheriff's Office' and has 'Phone:'."""
    text = html.unescape(re.sub(r"<[^>]+>", "\n", page))
    lines = [re.sub(r"\s+", " ", l).strip() for l in text.splitlines() if l.strip()]
    out: dict[str, dict] = {}
    current = None
    for l in lines:
        m = re.match(r"(.+?) County Sheriff'?s Office", l)
        if m:
            current = m.group(1).strip()
            continue
        if current and l.lower().startswith("phone"):
            phone = norm_phone(l)
            if phone:
                out[county_key(current)] = {"name": f"{current} County Sheriff's Office", "phone": phone}
            current = None
    return out


# ---------- NE PSAP non-emergency (NE Public Service Commission PDF) ----------

def parse_ne_psap(text: str) -> list[tuple[str, str]]:
    """(PSAP name, first non-emergency number) in document order. Columns move between pages, so the number is the
    first phone-shaped text on the row; rows can wrap, so a number on the line just above or below a name line (with
    no name of its own) belongs to it."""
    lines = text.splitlines()
    rows: list[tuple[str, str]] = []
    for i, l in enumerate(lines):
        name = re.split(r"\s{2,}", l.strip())[0] if l[:1].strip() else ""
        if not name or not re.search(r"(County|Counties|City of|Region)", name):
            continue
        phone = strict_phone(l)
        if not phone:
            for j in (i - 1, i + 1):
                if 0 <= j < len(lines) and not lines[j][:1].strip():
                    phone = strict_phone(lines[j])
                    if phone:
                        break
        if phone:
            rows.append((name, phone))
    return rows


def strict_phone(text: str) -> str | None:
    m = re.search(r"\(?\b(\d{3})\)?[ .-](\d{3})[.-](\d{4})\b", text or "")
    return f"{m.group(1)}-{m.group(2)}-{m.group(3)}" if m else None


# City dispatch centers in the NE list and the county they sit in. Used only for a county that has no county PSAP of
# its own in the list (these centers dispatch for their county, e.g. Lincoln for Lancaster, Grand Island for Hall).
NE_CITY_COUNTY = {
    "Alliance": "Box Butte", "Beatrice": "Gage", "Columbus": "Platte", "Falls City": "Richardson",
    "Grand Island": "Hall", "Hastings": "Adams", "Holdrege": "Phelps", "Lincoln": "Lancaster", "McCook": "Red Willow",
    "Norfolk": "Madison", "North Platte": "Lincoln", "South Sioux City": "Dakota", "Wayne": "Wayne",
}


def ne_psap_by_county(rows: list[tuple[str, str]], names: dict[str, str]) -> dict[str, dict]:
    """FIPS -> {name, phone} for county (or multi-county) PSAPs, then city centers for counties still missing."""
    out: dict[str, dict] = {}
    cities: list[tuple[str, str, str]] = []
    for name, phone in rows:
        if name.startswith("City of"):
            city = re.sub(r"(/.*| Police.*)$", "", name[len("City of"):]).strip()
            if city in NE_CITY_COUNTY:
                cities.append((city, NE_CITY_COUNTY[city], phone))
            continue
        if name.startswith("Region"):
            continue
        # "Boyd-Holt Counties", "Fremont Dodge County"
        base = re.sub(r"\b(County|Counties)\b", "", name).replace("Fremont", "").strip()
        parts = [p for p in re.split(r"[-/,&]| and ", base) if p.strip()]
        for p in parts:
            fips = names.get(county_key(p))
            if fips and fips not in out:
                out[fips] = {"name": f"{name.strip()} dispatch (non-emergency)", "phone": phone}
    for city, county, phone in cities:
        fips = names.get(county_key(county))
        if fips and fips not in out:
            out[fips] = {"name": f"{city} dispatch center (non-emergency)", "phone": phone}
    return out


# ---------- EIA-861 utilities per county ----------

def utilities_by_county(xlsx: Path, counties: dict[str, dict]) -> dict[str, list[dict]]:
    import openpyxl  # noqa: PLC0415 (only needed here)
    wb = openpyxl.load_workbook(xlsx, read_only=True)
    ws = wb["Counties_States"]
    keys = {st: by_name(counties, st) for st in STATES}
    out: dict[str, list[dict]] = {}
    for row in ws.iter_rows(min_row=2, values_only=True):
        _, number, name, _, state, county = row[:6]
        if state not in STATES or not county:
            continue
        fips = keys[state].get(county_key(str(county)))
        if not fips or any(w.lower() in str(name).lower() for w in WHOLESALE):
            continue
        entry = {"name": str(name).strip(), "eiaID": int(number)}
        for needle, display, phone, verified in OUTAGE_LINES:
            if needle.lower() in str(name).lower():
                entry.update({"name": display, "outagePhone": phone, "verified": verified})
                break
        lst = out.setdefault(fips, [])
        if not any(u["name"] == entry["name"] for u in lst):
            lst.append(entry)
    for lst in out.values():
        lst.sort(key=lambda u: (u.get("outagePhone") is None, u["name"]))
    return out


# ---------- CMS hospitals with emergency services ----------

def cms_hospitals(cache: Path) -> list[dict]:
    dest = cache / "cms_hospitals.json"
    if not dest.exists():
        rows: list[dict] = []
        for st in STATES:
            offset = 0
            while True:
                c = "conditions%5B0%5D"
                q = (f"{CMS_URL}?limit=500&offset={offset}&{c}%5Bproperty%5D=state&{c}%5Bvalue%5D={st}"
                     f"&{c}%5Boperator%5D=%3D")
                # data.cms.gov refuses custom User-Agents (403), so this one request uses Python's default.
                with urllib.request.urlopen(q, timeout=120) as r:
                    batch = json.load(r)["results"]
                rows += batch
                if len(batch) < 500:
                    break
                offset += 500
        dest.write_text(json.dumps(rows))
    rows = json.loads(dest.read_text())
    return [r for r in rows if r.get("emergency_services") == "Yes"]


def geocode(hospitals: list[dict], cache: Path) -> dict[str, tuple[float, float]]:
    dest = cache / "hospital_geocodes.csv"
    if not dest.exists():
        buf = io.StringIO()
        w = csv.writer(buf)
        for h in hospitals:
            w.writerow([h["facility_id"], h["address"], h["citytown"], h["state"], h["zip_code"]])
        boundary = "----ucboundary"
        body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"benchmark\"\r\n\r\nPublic_AR_Current\r\n"
                f"--{boundary}\r\nContent-Disposition: form-data; name=\"addressFile\"; filename=\"a.csv\"\r\n"
                f"Content-Type: text/csv\r\n\r\n{buf.getvalue()}\r\n--{boundary}--\r\n").encode()
        fetch(GEOCODER_URL, dest, data=body, headers={"Content-Type": f"multipart/form-data; boundary={boundary}"})
    out = {}
    for row in csv.reader(dest.read_text().splitlines()):
        if len(row) >= 6 and row[2] == "Match" and "," in row[5]:
            lon, lat = (float(x) for x in row[5].split(","))
            out[row[0]] = (round(lat, 4), round(lon, 4))
    return out


def build_places(cache: Path) -> str:
    """'ST|Name|lat|lon' per incorporated place or CDP, for the offline "N mi DIR of Town" phrasing."""
    with zipfile.ZipFile(cache / "gazetteer_places.zip") as z:
        name = next(n for n in z.namelist() if n.endswith(".txt"))
        text = z.read(name).decode("utf-8", errors="replace")
    out = []
    reader = csv.DictReader(io.StringIO(text), delimiter="|")
    for row in reader:
        row = {k.strip(): (v or "").strip() for k, v in row.items() if k}
        if row["USPS"] not in PLACE_STATES:
            continue
        n = re.sub(r" (city|town|village|CDP|borough|municipality|\(balance\))$", "", row["NAME"])
        n = re.sub(r" (city|town|village|CDP)$", "", n)
        out.append(f"{row['USPS']}|{n}|{float(row['INTPTLAT']):.4f}|{float(row['INTPTLONG']):.4f}")
    out.sort()
    return "# Census 2025 Gazetteer places (public domain), built by tools/build_whotocall.py\n" + "\n".join(out) + "\n"


def title(s: str) -> str:
    small = {"of", "and", "the", "at", "for", "in"}
    words = s.lower().split()
    return " ".join(w if (i and w in small) else w[:1].upper() + w[1:] for i, w in enumerate(words))


# ---------- assemble ----------

def build(cache: Path) -> dict[str, dict]:
    cache.mkdir(parents=True, exist_ok=True)
    for name, url in URLS.items():
        fetch(url, cache / name)
    counties = load_counties()

    nd = parse_nd_sheriffs((cache / "nd_sheriffs.html").read_text(encoding="utf-8", errors="ignore"))
    pdf_txt = subprocess.run(["pdftotext", "-layout", str(cache / "ne_psap.pdf"), "-"], capture_output=True,
                             text=True, check=True).stdout
    ne = ne_psap_by_county(parse_ne_psap(pdf_txt), by_name(counties, "NE"))

    xlsx = cache / "Service_Territory_2025.xlsx"
    if not xlsx.exists():
        with zipfile.ZipFile(cache / "eia861.zip") as z:
            xlsx.write_bytes(z.read("Service_Territory_2025.xlsx"))
    utils = utilities_by_county(xlsx, counties)

    hospitals = cms_hospitals(cache)
    coords = geocode(hospitals, cache)

    files: dict[str, dict] = {}
    for st in STATES:
        state_counties = {f: c for f, c in counties.items() if c["state"] == st}
        names = by_name(counties, st)
        doc = {
            "format": "ultimate-chase-whotocall", "version": 1, "state": st,
            "sources": {
                "offices": "NWS county table (StormRadioCore CountyData) + office pages (research 04)",
                "sheriffs": {"ND": "ND POST Board sheriffs list", "NE": "NE PSC PSAP contacts 8/1/2025"}.get(st,
                            "not bundled yet: add by hand"),
                "utilities": "EIA-861 2025 Service_Territory (Counties_States)",
                "hospitals": "CMS Hospital General Information, emergency_services = Yes",
            },
            "roads": STATE_INFO[st]["roads"],
            "patrol": STATE_INFO[st]["patrol"],
            "counties": {},
            "hospitals": [],
        }
        for fips, c in sorted(state_counties.items()):
            entry: dict = {"name": c["name"], "offices": c["offices"]}
            key = county_key(c["name"])
            if st == "ND" and key in nd:
                entry["sheriff"] = {**nd[key], "verified": True, "source": "ND POST Board"}
            elif st == "NE" and fips in ne:
                entry["sheriff"] = {**ne[fips], "verified": True, "source": "NE PSC PSAP list"}
            entry["utilities"] = utils.get(fips, [])
            doc["counties"][fips] = entry
        for h in hospitals:
            if h["state"] != st:
                continue
            fips = names.get(county_key(h.get("countyparish", "")))
            approx = h["facility_id"] not in coords
            if approx:
                # Not matched by the geocoder: use the county's center so distance is still roughly right.
                if not fips:
                    continue
                lat, lon = state_counties[fips]["lat"], state_counties[fips]["lon"]
            else:
                lat, lon = coords[h["facility_id"]]
            item = {"name": title(h["facility_name"]), "phone": norm_phone(h["telephone_number"]),
                    "city": title(h["citytown"]), "countyFIPS": fips, "lat": lat, "lon": lon}
            if approx:
                item["approximate"] = True
            doc["hospitals"].append(item)
        doc["hospitals"].sort(key=lambda x: x["name"])
        files[st] = doc
    return files


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cache", type=Path, default=HERE / "cache", help="download folder (git-ignored)")
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args(argv)
    files = build(args.cache)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "places.txt").write_text(build_places(args.cache))
    for st, doc in files.items():
        path = args.out / f"whotocall_{st}.json"
        path.write_text(json.dumps(doc, indent=1, sort_keys=True, ensure_ascii=False) + "\n")
        sheriffs = sum(1 for c in doc["counties"].values() if "sheriff" in c)
        print(f"{st}: {len(doc['counties'])} counties, {sheriffs} sheriff/dispatch numbers, "
              f"{len(doc['hospitals'])} ERs -> {path.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
