"""Maps for the recap: public-domain backgrounds from USGS, county and state lines from the Census Bureau, all drawn here.

Without an internet connection the background is plain and the lines and towns still draw (their files come with the
tool). OpenStreetMap's tile server is not used: its rules don't allow scripts like this one.
"""

from __future__ import annotations

import csv
import gzip
import io
import json
import math
import os
from collections import Counter
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageEnhance, ImageOps

from . import theme
from .export import miles_between

DATA = Path(__file__).resolve().parent / "data"
TILES = "https://basemap.nationalmap.gov/arcgis/rest/services/{service}/MapServer/tile/{z}/{y}/{x}"
STYLES = {"imagery": "USGSImageryOnly", "topo": "USGSTopo", "relief": "USGSShadedReliefOnly", "plain": ""}
CREDIT_TILES = "Map: USGS The National Map"
CREDIT_LINES = "Borders: U.S. Census Bureau"
MAX_TILES = 60


def tile_cache() -> Path:
    base = os.environ.get("LOCALAPPDATA") or os.environ.get("XDG_CACHE_HOME") or str(Path.home() / ".cache")
    return Path(base) / "chasemedia" / "tiles"


def world(lat: float, lon: float) -> tuple[float, float]:
    """Web Mercator, 0..1 across the world."""
    s = math.sin(math.radians(max(-85.0, min(85.0, lat))))
    return (lon + 180) / 360, 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)


def unworld(x: float, y: float) -> tuple[float, float]:
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y)))), x * 360 - 180


class Tiles:
    """USGS map tiles, kept on disk so making the recap again doesn't download them again."""

    def __init__(self, style: str = "imagery", offline: bool = False, fetch=None):
        self.service = STYLES[style]
        self.offline = offline
        self._get = fetch
        self.failed = 0
        self.used = 0

    def _download(self, url: str) -> bytes | None:
        if self._get is None:
            import requests

            s = requests.Session()
            s.headers["User-Agent"] = "chasemedia-wrapped/1.0 (personal map images)"

            def get(u: str) -> bytes | None:
                try:
                    r = s.get(u, timeout=20)
                    return r.content if r.status_code == 200 else None
                except requests.RequestException:
                    return None

            self._get = get
        return self._get(url)

    def tile(self, z: int, x: int, y: int) -> Image.Image | None:
        if not self.service:
            return None
        path = tile_cache() / self.service / str(z) / str(x) / f"{y}.jpg"
        data = path.read_bytes() if path.is_file() else None
        if data is None and not self.offline and self.failed < 3:
            data = self._download(TILES.format(service=self.service, z=z, x=x, y=y))
            if data is None:
                self.failed += 1
            else:
                try:
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(data)
                except OSError:
                    pass
        if data is None:
            return None
        try:
            im = Image.open(io.BytesIO(data)).convert("RGB")
        except OSError:
            return None
        self.used += 1
        return im


@lru_cache(maxsize=1)
def borders() -> dict:
    with gzip.open(DATA / "borders.json.gz", "rt", encoding="utf-8") as f:
        return json.load(f)


@lru_cache(maxsize=1)
def places() -> list[tuple[str, str, float, float, float]]:
    """(name, state, lat, lon, land area in square miles), from the Census Bureau's 2024 Gazetteer."""
    with open(DATA / "places.csv", newline="", encoding="utf-8") as f:
        return [(r["name"], r["state"], float(r["lat"]), float(r["lon"]), float(r["land_sq_mi"])) for r in csv.DictReader(f)]


