"""Season Wrapped: the year's chases added up."""

from __future__ import annotations

from collections import Counter

from PIL import Image

from . import photos as ph
from . import theme
from .export import Chase, Season
from .maps import Hidden, Map, heat_color
from .photos import Photo
from .slides import M, MAX_SLIDES, Options, Page, Slide, Stat, photo_slide, state_text, stats_page
from .theme import ACCENT, MUTED, PANEL, TEXT, draw_text, duration, font, number, wrap


def _map(s: Season, opt: Options, clear=(0, 0, 0, 0)) -> tuple[Map, int] | None:
    hidden = Hidden([c.path_points for c in s.chases], opt.hide_miles)
    routes = [hidden.split(c.path_points) for c in s.chases]
    points = [p for r in routes for piece in r for p in piece]
    if not points:
        return None
    m = Map(opt.size, points, tiles=opt.tiles, pad=0.06, clear=clear)
    return m, m.hexes(routes)


def cover(s: Season, opt: Options, photo: Photo | None) -> Slide:
    if photo:
        back = ph.fill(ph.open_photo(photo.path), opt.size)
    else:
        made = _map(s, opt)
        back = made[0].finish() if made else Image.new("RGB", opt.size, PANEL)
    h = opt.size[1]
    theme.gradient(back, int(h * 0.25), int(h * 0.7), 0, 225)
    theme.gradient(back, int(h * 0.7), h, 225, 250)
    p = Page(opt, back)
    y = h - opt.bottom - 560
    draw_text(p.d, (M, y), "CHASE SEASON", font(56, "Bold"), ACCENT)
    draw_text(p.d, (M - 6, y + 40), str(s.year), font(330, "ExtraBold"), TEXT)
    t = s.totals
    line = f"{int(t['chases'])} {'chase' if t['chases'] == 1 else 'chases'}, {t['miles']:,.0f} miles, {t['hours']:,.0f} hours"
    draw_text(p.d, (M, y + 425), line, theme.fit(line, 62, p.w - 2 * M), TEXT)
    if t.get("states"):
        draw_text(p.d, (M, y + 500), wrap(state_text(t["states"]), font(40, "SemiBold"), p.w - 2 * M, 1)[0], font(40, "SemiBold"), MUTED)
    return Slide("cover", p.done(), f"Cover: {s.year} chase season. {line}.")


def totals_slide(s: Season, opt: Options) -> Slide:
    t = s.totals
    out = [Stat(f"{t['miles']:,.0f}", "mi", "driven"), Stat(f"{t['hours']:,.0f}", "h", "out chasing")]
    if t.get("tornadoes"):
        out.append(Stat(str(int(t["tornadoes"])), "", "tornado seen" if t["tornadoes"] == 1 else "tornadoes seen"))
    if t.get("largestHailInches"):
        out.append(Stat(number(t["largestHailInches"]), "in", "largest hail I logged"))
    if t.get("warningsInside"):
        n, tor = int(t["warningsInside"]), int(t.get("tornadoWarningsInside") or 0)
        out.append(Stat(str(n), "", ("warning I was in" if n == 1 else "warnings I was in") + (f" ({tor} tornado)" if tor else "")))
        d = duration(t.get("warningMinutes", 0) * 60).split(" ")
        out.append(Stat(d[0], "h" if d[1] == "h" else "min", "inside warnings"))
    if t.get("states"):
        out.append(Stat(str(len(t["states"])), "", "state" if len(t["states"]) == 1 else "states"))
    freed = sum(r.get("outcome") == "freed" for c in s.chases for r in c.recoveries)
    if freed:
        out.append(Stat(str(freed), "", "stuck driver pulled out" if freed == 1 else "stuck drivers pulled out"))
    elif t.get("marks"):
        out.append(Stat(str(int(t["marks"])), "", "moments marked"))
    return Slide("totals", stats_page(opt, f"{s.year} by the numbers", "The whole season", out),
                 "Season totals: " + ", ".join(f"{x.value} {x.unit} {x.label}".replace("  ", " ") for x in out[:8]) + ".")


def map_slide(s: Season, opt: Options) -> Slide | None:
    made = _map(s, opt, clear=(20, opt.top + 150, 20, opt.bottom + 110))
    if not made:
        return None
    m, top = made
    m.reserve(0, 0, opt.size[0], opt.top + 140)
    m.reserve(0, opt.size[1] - opt.bottom - 90, *opt.size)
    m.towns(10, 26)
    img = m.finish()
    theme.gradient(img, 0, opt.top + 200, 235, 0)
    theme.gradient(img, opt.size[1] - opt.bottom - 200, opt.size[1] - opt.bottom - 60, 0, 235)
    theme.gradient(img, opt.size[1] - opt.bottom - 60, opt.size[1], 235, 245)
    p = Page(opt, img)
    p.title("Where I chased", "Roads I drove", 84)
    y = p.h - opt.bottom - 60
    f = font(28, "SemiBold")
    if top > 1:
        x = M
        draw_text(p.d, (x, y + 14), "1 chase", f, TEXT, "lm")
        x += theme.width("1 chase", f) + 16
        for i in range(120):
            p.d.rectangle((x + i * 2, y + 2, x + i * 2 + 2, y + 26), fill=heat_color(i / 119))
        draw_text(p.d, (x + 256, y + 14), f"{top} chases", f, TEXT, "lm")
    p.credit(m.credit)
    return Slide("map", p.done(), f"Heat map of every road driven while chasing in {s.year}.")


