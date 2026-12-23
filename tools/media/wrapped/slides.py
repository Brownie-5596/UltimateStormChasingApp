"""The slides of a chase recap."""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime, timedelta

from PIL import Image, ImageDraw

from . import photos as ph
from . import theme
from .export import Chase, Report, Warned, when
from .maps import Hidden, Map, Tiles
from .photos import Photo
from .storm import Approach, StormData, Survey, closest_tornado, merge_reports, storm_tracks
from .theme import ACCENT, BG, LINE, MUTED, PANEL, TEXT, clock, day, draw_text, duration, font, number, wrap

MAX_SLIDES = 20  # Instagram's limit for a carousel


@dataclass
class Options:
    size: tuple[int, int] = (1080, 1350)
    hide_miles: float = 5.0
    notes: bool = False  # show what you typed in mark notes
    whole_photos: bool = False
    first_echo: datetime | None = None
    tiles: Tiles | None = None
    sample: bool = False

    @property
    def tall(self) -> bool:
        return self.size[1] / self.size[0] > 1.6

    @property
    def top(self) -> int:
        """Room at the top and bottom that Reels and Stories cover with buttons."""
        return 250 if self.tall else 72

    @property
    def bottom(self) -> int:
        return 330 if self.tall else 72


@dataclass
class Slide:
    kind: str
    image: Image.Image
    alt: str  # a description for Instagram's "alt text"


M = 72  # side margin: the profile grid crops about 34 pixels off each side


class Page:
    def __init__(self, opt: Options, back: Image.Image | None = None):
        self.opt = opt
        self.img = back.copy() if back else Image.new("RGB", opt.size, BG)
        self.d = ImageDraw.Draw(self.img, "RGBA")
        self.w, self.h = opt.size
        self.y = opt.top

    def title(self, small: str, big: str, size: int = 92) -> None:
        draw_text(self.d, (M, self.y), small.upper(), font(32, "Bold"), ACCENT)
        self.y += 42
        f = font(size, "ExtraBold")
        lines = wrap(big, f, self.w - 2 * M, 2)
        for ln in lines:
            draw_text(self.d, (M, self.y), ln, f, TEXT)
            self.y += round(size * 0.98)
        self.y += 44

    def credit(self, text: str) -> None:
        f = font(21, "Medium")
        for i, ln in enumerate(reversed(wrap(text, f, self.w - 2 * M, 2))):
            draw_text(self.d, (M, self.h - self.opt.bottom + 34 - i * 25), ln, f, (180, 191, 203), "ls", halo=2)

    def done(self) -> Image.Image:
        if self.opt.sample:
            f = font(24, "Bold")
            text = "SAMPLE DATA, NOT A REAL CHASE"
            w = theme.width(text, f) + 28
            y = self.opt.top - 52 if not self.opt.tall else self.opt.top - 70
            self.d.rounded_rectangle((self.w - M - w, y, self.w - M, y + 38), 8, fill=(255, 255, 255, 235))
            draw_text(self.d, (self.w - M - w / 2, y + 19), text, f, (0, 0, 0), "mm")
        return self.img


# --------------------------------------------------------------------------------------------
# What goes on them
# --------------------------------------------------------------------------------------------


@dataclass
class Facts:
    """Everything worked out from the export and the online sources, used by the slides and the caption."""

    chase: Chase
    data: StormData
    reports: list[Report]
    approach: Approach | None
    first_echo: datetime | None
    hidden: Hidden
    events: list["Event"] = field(default_factory=list)


@dataclass
class Event:
    time: datetime
    title: str
    detail: str
    color: tuple[int, int, int]
    rank: int  # lower stays longer when there are too many to show
    mine: bool = False


_ECHO = re.compile(r"\b(first|1st|initial)\s+(radar\s+)?echo|\binitiation\b|\bconvective init", re.I)


def find_first_echo(chase: Chase, given: datetime | None) -> datetime | None:
    if given:
        return given
    return next((t for t, text in chase.entries if _ECHO.search(text)), None)


