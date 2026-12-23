"""Local storm reports (LSR), read from the N W S text bulletins as they were sent, with everything a survey team wrote
taken out.

The bulletins come from the Iowa Environmental Mesonet's archive. Its ready-made LSR GeoJSON is not used: there, a
report re-sent in a later summary carries the summary's issue time, so "what was known at 7 AM" can't be rebuilt.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

from . import net
from .area import km, offices_in

URL = "https://mesonet.agron.iastate.edu/cgi-bin/afos/retrieve.py"
ZONES = {"EDT": 4, "EST": 5, "CDT": 5, "CST": 6, "MDT": 6, "MST": 7}
# A report that came from, or quotes, a survey would leak the answer into the ranking.
SURVEY = re.compile(r"survey|damage assessment|\bE?F[- ]?(?:scale|[0-5U])\b|\bEF\b|rated (?:an? )?E?F", re.I)
KT = 1.15078


@dataclass
class Report:
    time: datetime
    issued: datetime
    lat: float
    lon: float
    kind: str       # tornado, funnel, wind damage, gust, hail
    size: float     # mph for gusts, inches for hail, else 0
    text: str
    source: str
    place: str


KINDS = {"TORNADO": "tornado", "LANDSPOUT": "tornado", "FUNNEL CLOUD": "funnel", "TSTM WND DMG": "wind damage",
         "TSTM WND GST": "gust", "HAIL": "hail"}
FIRST = re.compile(r"^(\d{3,4}) ([AP]M) {4,6}(.{16}) (.*?) *(\d+\.\d+)N +(\d+\.\d+)W\s*$", re.I)  # fixed columns
SECOND = re.compile(r"^(\d\d/\d\d/\d{4}) +(?:([EMU])(\d+(?:\.\d+)?) (INCH|MPH|KTS?|KNOTS))?", re.I)
PLACE = re.compile(r"\d\.\d+N +\d+\.\d+W[ \t]*$", re.M)  # the end of any report's first line


def parse(text: str, start: datetime, end: datetime, as_of: datetime, year_hint: datetime) -> tuple[list[Report], dict]:
    """Every report in the bulletins with its time in [start, end], sent by as_of. Newest wording wins."""
    found, seen = [], 0  # offices write these in capitals or in mixed case
    for part in re.split(r"\n(?=[A-Z]{4}\d\d K[A-Z]{3} \d{6})", "\n" + text.replace("\r", "").replace("\x01", "").replace("\x03", "")):
        h = re.match(r"\n?[A-Z]{4}\d\d K[A-Z]{3} (\d\d)(\d\d)(\d\d)", part)
        z = re.search(r"^\d{3,4} [AP]M ([A-Z]{3}) [A-Z]{3} [A-Z]{3} +\d{1,2} \d{4}", part, re.M | re.I)
        seen += len(PLACE.findall(part))
        if not h or not z or z[1].upper() not in ZONES:
            continue
        # The heading has only day, hour and minute: take the matching day closest to the asked-for window.
        sent = min((d.replace(hour=int(h[2]), minute=int(h[3]), second=0, microsecond=0)
                    for d in (year_hint + timedelta(days=k) for k in range(-4, 5)) if d.day == int(h[1])),
                   key=lambda d: abs(d - year_hint), default=None)
        if sent is None:
            continue
        lines, i = part.split("\n"), 0
        while i < len(lines) - 1:
            m, m2 = FIRST.match(lines[i]), SECOND.match(lines[i + 1])
            if not (m and m2):
                i += 1
                continue
            hhmm = int(m[1])
            t = datetime.strptime(m2[1], "%m/%d/%Y").replace(tzinfo=timezone.utc) + timedelta(
                hours=hhmm // 100 % 12 + (12 if m[2] == "PM" else 0) + ZONES[z[1].upper()], minutes=hhmm % 100)
            source, j, remark = lines[i + 1][53:].strip(), i + 2, []
            while j < len(lines) and not FIRST.match(lines[j]) and lines[j].strip() not in ("&&", "$$"):
                remark.append(lines[j].strip())
                j += 1
            found.append((sent, t, m, m2, source, " ".join(x for x in remark if x)))
            i = j
    out, skipped = [], dict(survey=0, too_late=0, unread=seen - len(found))
    for sent, t, m, m2, source, text_ in sorted(found, key=lambda x: x[0], reverse=True):
        kind = KINDS.get(m[3].strip().upper())
        if not kind or not start <= t <= end:
            continue
        if sent > as_of:
            skipped["too_late"] += 1
            continue
        if SURVEY.search(text_) or SURVEY.search(source):
            skipped["survey"] += 1
            continue
        size = float(m2[3] or 0)
        if kind == "gust":
            size *= KT if (m2[4] or "").upper().startswith("K") else 1
            if size < 58:
                continue
        elif kind != "hail":
            size = 0.0
        lat, lon = float(m[5]), -float(m[6])
        # The same thing sent twice (first report, then the summary) counts once.
        if any(q.kind == kind and abs(q.time - t) <= timedelta(minutes=10) and km(q.lat, q.lon, lat, lon) < 1.5 for q in out):
            continue
        out.append(Report(t, sent, lat, lon, kind, size, text_, source, m[4].strip()))
    return sorted(out, key=lambda r: r.time), skipped


def load(start: datetime, end: datetime, as_of: datetime, box, cache: Path | None, log=lambda s: None):
    """Reports in the box, sent from start to as_of (never later, so a later survey can't reach the ranking)."""
    w, s, e, n = box
    old = datetime.now(timezone.utc) - as_of > timedelta(days=2)
    got, skipped = [], dict(survey=0, too_late=0, unread=0)
    offices = offices_in(box, cache)
    for o in offices:
        c = cache / "lsr" / f"{o}-{start:%Y%m%d%H%M}-{as_of:%Y%m%d%H%M}.txt" if cache and old else None
        text = net.get(URL, {"pil": f"LSR{o}", "sdate": f"{start:%Y-%m-%dT%H:%MZ}", "edate": f"{as_of:%Y-%m-%dT%H:%MZ}",
                             "fmt": "text", "limit": "9999"}, c).decode("latin-1")
        a, b = parse(text, start, end, as_of, start + (as_of - start) / 2)
        got += [r for r in a if w <= r.lon <= e and s <= r.lat <= n]
        for k in b:
            skipped[k] += b[k]
    log(f"storm reports: {len(got)} used from {len(offices)} offices, {skipped['survey']} dropped as survey results, "
        f"{skipped['too_late']} sent too late, {skipped['unread']} not understood")
    return got, skipped