def _name(c: Chase) -> str:
    return c.title.removeprefix("SAMPLE: ")


def top_days(s: Season) -> list[tuple[str, str, Chase]]:
    """(what, how much, which chase): each kind of record that has a winner."""
    out = []

    def best(what: str, key, text) -> None:
        c = max(s.chases, key=key)
        if key(c) > 0:
            out.append((what, text(c), c))

    best("Most miles", lambda c: c.miles, lambda c: f"{c.miles:,.0f} mi")
    best("Longest day", lambda c: c.hours, lambda c: f"{number(c.hours, 1)} h")
    best("Most time in warnings", lambda c: c.warned_seconds, lambda c: duration(c.warned_seconds))
    best("Biggest hail", lambda c: c.hail or 0, lambda c: f'{number(c.hail or 0)}"')
    best("Most tornadoes", lambda c: c.tornadoes, lambda c: str(c.tornadoes))
    chill = lambda c: min((k["windChillF"] for k in c.kestrel if isinstance(k.get("windChillF"), (int, float))), default=99)  # noqa: E731
    cold = min(s.chases, key=chill)
    if chill(cold) <= 20:
        out.append(("Coldest wind chill", f"{number(chill(cold), 0)}°F", cold))
    return out


def days_slide(s: Season, opt: Options) -> Slide | None:
    rows = top_days(s)
    if len(s.chases) < 2 or not rows:
        return None
    p = Page(opt)
    p.title("Top days", "The ones to remember")
    gap = 18
    ch = min(190, (p.h - opt.bottom - p.y - gap * (len(rows) - 1)) // len(rows))
    for i, (what, value, c) in enumerate(rows):
        y = p.y + i * (ch + gap)
        p.d.rounded_rectangle((M, y, p.w - M, y + ch), 18, fill=PANEL)
        mid = y + ch / 2
        vf = theme.fit(value, 84, 330, "ExtraBold")
        room = p.w - 2 * M - 84 - theme.width(value, vf)
        when = c.local(c.start)
        draw_text(p.d, (M + 28, mid - 42), what.upper(), font(28, "Bold"), ACCENT, "lm")
        draw_text(p.d, (M + 28, mid + 2), wrap(_name(c), font(44, "Bold"), room, 1)[0], font(44, "Bold"), TEXT, "lm")
        draw_text(p.d, (M + 28, mid + 44), f"{when:%B} {when.day}", font(30, "Medium"), MUTED, "lm")
        draw_text(p.d, (p.w - M - 28, mid), value, vf, TEXT, "rm")
    return Slide("top days", p.done(), "Top days: " + "; ".join(f"{w}, {v}, {_name(c)}" for w, v, c in rows) + ".")


def months_slide(s: Season, opt: Options) -> Slide | None:
    """Miles driven each month."""
    miles: Counter = Counter()
    count: Counter = Counter()
    for c in s.chases:
        miles[c.local(c.start).month] += c.miles
        count[c.local(c.start).month] += 1
    if len(miles) < 2:
        return None
    p = Page(opt)
    p.title("Through the year", "Miles by month")
    names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    room = p.h - opt.bottom - p.y
    step = room / 12
    top = max(miles.values())
    x0, x1 = M + 92, p.w - M
    f, vf = font(38, "Bold"), font(36, "Bold")
    for i, n in enumerate(names, 1):
        y = p.y + step * (i - 1)
        mid = y + step / 2
        has = miles[i] > 0
        draw_text(p.d, (M, mid), n, f, TEXT if has else (120, 134, 150), "lm")
        if not has:
            p.d.line((x0, mid, x0 + 14, mid), fill=theme.LINE, width=4)
            continue
        text = f"{miles[i]:,.0f} mi, {count[i]} {'chase' if count[i] == 1 else 'chases'}"
        longest = x1 - x0 - 300
        w = max(10, longest * miles[i] / top)
        p.d.rounded_rectangle((x0, mid - step * 0.3, x0 + w, mid + step * 0.3), 6, fill=ACCENT)
        draw_text(p.d, (x0 + w + 16, mid), text, vf, TEXT, "lm")
    return Slide("months", p.done(), "Miles by month: " + ", ".join(f"{names[m - 1]} {miles[m]:,.0f}" for m in sorted(miles)) + ".")


def build(s: Season, opt: Options, photos: list[Photo], cover_photo: Photo | None = None) -> list[Slide]:
    first = cover_photo or (photos[0] if photos else None)
    slides = [cover(s, opt, first)]
    slides += [x for x in (totals_slide(s, opt), map_slide(s, opt), days_slide(s, opt), months_slide(s, opt)) if x]
    rest = photos if len(photos) > 1 else []
    slides += [photo_slide(p, opt, None) for p in rest[: MAX_SLIDES - len(slides)]]
    return slides