def gather(chase: Chase, data: StormData, opt: Options) -> Facts:
    reports = merge_reports(chase.reports, data.reports)
    f = Facts(chase, data, reports, closest_tornado(chase, data.surveys, reports), find_first_echo(chase, opt.first_echo),
              Hidden([chase.path_points], opt.hide_miles))
    f.events = timeline_events(f, opt)
    return f


def report_title(r: Report) -> str:
    kind = {"tornado": "Tornado reported", "funnelCloud": "Funnel cloud reported", "wallCloud": "Wall cloud reported", "hail": "Hail",
            "windGust": "Wind gust", "windDamage": "Wind damage"}.get(r.category) or (r.text[:1].upper() + r.text[1:] or "Report")
    if r.hail_inches:
        return f'{number(r.hail_inches)}" hail reported'
    if r.category == "windGust" and r.magnitude:
        return f"{number(r.magnitude, 0)} {(r.unit or 'mph').lower()} wind gust"
    return kind if kind.endswith("reported") else f"{kind} reported"


def survey_text(s: Survey) -> str:
    parts = []
    if s.miles:
        parts.append(f"{number(s.miles, 1)} mile path")
    if s.max_wind:
        parts.append(f"{s.max_wind} mph")
    if s.width_yards:
        parts.append(f"{number(s.width_yards, 0)} yards wide")
    return ", ".join(parts)


def rating_text(s: Survey) -> str:
    return s.rating


def timeline_events(f: Facts, opt: Options) -> list[Event]:
    c = f.chase
    out: list[Event] = []
    if f.first_echo:
        out.append(Event(f.first_echo, "First echo", "", ACCENT, 1))
    issued: dict[str, datetime] = {}
    for w in c.warnings:
        issued[w.key] = min(issued.get(w.key, w.start), w.start)
    for i in c.inside:
        t = issued.get(i.key, i.first)
        early = t < c.start  # it was already out when the chase began
        extra = " (observed tornado)" if i.detection.upper() == "OBSERVED" else ""
        name = i.event.replace("Severe Thunderstorm", "Severe T-Storm")
        detail = "I was in it for " + (duration(i.seconds) if i.seconds >= 60 else "under a minute") + extra
        out.append(Event(max(t, c.start), name + (" already in effect" if early else ""), detail, theme.readable(theme.event_color(i.event)),
                         0 if i.event == "Tornado Warning" else 3))
    for r in f.reports:
        big = r.category == "tornado" or (r.hail_inches or 0) >= 2
        out.append(Event(r.time, report_title(r), r.place, theme.REPORT_COLORS.get(r.category, MUTED), 2 if big else 6))
    for m in c.marks:
        if m.lat is not None and (m.lat, m.lon) in f.hidden:
            continue
        title = f"I marked: {m.label}" if m.label else "I pressed MARK"
        rank = 1 if m.label in ("tornado", "funnel") else 4 if m.label else 7
        out.append(Event(m.time, title, m.note if opt.notes else "", TEXT, rank, True))
    for s in f.data.surveys:
        out.append(Event(s.start or c.start, f"{rating_text(s)} tornado begins", "NWS survey: " + (survey_text(s) or "path mapped"), (255, 70, 70), 0))
    for r in c.recoveries:
        if r.get("outcome") == "freed" and (t := when(r, "end") or when(r, "start")):
            out.append(Event(t, "Pulled out a stuck driver", "", ACCENT, 1, True))
    cold = [k for k in c.kestrel if isinstance(k.get("windChillF"), (int, float)) and k["windChillF"] <= 0]
    if cold:
        k = min(cold, key=lambda k: k["windChillF"])
        air = [f"{number(k[key], 0)}{unit}" for key, unit in (("tempF", "°F air"), ("windMph", " mph wind")) if isinstance(k.get(key), (int, float))]
        out.append(Event(k["time"], f"{number(k['windChillF'], 0)}°F wind chill", ", ".join(air), (150, 200, 255), 3))
    out.sort(key=lambda e: e.time)
    return out


# --------------------------------------------------------------------------------------------
# Slides
# --------------------------------------------------------------------------------------------


def state_text(states: list[str]) -> str:
    return " · ".join(states)


