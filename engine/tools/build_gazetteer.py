"""Builds the engine's offline place list (stormengine/data/places.csv and counties.csv).

Source: US Census Bureau Gazetteer files (public domain) and the 2020 "places by county" files.
Run again only to refresh the data (once a year at most):

    python tools/build_gazetteer.py

Needs internet and the `wordfreq` package (pip install wordfreq), used to flag small towns whose names are also
everyday words or first names ("Hope", "Winner", "Martin", "Outlook"): the engine then only accepts those with
"in/near/of" or a state next to them. The result is committed, so the owner never has to run this.
"""
from __future__ import annotations

import csv
import io
import math
import sys
import urllib.request
import zipfile
from pathlib import Path

YEAR = "2025"
BASE = f"https://www2.census.gov/geo/docs/maps-data/data/gazetteer/{YEAR}_Gazetteer/"
BY_COUNTY = "https://www2.census.gov/geo/docs/reference/codes2020/place_by_cou/st{fips}_{st}_place_by_county2020.txt"

# The six chase states plus their neighbours (about five hours from Grand Forks or Omaha).
STATES = {
    "ND": "38", "SD": "46", "NE": "31", "MN": "27", "IA": "19", "KS": "20",
    "MO": "29", "WI": "55", "MT": "30", "WY": "56", "CO": "08",
}
# Words the Census adds to place names ("Larimore city" -> "Larimore").
SUFFIXES = [" city and borough", " consolidated government (balance)", " metropolitan government (balance)",
            " unified government (balance)", " (balance)", " city", " town", " village", " CDP", " borough"]

OUT = Path(__file__).resolve().parent.parent / "stormengine" / "data"


def fetch(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "storm-engine-gazetteer-builder"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def unzip_text(data: bytes) -> str:
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        name = [n for n in z.namelist() if n.endswith(".txt")][0]
        return z.read(name).decode("utf-8", "replace")


def rows(text: str, sep: str | None = None) -> list[dict[str, str]]:
    lines = [ln for ln in text.splitlines() if ln.strip()]
    if sep is None:  # the Census switched from tabs to "|" in 2025
        sep = "|" if "|" in lines[0] else "\t"
    reader = csv.DictReader(lines, delimiter=sep)
    return [{(k or "").strip(): (v or "").strip() for k, v in r.items()} for r in reader]


def clean_place(name: str) -> str:
    for s in SUFFIXES:
        if name.endswith(s):
            return name[: -len(s)].strip()
    return name.strip()


def is_common_word(name: str, land_sqmi: float) -> bool:
    """Small towns named like an everyday English word or a first name."""
    from wordfreq import zipf_frequency
    if " " in name or "-" in name or land_sqmi >= 8:
        return False
    return zipf_frequency(name.lower(), "en") >= 3.3


def miles(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 3958.8 * 2 * math.asin(math.sqrt(a))


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    print("Downloading counties ...")
    counties = [r for r in rows(unzip_text(fetch(BASE + f"{YEAR}_Gaz_counties_national.zip"))) if r["USPS"] in STATES]
    county_rows = []
    county_by_name: dict[tuple[str, str], dict] = {}
    for r in counties:
        name = r["NAME"]
        short = name.replace(" County", "").replace(" Parish", "").strip()
        row = {"state": r["USPS"], "county": short, "fips": r["GEOID"],
               "lat": round(float(r["INTPTLAT"]), 4), "lon": round(float(r["INTPTLONG"]), 4)}
        county_rows.append(row)
        county_by_name[(r["USPS"], name)] = row

    print("Downloading places ...")
    places = [r for r in rows(unzip_text(fetch(BASE + f"{YEAR}_Gaz_place_national.zip"))) if r["USPS"] in STATES]

    print("Downloading place-to-county lists ...")
    place_counties: dict[str, list[str]] = {}
    for st, fips in STATES.items():
        text = fetch(BY_COUNTY.format(fips=fips, st=st.lower())).decode("utf-8", "replace")
        for r in rows(text, sep="|"):
            geoid = r["STATEFP"] + r["PLACEFP"]
            place_counties.setdefault(geoid, []).append(r["COUNTYNAME"])

    place_rows = []
    for r in places:
        lat, lon = float(r["INTPTLAT"]), float(r["INTPTLONG"])
        county = None
        options = [county_by_name.get((r["USPS"], c)) for c in place_counties.get(r["GEOID"], [])]
        options = [c for c in options if c]
        if options:
            county = min(options, key=lambda c: miles(lat, lon, c["lat"], c["lon"]))
        place_rows.append({
            "state": r["USPS"], "name": clean_place(r["NAME"]),
            "county": county["county"] if county else "", "fips": county["fips"] if county else "",
            "lat": round(lat, 4), "lon": round(lon, 4),
            "kind": "cdp" if r["NAME"].endswith(" CDP") else "town",
            "land_sqmi": round(float(r["ALAND_SQMI"] or 0), 2),
            "common": int(is_common_word(clean_place(r["NAME"]), float(r["ALAND_SQMI"] or 0))),
        })

    place_rows.sort(key=lambda r: (r["state"], r["name"]))
    county_rows.sort(key=lambda r: (r["state"], r["county"]))
    with open(OUT / "places.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(place_rows[0].keys()), lineterminator="\n")
        w.writeheader()
        w.writerows(place_rows)
    with open(OUT / "counties.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(county_rows[0].keys()), lineterminator="\n")
        w.writeheader()
        w.writerows(county_rows)
    print(f"Wrote {len(place_rows)} places and {len(county_rows)} counties to {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