class Map:
    """A map image being drawn. Everything is drawn at twice the size and shrunk at the end, for smooth lines."""

    SS = 2

    def __init__(self, size: tuple[int, int], points: list[tuple[float, float]], pad: float = 0.1, tiles: Tiles | None = None,
                 min_miles: float = 12, clear: tuple[int, int, int, int] = (0, 0, 0, 0)):
        """``clear`` is the left, top, right and bottom room kept free of ``points`` (for a title, say)."""
        self.size = size
        w, h = size[0] * self.SS, size[1] * self.SS
        left, top, right, bottom = (c * self.SS for c in clear)
        xs, ys = zip(*(world(*p) for p in points))
        lat, _ = unworld(0.5, (min(ys) + max(ys)) / 2)
        least = min_miles / (24901.0 * math.cos(math.radians(lat)))
        room_w, room_h = (w - left - right) * (1 - 2 * pad), (h - top - bottom) * (1 - 2 * pad)
        self.scale = min(room_w / max(max(xs) - min(xs), least), room_h / max(max(ys) - min(ys), least))
        cx, cy = left + (w - left - right) / 2, top + (h - top - bottom) / 2
        self.x0 = (min(xs) + max(xs)) / 2 - cx / self.scale
        self.y0 = (min(ys) + max(ys)) / 2 - cy / self.scale
        self.img = Image.new("RGB", (w, h), theme.PANEL)
        self.taken: list[tuple[float, float, float, float]] = []
        self.has_tiles = self._background(tiles) if tiles else False
        self.d = ImageDraw.Draw(self.img, "RGBA")
        self._lines()

    def xy(self, lat: float, lon: float) -> tuple[float, float]:
        x, y = world(lat, lon)
        return (x - self.x0) * self.scale, (y - self.y0) * self.scale

    @property
    def bounds(self) -> tuple[float, float, float, float]:
        """south, west, north, east"""
        n, w = unworld(self.x0, self.y0)
        s, e = unworld(self.x0 + self.img.width / self.scale, self.y0 + self.img.height / self.scale)
        return s, w, n, e

    def _background(self, tiles: Tiles) -> bool:
        w, h = self.img.size
        z = max(3, min(13, math.ceil(math.log2(self.scale / 256) - 0.6)))
        while True:
            n = 2 ** z
            x1, x2 = int(self.x0 * n), int((self.x0 + w / self.scale) * n)
            y1, y2 = int(self.y0 * n), int((self.y0 + h / self.scale) * n)
            if (x2 - x1 + 1) * (y2 - y1 + 1) <= MAX_TILES or z <= 3:
                break
            z -= 1
        mosaic = Image.new("RGB", ((x2 - x1 + 1) * 256, (y2 - y1 + 1) * 256), (90, 90, 90))
        got = 0
        for x in range(x1, x2 + 1):
            for y in range(y1, y2 + 1):
                t = tiles.tile(z, x, y)
                if t is not None:
                    mosaic.paste(t.resize((256, 256)) if t.size != (256, 256) else t, ((x - x1) * 256, (y - y1) * 256))
                    got += 1
        if got < (x2 - x1 + 1) * (y2 - y1 + 1):  # a map with holes looks broken: use the plain one instead
            return False
        k = 256 * n
        box = (self.x0 * k - x1 * 256, self.y0 * k - y1 * 256, (self.x0 + w / self.scale) * k - x1 * 256, (self.y0 + h / self.scale) * k - y1 * 256)
        im = mosaic.resize((w, h), Image.BICUBIC, box=box)
        gray = ImageOps.autocontrast(ImageOps.grayscale(im), cutoff=1)
        if tiles.service == STYLES["topo"]:
            gray = ImageOps.invert(gray)
        im = Image.blend(ImageOps.colorize(gray, (8, 12, 18), (120, 134, 150)), ImageEnhance.Brightness(im).enhance(0.42), 0.35)
        self.img = im
        return True

    def _seen(self, ring) -> bool:
        s, w, n, e = self.bounds
        return any(True for _ in ring) and max(p[0] for p in ring) >= w and min(p[0] for p in ring) <= e and \
            max(p[1] for p in ring) >= s and min(p[1] for p in ring) <= n

    def _lines(self) -> None:
        for ring in borders()["counties"]:
            if self._seen(ring):
                self.d.line([self.xy(y, x) for x, y in ring], fill=(200, 212, 226, 70), width=self.SS)
        for line in borders()["states"]:
            if self._seen(line):
                self.d.line([self.xy(y, x) for x, y in line], fill=(225, 233, 242, 170), width=2 * self.SS, joint="curve")

    # -- things on the map ------------------------------------------------------------------

    def polygon(self, ring: list[tuple[float, float]], color, alpha: int = 45, width: int = 3) -> None:
        pts = [self.xy(*p) for p in ring]
        self.d.polygon(pts, fill=(*color, alpha))
        self.d.line(pts + pts[:2], fill=(*color, 235), width=width * self.SS, joint="curve")

    def line(self, pts: list[tuple[float, float]], color, width: int = 5, edge: bool = True, dashed: bool = False) -> None:
        xy = [self.xy(*p) for p in pts]
        if len(xy) < 2:
            return
        if dashed:
            on = 16 * self.SS
            run = 0.0
            for (xa, ya), (xb, yb) in zip(xy, xy[1:]):
                leg = math.hypot(xb - xa, yb - ya)
                done = 0.0
                while done < leg:
                    step = min(on - run % on, leg - done)
                    if int(run // on) % 2 == 0:
                        f1, f2 = done / leg, (done + step) / leg
                        self.d.line([(xa + (xb - xa) * f1, ya + (yb - ya) * f1), (xa + (xb - xa) * f2, ya + (yb - ya) * f2)],
                                    fill=(*color, 255), width=width * self.SS)
                    done += step
                    run += step + 1e-6
            return
        if edge:
            self.d.line(xy, fill=(*theme.BG, 200), width=(width + 4) * self.SS, joint="curve")
        self.d.line(xy, fill=(*color, 255), width=width * self.SS, joint="curve")

    def dot(self, lat: float, lon: float, color, radius: int = 9, ring=(255, 255, 255)) -> None:
        x, y = self.xy(lat, lon)
        r = radius * self.SS
        self.d.ellipse((x - r, y - r, x + r, y + r), fill=(*color, 255), outline=(*ring, 255), width=2 * self.SS)
        self.taken.append((x - r, y - r, x + r, y + r))

    def triangle(self, lat: float, lon: float, color, radius: int = 13) -> None:
        """Pointing down: the usual tornado report symbol."""
        x, y = self.xy(lat, lon)
        r = radius * self.SS
        self.d.polygon([(x - r, y - r * 0.8), (x + r, y - r * 0.8), (x, y + r)], fill=(*color, 255), outline=(255, 255, 255, 255), width=2 * self.SS)
        self.taken.append((x - r, y - r, x + r, y + r))

    def arrow(self, lat: float, lon: float, toward: float, color, size: int = 18) -> None:
        x, y = self.xy(lat, lon)
        a, s = math.radians(toward), size * self.SS
        tip = lambda ang, r: (x + math.sin(a + ang) * r, y - math.cos(a + ang) * r)  # noqa: E731
        self.d.polygon([tip(0, s), tip(2.5, s * 0.8), tip(math.pi, s * 0.35), tip(-2.5, s * 0.8)], fill=(*color, 255),
                       outline=(*theme.BG, 255), width=self.SS)

    def label(self, lat: float, lon: float, text: str, size: int = 26, color=theme.TEXT, weight: str = "SemiBold", force: bool = False,
              gap: int = 14) -> bool:
        """Text next to a point, on whichever side is free. Skipped when nothing is free (unless ``force``)."""
        x, y = self.xy(lat, lon)
        f = theme.font(size * self.SS, weight)
        w, h, g = theme.width(text, f), size * self.SS, gap * self.SS
        W, H = self.img.size
        edge = 56 * self.SS  # Instagram's grid trims the sides
        for bx, by in ((x + g, y - h / 2), (x - g - w, y - h / 2), (x - w / 2, y - g - h), (x - w / 2, y + g)):
            box = (bx - 4, by - 2, bx + w + 4, by + h + 2)
            inside = box[0] > edge and box[1] > edge and box[2] < W - edge and box[3] < H - edge
            if inside and not any(box[0] < t[2] and box[2] > t[0] and box[1] < t[3] and box[3] > t[1] for t in self.taken):
                break
        else:
            if not force:
                return False
            bx, by = min(max(edge, x + g), W - w - edge), min(max(edge, y - h / 2), H - h - edge)
            box = (bx, by, bx + w, by + h)
        self.taken.append(box)
        theme.draw_text(self.d, (bx, by + h / 2), text, f, color, "lm", halo=3 * self.SS)
        return True

    def reserve(self, x1: float, y1: float, x2: float, y2: float) -> None:
        """Keep labels out of this part of the picture (in final pixels)."""
        self.taken.append((x1 * self.SS, y1 * self.SS, x2 * self.SS, y2 * self.SS))

    def towns(self, count: int = 12, size: int = 22) -> None:
        s, w, n, e = self.bounds
        here = sorted((p for p in places() if s < p[2] < n and w < p[3] < e), key=lambda p: -p[4])
        drawn: list[tuple[float, float]] = []
        far = 0.13 * self.img.width
        for name, _, lat, lon, _ in here:
            if len(drawn) >= count:
                break
            x, y = self.xy(lat, lon)
            if any(math.hypot(x - a, y - b) < far for a, b in drawn):
                continue
            if self.label(lat, lon, name, size, (214, 223, 233), "Medium", gap=8):
                r = 3 * self.SS
                self.d.ellipse((x - r, y - r, x + r, y + r), fill=(214, 223, 233, 255))
                drawn.append((x, y))

    def hexes(self, chases: list[list[list[tuple[float, float]]]], radius: int = 13) -> int:
        """A heat map: hexagons colored by how many chases came through (each chase is a list of route pieces, and a
        road driven out and back on one chase counts once). Returns the highest count."""
        r = radius * self.SS
        counts: Counter = Counter()
        for pieces in chases:
            cells = set()
            for piece in pieces:
                xy = [self.xy(*p) for p in piece]
                for (xa, ya), (xb, yb) in zip(xy, xy[1:]):
                    steps = max(1, int(math.hypot(xb - xa, yb - ya) / (r / 2)))
                    for i in range(steps + 1):
                        cells.add(_hex_at(xa + (xb - xa) * i / steps, ya + (yb - ya) * i / steps, r))
            counts.update(cells)
        top = max(counts.values(), default=0)
        for (q, s), n in counts.items():
            x, y = r * math.sqrt(3) * (q + s / 2), r * 1.5 * s
            f = 0.5 if top <= 1 else (n - 1) / (top - 1)
            pts = [(x + (r - 1) * math.sin(math.pi / 3 * k), y + (r - 1) * math.cos(math.pi / 3 * k)) for k in range(6)]
            self.d.polygon(pts, fill=(*heat_color(f), 225))
        return top

    def finish(self) -> Image.Image:
        return self.img.resize(self.size, Image.LANCZOS)

    @property
    def credit(self) -> str:
        return f"{CREDIT_TILES} · {CREDIT_LINES}" if self.has_tiles else f"Map: {CREDIT_LINES.split(': ')[1]}"


def heat_color(f: float) -> tuple[int, int, int]:
    """Dark orange (once) to pale yellow (most often)."""
    stops = [(176, 74, 30), (240, 140, 40), (255, 236, 170)]
    f = max(0.0, min(1.0, f)) * (len(stops) - 1)
    i = min(int(f), len(stops) - 2)
    a, b = stops[i], stops[i + 1]
    return tuple(round(a[k] + (b[k] - a[k]) * (f - i)) for k in range(3))  # type: ignore[return-value]


def _hex_at(x: float, y: float, r: float) -> tuple[int, int]:
    q, s = (math.sqrt(3) / 3 * x - y / 3) / r, (2 / 3 * y) / r
    c = -q - s
    rq, rs, rc = round(q), round(s), round(c)
    dq, ds, dc = abs(rq - q), abs(rs - s), abs(rc - c)
    if dq > ds and dq > dc:
        rq = -rs - rc
    elif ds > dc:
        rs = -rq - rc
    return rq, rs


# --------------------------------------------------------------------------------------------
# Keeping home off the map
# --------------------------------------------------------------------------------------------

GRID = 0.04  # degrees


class Hidden:
    """The areas around where chases start and end, left off every map.

    The hidden circle is centered on a rounded spot, not the exact one: otherwise the ends of the drawn routes would
    all sit on a circle with home in the middle.
    """

    def __init__(self, routes: list[list[tuple[float, float]]], miles: float):
        self.miles = miles
        self.spots: list[tuple[float, float]] = []
        if miles <= 0:
            return
        for r in routes:
            for lat, lon in ([r[0], r[-1]] if r else []):
                spot = (round(lat / GRID) * GRID, round(lon / GRID) * GRID)
                if spot not in self.spots:
                    self.spots.append(spot)

    def __contains__(self, p: tuple[float, float]) -> bool:
        # Rounding moves the center by up to 1.7 miles, so that much is added to always hide at least ``miles``.
        return any(abs(p[0] - s[0]) < 1 and miles_between(p[0], p[1], *s) <= self.miles + 1.7 for s in self.spots)

    def split(self, route: list[tuple[float, float]]) -> list[list[tuple[float, float]]]:
        """The pieces of the route that may be shown."""
        out: list[list[tuple[float, float]]] = [[]]
        for p in route:
            if p in self:
                if out[-1]:
                    out.append([])
            else:
                out[-1].append(p)
        return [r for r in out if len(r) > 1]