def headline(c: Chase, f: Facts) -> list[tuple[str, str]]:
    """Up to three numbers for the cover."""
    out = [(f"{c.miles:,.0f}", "miles"), (number(c.hours, 1), "hours")]
    if c.tornadoes:
        out.insert(0, (str(c.tornadoes), "tornado" if c.tornadoes == 1 else "tornadoes"))
    elif c.inside:
        out.append((str(len(c.inside)), "warning" if len(c.inside) == 1 else "warnings"))
    return out[:3]


def cover(f: Facts, opt: Options, photo: Photo | None) -> Slide:
    c = f.chase
    if photo:
        back = ph.fill(ph.open_photo(photo.path), opt.size)
    else:
        m = route_map(f, opt, towns=0)
        back = m.finish() if m else Image.new("RGB", opt.size, PANEL)
    theme.gradient(back, int(opt.size[1] * 0.30), int(opt.size[1] * 0.72), 0, 225)
    theme.gradient(back, int(opt.size[1] * 0.72), opt.size[1], 225, 250)
    p = Page(opt, back)
    title_f = font(124, "ExtraBold")
    lines = wrap(c.title.removeprefix("SAMPLE: "), title_f, p.w - 2 * M, 3)
    target = str(c.journal.get("target") or "").strip()
    target_lines = wrap(f"Target: {target}", font(40, "Medium"), p.w - 2 * M, 2) if target else []
    y = p.h - opt.bottom - 128 - len(target_lines) * 46 - (24 if target_lines else 0) - len(lines) * 116 - 78
    draw_text(p.d, (M, y), day(c.local(c.start)).upper() + ("  ·  " + state_text(c.states) if c.states else ""), font(36, "Bold"), ACCENT)
    y += 46
    for ln in lines:
        draw_text(p.d, (M, y), ln, title_f, TEXT)
        y += 116
    y += 32
    for ln in target_lines:
        draw_text(p.d, (M, y), ln, font(40, "Medium"), (214, 223, 233))
        y += 46
    y = p.h - opt.bottom - 104
    x = M
    for big, small in headline(c, f):
        fb, fs = font(100, "ExtraBold"), font(38, "SemiBold")
        draw_text(p.d, (x, y + 92), big, fb, TEXT, "ls")
        x += theme.width(big, fb) + 12
        draw_text(p.d, (x, y + 92), small, fs, MUTED, "ls")
        x += theme.width(small, fs) + 48
    return Slide("cover", p.done(), f"Cover: {c.title}, {day(c.local(c.start))}.")


def first_areas(c: Chase) -> list[Warned]:
    """The area each warning you were in was first issued for (later updates only shrink it). County-wide winter warnings
    are left out: they'd cover the whole map."""
    inside = {i.key for i in c.inside}
    out: dict[str, Warned] = {}
    for w in sorted(c.warnings, key=lambda w: w.start):
        if w.key in inside and not w.from_zones and w.rings:
            out.setdefault(w.key, w)
    return list(out.values())


def route_map(f: Facts, opt: Options, towns: int = 12, clear=(0, 0, 0, 0)) -> Map | None:
    """The whole drive, without the parts near where it started and ended."""
    pieces = f.hidden.split(f.chase.path_points)
    if not pieces:
        return None
    m = Map(opt.size, [p for r in pieces for p in r], tiles=opt.tiles, pad=0.08, clear=clear)
    for w in first_areas(f.chase):
        for outer, _ in w.rings:
            m.polygon(outer, theme.readable(theme.event_color(w.event)), 28, 2)
    for r in pieces:
        m.line(r, theme.ROUTE, 6)
    if towns:
        m.reserve(0, 0, opt.size[0], opt.top + 150)
        m.reserve(0, opt.size[1] - clear[3] + 20, *opt.size)
        m.towns(towns, 24)
    return m


def _map_page(m: Map, opt: Options, small: str, big: str, legend: list[tuple[str, tuple, str]], credit: str) -> Page:
    img = m.finish()
    theme.gradient(img, 0, opt.top + 200, 235, 0)
    rows = (len(legend) + 1) // 2
    base = opt.size[1] - opt.bottom - 10 - rows * 44
    theme.gradient(img, base - 90, base + 20, 0, 235)
    theme.gradient(img, base + 20, opt.size[1], 235, 245)
    p = Page(opt, img)
    p.title(small, big, 84)
    col = (p.w - 2 * M) // 2
    for i, (shape, color, text) in enumerate(legend):
        x, y = M + (i % 2) * col, base + (i // 2) * 44 + 8
        if shape == "line":
            p.d.line((x, y + 14, x + 34, y + 14), fill=color, width=7)
        elif shape == "area":
            p.d.rectangle((x + 2, y + 2, x + 32, y + 26), fill=(*color, 90), outline=color, width=3)
        elif shape == "triangle":
            p.d.polygon([(x + 5, y + 2), (x + 29, y + 2), (x + 17, y + 26)], fill=color, outline=(255, 255, 255))
        elif shape == "arrow":
            p.d.polygon([(x + 2, y + 4), (x + 32, y + 14), (x + 2, y + 24), (x + 9, y + 14)], fill=color)
        else:
            p.d.ellipse((x + 6, y + 3, x + 28, y + 25), fill=color, outline=(255, 255, 255), width=2)
        draw_text(p.d, (x + 46, y + 14), wrap(text, font(28, "SemiBold"), col - 60, 1)[0], font(28, "SemiBold"), TEXT, "lm")
    p.credit(credit)
    return p


def route_slide(f: Facts, opt: Options) -> Slide | None:
    legend = [("line", theme.ROUTE, f"My route, {f.chase.miles:,.0f} miles")]
    events = {w.event for w in first_areas(f.chase)}
    legend += [("area", theme.readable(theme.event_color(e)), e) for e in sorted(events)][:3]
    m = route_map(f, opt, clear=(0, opt.top + 150, 0, opt.bottom + 60 + 44 * ((len(legend) + 1) // 2)))
    if m is None:
        return None
    p = _map_page(m, opt, "The drive", f"{f.chase.miles:,.0f} miles, {number(f.chase.hours, 1)} hours", legend, m.credit)
    return Slide("route", p.done(), f"Map of the route: {f.chase.miles:,.0f} miles through {', '.join(f.chase.states) or 'the area'}.")


def storm_slide(f: Facts, opt: Options) -> Slide | None:
    """Zoomed in on the storm: its path, the warnings you were in, reports, the surveyed tornado path and your marks."""
    c = f.chase
    polys = first_areas(c)
    last = {w.key: w for w in polys}
    marks = [m for m in c.marks if m.lat is not None and m.lon is not None and (m.lat, m.lon) not in f.hidden]
    reports = [r for r in f.reports if (r.lat, r.lon) not in f.hidden]
    points = [p for w in last.values() for outer, _ in w.rings for p in outer] + [(m.lat, m.lon) for m in marks if m.label] \
        + [p for s in f.data.surveys for p in s.path]
    tornadoes = [r for r in reports if r.category == "tornado"]
    if not last and not f.data.surveys and not tornadoes:
        return None
    points += [(r.lat, r.lon) for r in tornadoes]
    tracks = storm_tracks([p for p in f.data.storm if p.key in last])
    legend: list[tuple[str, tuple, str]] = [("line", theme.ROUTE, "My route")]
    if tracks:
        legend.append(("arrow", theme.STORM, "Storm track (from NWS warnings)"))
    if f.data.surveys:
        legend.append(("line", (255, 70, 70), "Tornado path (NWS survey)"))
    legend += [("area", theme.readable(theme.event_color(e)), e) for e in sorted({w.event for w in last.values()})][:3]
    shown = [r for r in reports if r.category in ("tornado", "hail", "windGust", "windDamage", "funnelCloud", "wallCloud")]
    if any(r.category == "tornado" for r in shown):
        legend.append(("triangle", (255, 60, 60), "Tornado report"))
    if any(r.category == "hail" for r in shown):
        legend.append(("dot", theme.REPORT_COLORS["hail"], "Hail report"))
    if any(r.category in ("funnelCloud", "wallCloud") for r in shown):
        legend.append(("dot", theme.REPORT_COLORS["funnelCloud"], "Funnel or wall cloud report"))
    if any(r.category in ("windGust", "windDamage") for r in shown):
        legend.append(("dot", theme.REPORT_COLORS["windGust"], "Wind report"))
    if marks:
        legend.append(("dot", ACCENT, "My marks"))
    legend = legend[:10]
    rows = (len(legend) + 1) // 2
    m = Map(opt.size, points, tiles=opt.tiles, pad=0.05, clear=(20, opt.top + 160, 20, opt.bottom + 70 + 44 * rows))
    m.reserve(0, 0, opt.size[0], opt.top + 150)
    m.reserve(0, opt.size[1] - opt.bottom - 40 - 44 * rows, *opt.size)
    for w in sorted(last.values(), key=lambda w: w.event == "Tornado Warning"):
        for outer, _ in w.rings:
            m.polygon(outer, theme.readable(theme.event_color(w.event)), 38, 3)
    for r in f.hidden.split(c.path_points):
        m.line(r, theme.ROUTE, 6)
    for t in tracks:
        m.line([(p.lat, p.lon) for p in t], theme.STORM, 6, dashed=True)
        for p in t:
            m.arrow(p.lat, p.lon, p.toward, theme.STORM, 19)
    for s in f.data.surveys:
        m.line(s.path, (255, 70, 70), 9)
    for r in shown:
        if r.category == "tornado":
            m.triangle(r.lat, r.lon, (255, 60, 60))
        else:
            m.dot(r.lat, r.lon, theme.REPORT_COLORS[r.category], 7)
    for k in marks:
        m.dot(k.lat, k.lon, ACCENT, 9)
    named = [k for k in marks if k.label]
    for k in named:
        if k.label == "tornado":
            m.label(k.lat, k.lon, f"{k.label}, {clock(c.local(k.time))}", 25, ACCENT, "Bold", force=True)
    for s in f.data.surveys:
        mid = s.path[len(s.path) // 2]
        m.label(*mid, rating_text(s), 40, (255, 120, 120), "ExtraBold", force=True)
    for t in tracks:
        for p in (t[0], t[-1]):
            m.label(p.lat, p.lon, clock(c.local(p.time)), 24, (255, 170, 195), "Bold")
    for k in named:
        if k.label != "tornado":
            m.label(k.lat, k.lon, f"{k.label}, {clock(c.local(k.time))}", 25, ACCENT, "Bold")
    m.towns(8, 24)
    source = "Warnings and reports: National Weather Service"
    p = _map_page(m, opt, "The intercept", "The storm and my route", legend, f"{m.credit} · {source}")
    return Slide("storm", p.done(), "Map of the storm: the warnings I was in, reports, and my route.")


@dataclass
class Stat:
    value: str
    unit: str
    label: str


def warned_stat(seconds: float) -> Stat:
    parts = duration(seconds).split(" ")
    return Stat(" ".join(parts[:-2]) or parts[0], " ".join(parts[-2:]) if len(parts) > 2 else parts[1], "inside warnings")


def chase_stats(f: Facts) -> list[Stat]:
    c = f.chase
    out = [Stat(f"{c.miles:,.0f}", "mi", "driven"), Stat(number(c.hours, 1), "h", "out chasing")]
    if c.inside:
        tor = sum(i.event == "Tornado Warning" for i in c.inside)
        out.append(Stat(str(len(c.inside)), "", ("warning I was in" if len(c.inside) == 1 else "warnings I was in")
                        + (f" ({tor} tornado)" if tor and tor < len(c.inside) else "")))
        out.append(warned_stat(c.warned_seconds))
    if c.tornadoes:
        out.append(Stat(str(c.tornadoes), "", "tornado seen" if c.tornadoes == 1 else "tornadoes seen"))
    if f.approach:
        a = f.approach
        value = number(a.miles, 1) if a.miles >= 0.1 else "< 0.1"
        out.append(Stat(value, "mi", f"closest to {'the' if len(f.data.surveys) == 1 else 'a'} tornado, {clock(c.local(a.time))}" if a.surveyed else
                        f"closest to a tornado report, {clock(c.local(a.time))}"))
    hail = [r.hail_inches for r in f.reports if r.hail_inches]
    if c.hail:
        out.append(Stat(number(c.hail), "in", "largest hail I logged"))
    elif hail:
        out.append(Stat(number(max(hail)), "in", "largest hail reported nearby"))
    freed = sum(r.get("outcome") == "freed" for r in c.recoveries)
    if freed:
        out.append(Stat(str(freed), "", "stuck driver pulled out" if freed == 1 else "stuck drivers pulled out"))
    chill = [k["windChillF"] for k in c.kestrel if isinstance(k.get("windChillF"), (int, float))]
    if chill and min(chill) <= 20:
        out.append(Stat(number(min(chill), 0), "°F", "lowest wind chill measured"))
    gust = [k["gustMph"] for k in c.kestrel if isinstance(k.get("gustMph"), (int, float))]
    if gust:
        out.append(Stat(number(max(gust), 0), "mph", "top gust measured"))
    if c.states:
        out.append(Stat(str(len(c.states)), "", "state: " + c.states[0] if len(c.states) == 1 else "states: " + ", ".join(c.states)))
    return out


def stats_page(opt: Options, small: str, big: str, stats: list[Stat], note: str = "") -> Image.Image:
    p = Page(opt)
    p.title(small, big)
    stats = stats[:8]
    rows = (len(stats) + 1) // 2
    gap = 24
    bottom = p.h - opt.bottom - (44 if note else 0)
    ch = min(330, (bottom - p.y - gap * (rows - 1)) // max(1, rows))
    cw = (p.w - 2 * M - gap) // 2
    for i, s in enumerate(stats):
        wide = i == len(stats) - 1 and len(stats) % 2 == 1
        x, y = M + (i % 2) * (cw + gap), p.y + (i // 2) * (ch + gap)
        w = p.w - 2 * M if wide else cw
        p.d.rounded_rectangle((x, y, x + w, y + ch), 18, fill=PANEL)
        label_f = font(34, "SemiBold")
        label = wrap(s.label, label_f, w - 56, 2)
        size = min(150, ch - 40 - 38 * len(label))
        unit_f = font(max(34, size // 3), "Bold")
        value_f = theme.fit(s.value, size, w - 64 - theme.width(s.unit, unit_f), "ExtraBold", 40)
        base = y + ch - 30 - 38 * len(label)
        draw_text(p.d, (x + 28, base), s.value, value_f, TEXT, "ls")
        draw_text(p.d, (x + 40 + theme.width(s.value, value_f), base), s.unit, unit_f, ACCENT, "ls")
        for k, ln in enumerate(label):
            draw_text(p.d, (x + 28, base + 12 + 38 * k), ln, label_f, MUTED)
    if note:
        p.credit(note)
    return p.done()


def stats_slide(f: Facts, opt: Options) -> Slide:
    stats = chase_stats(f)
    note = ""
    if f.approach:
        note = ("Tornado distance: my GPS against the NWS survey path, assuming the tornado moved at a steady speed." if f.approach.surveyed else
                "Tornado distance: my GPS against the reported spot, which can be a mile or more off.")
    return Slide("stats", stats_page(opt, "By the numbers", "How the day added up", stats, note),
                 "Stats: " + ", ".join(f"{s.value} {s.unit} {s.label}".replace("  ", " ") for s in stats[:8]) + ".")


def timeline_slide(f: Facts, opt: Options) -> Slide | None:
    if not f.events:
        return None
    p = Page(opt)
    p.title("Storm timeline", "How it played out")
    bottom = p.h - opt.bottom - 40
    time_f, title_f, detail_f = font(34, "Bold"), font(40, "Bold"), font(30, "Medium")
    x_line = M + 176
    x_text = x_line + 44
    room = bottom - p.y
    row = lambda e: 62 + (34 if e.detail else 0)  # noqa: E731
    keep = sorted(f.events, key=lambda e: e.rank)
    left = len(keep)
    while keep and sum(row(e) for e in keep) > room:
        keep.pop()
    left -= len(keep)
    keep.sort(key=lambda e: e.time)
    # What's left over is shared out by how much time passed, so a long quiet stretch looks like one.
    spare = room - sum(row(e) for e in keep)
    waits = [min(3600.0, (b.time - a.time).total_seconds()) for a, b in zip(keep, keep[1:])]
    share = min(spare, max(26, 130 - 16 * len(waits)) * len(waits) + 60) / (sum(waits) or 1)
    y = p.y
    spots = []
    for i, e in enumerate(keep):
        spots.append(y)
        y += row(e) + (waits[i] * share if i < len(waits) else 0)
    if spots:
        p.d.line((x_line, spots[0] + 22, x_line, spots[-1] + 22), fill=LINE, width=5)
    for e, y in zip(keep, spots):
        draw_text(p.d, (x_line - 30, y + 22), clock(f.chase.local(e.time)), time_f, MUTED, "rm")
        r = 13
        if e.mine:
            p.d.ellipse((x_line - r, y + 22 - r, x_line + r, y + 22 + r), fill=BG, outline=ACCENT, width=6)
        else:
            p.d.ellipse((x_line - r, y + 22 - r, x_line + r, y + 22 + r), fill=e.color, outline=BG, width=3)
        color = ACCENT if e.mine else TEXT
        draw_text(p.d, (x_text, y + 22), wrap(e.title, title_f, p.w - M - x_text, 1)[0], title_f, color, "lm")
        if e.detail:
            draw_text(p.d, (x_text, y + 46), wrap(e.detail, detail_f, p.w - M - x_text, 1)[0], detail_f, MUTED)
    notes = []
    if left:
        notes.append(f"{left} smaller {'thing' if left == 1 else 'things'} left out")
    saw = f.chase.tornadoes or any(r.category == "tornado" for r in f.reports)
    if saw and f.data.survey_checked and not f.data.surveys:
        t = f.chase.local(f.data.survey_checked)
        notes.append(f"No NWS survey on file yet (checked {t:%B} {t.day})")
    zone = f.chase.local(f.chase.start).strftime("%Z")
    p.credit(" · ".join([f"Times are {zone}"] + notes))
    return Slide("timeline", p.done(), "Timeline: " + "; ".join(f"{clock(f.chase.local(e.time))} {e.title}" for e in keep) + ".")


def photo_slide(photo: Photo, opt: Options, tz_chase: Chase | None) -> Slide:
    im = ph.open_photo(photo.path)
    img = (ph.whole if opt.whole_photos else ph.fill)(im, opt.size)
    text = photo.caption
    when = ""
    if tz_chase and photo.time and tz_chase.start - timedelta(hours=1) <= photo.time <= tz_chase.end + timedelta(hours=1):
        when = clock(tz_chase.local(photo.time))
    if text or when:
        theme.gradient(img, opt.size[1] - opt.bottom - 150, opt.size[1], 0, 215)
    p = Page(opt, img)
    y = p.h - opt.bottom + 24
    if text:
        for ln in reversed(wrap(text, font(40, "SemiBold"), p.w - 2 * M, 2)):
            draw_text(p.d, (M, y), ln, font(40, "SemiBold"), TEXT, "ls", halo=2)
            y -= 46
    if when:
        draw_text(p.d, (M, y), when, font(34, "Bold"), ACCENT, "ls", halo=2)
    return Slide("photo", p.done(), f"Photo{': ' + text if text else ''}{' at ' + when if when else ''}.")


def build(f: Facts, opt: Options, photos: list[Photo], cover_photo: Photo | None = None) -> list[Slide]:
    first = cover_photo or (photos[0] if photos else None)
    slides = [cover(f, opt, first)]
    slides += [s for s in (route_slide(f, opt), storm_slide(f, opt), stats_slide(f, opt), timeline_slide(f, opt)) if s]
    # A single photo is the cover only; with more, the cover's photo is shown clean as well.
    rest = photos if len(photos) > 1 else []
    room = MAX_SLIDES - len(slides)
    slides += [photo_slide(p, opt, f.chase) for p in rest[:room]]
    return slides
