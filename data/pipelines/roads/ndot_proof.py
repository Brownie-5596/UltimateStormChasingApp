"""TEMPORARY (spec 22 proof): are NDOT's county maps vector? Downloads three counties and writes a report, page
renders and legend crops to out/roads/ndot-proof/. Removed once the real source (ndot_county.py) is in."""
from __future__ import annotations

import json
import logging
import re
from collections import Counter
from html.parser import HTMLParser
from urllib.parse import urljoin

import pymupdf

from factory import http
from factory.pipeline import BuildContext, Output

log = logging.getLogger("pipeline")

INDEX = "https://dot.nebraska.gov/travel/map-library/county/"
PROOF = ["sarp", "cust", "hall"]
LEGEND_WORDS = ["Primitive", "Unimproved", "Gravel", "Crushed", "Asphalt", "Bituminous", "Concrete", "Brick",
                "Surface", "Legend", "LEGEND", "Interstate", "Scale", "SCALE", "Miles", "MILES"]


class _Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links: list[tuple[str, str]] = []
        self._href = None
        self._text = []

    def handle_starttag(self, tag, attrs):
        if tag == "a":
            self._href = dict(attrs).get("href")
            self._text = []

    def handle_data(self, data):
        if self._href is not None:
            self._text.append(data)

    def handle_endtag(self, tag):
        if tag == "a" and self._href is not None:
            self.links.append((self._href, " ".join("".join(self._text).split())))
            self._href = None


def _style_key(d: dict) -> tuple:
    c = d.get("color")
    f = d.get("fill")
    return (d.get("type"), tuple(round(x, 2) for x in c) if c else None, round(d.get("width") or 0, 2),
            d.get("dashes"), tuple(round(x, 2) for x in f) if f else None)


def _touches(r, band) -> bool:
    r = pymupdf.Rect(r)
    return r.x1 >= band.x0 and r.x0 <= band.x1 and r.y1 >= band.y0 and r.y0 <= band.y1


def _path_len(d: dict) -> float:
    n = 0.0
    for it in d["items"]:
        if it[0] == "l":
            n += abs(it[2] - it[1])
        elif it[0] == "c":
            n += abs(it[4] - it[1])
        elif it[0] == "re":
            n += 2 * (it[1].width + it[1].height)
    return n


def probe_pdf(path, outdir, name) -> dict:
    doc = pymupdf.open(path)
    rep: dict = {"pages": doc.page_count, "metadata": doc.metadata, "size_mb": round(path.stat().st_size / 1e6, 2)}
    page = doc[0]
    rep["rect"] = list(page.rect)
    rep["rotation"] = page.rotation
    # Geo-registration in the PDF itself (GeoPDF / ISO 32000 measure dictionaries)?
    raw = doc.xref_object(page.xref, compressed=True)
    rep["page_dict"] = raw[:1500]
    rep["has_VP"] = "/VP" in raw
    rep["has_LGIDict"] = "/LGIDict" in raw
    geo = []
    for x in range(1, min(doc.xref_length(), 200000)):
        try:
            o = doc.xref_object(x, compressed=True)
        except Exception:  # noqa: BLE001
            continue
        if "/GPTS" in o or "/LGIDict" in o or "/Measure" in o or "PROJCS" in o or "/GCS" in o:
            geo.append(o[:2000])
            if len(geo) > 6:
                break
    rep["geo_objects"] = geo
    # Pictures on the page.
    imgs = []
    for info in page.get_image_info():
        b = pymupdf.Rect(info["bbox"])
        imgs.append({"bbox": [round(v) for v in b], "w": info["width"], "h": info["height"],
                     "page_share": round(b.get_area() / page.rect.get_area(), 3)})
    rep["images"] = imgs[:40]
    rep["image_count"] = len(imgs)
    # Vector paths and their styles.
    drawings = page.get_drawings()
    rep["drawings"] = len(drawings)
    by_style: Counter = Counter()
    length_by_style: Counter = Counter()
    for d in drawings:
        k = _style_key(d)
        by_style[k] += 1
        length_by_style[k] += _path_len(d)
    rep["styles"] = [{"style": list(map(str, k)), "count": by_style[k], "length_pt": round(length_by_style[k])}
                     for k, _ in length_by_style.most_common(80)]
    # Text: legend labels with the paths drawn just left of them (the legend symbols).
    words = page.get_text("words")
    rep["word_count"] = len(words)
    legend = []
    for phrase in ["Primitive Road", "Unimproved Road", "Gravel or Crushed Rock", "Asphalt", "Bituminous", "Concrete",
                   "Brick", "Graded", "Interstate", "Divided"]:
        for r in page.search_for(phrase):
            band = pymupdf.Rect(r.x0 - 120, r.y0 - 4, r.x0 - 1, r.y1 + 4)
            near = [d for d in drawings if _touches(d["rect"], band)]
            legend.append({"phrase": phrase, "at": [round(v, 1) for v in r],
                           "symbols": [{"style": list(map(str, _style_key(d))), "rect": [round(v, 1) for v in d["rect"]],
                                        "items": [str(i[0]) for i in d["items"]][:12], "fill_op": d.get("fill_opacity"),
                                        "line_cap": str(d.get("lineCap")), "layer": d.get("layer"),
                                        "seqno": d.get("seqno")}
                                       for d in near[:12]]})
            # Legend crop at 200 dpi.
            clip = pymupdf.Rect(r.x0 - 200, r.y0 - 150, r.x1 + 250, r.y1 + 150) & page.rect
            if phrase == "Gravel or Crushed Rock":
                page.get_pixmap(dpi=200, clip=clip).save(outdir / f"{name}-legend.png")
    rep["legend"] = legend
    # Coordinate-looking text (latitude / longitude ticks, township / range labels).
    coord = [w for w in words if re.search(r"[°º'′]|^\d{2,3}$|^T\d+N$|^R\d+[EW]$|^\d{2}\s?[°º]", w[4])]
    rep["coord_words"] = [[round(w[0], 1), round(w[1], 1), w[4]] for w in coord[:300]]
    rep["coord_word_count"] = len(coord)
    rep["sample_words"] = [[round(w[0]), round(w[1]), w[4]] for w in words[:: max(1, len(words) // 300)]]
    # Optional content (layers) the map was drawn with.
    try:
        rep["layers"] = doc.layer_ui_configs()[:80]
    except Exception as e:  # noqa: BLE001
        rep["layers"] = str(e)
    # Renders: whole page (small) and a 4-inch crop from the middle at 200 dpi.
    page.get_pixmap(dpi=40).save(outdir / f"{name}-page.png")
    c = page.rect
    mid = pymupdf.Rect(c.x0 + c.width * 0.45, c.y0 + c.height * 0.45, c.x0 + c.width * 0.45 + 288, c.y0 + c.height * 0.45 + 288)
    page.get_pixmap(dpi=200, clip=mid).save(outdir / f"{name}-middle.png")
    # The four corners at 100 dpi (tick labels, title block).
    for tag, (fx, fy) in {"nw": (0, 0), "se": (1, 1)}.items():
        x0 = c.x0 + fx * (c.width - 432)
        y0 = c.y0 + fy * (c.height - 432)
        page.get_pixmap(dpi=100, clip=pymupdf.Rect(x0, y0, x0 + 432, y0 + 432)).save(outdir / f"{name}-{tag}.png")
    # A dump of the drawings inside the middle crop (to see how one road is drawn).
    rep["middle_drawings"] = [{"style": list(map(str, _style_key(d))), "rect": [round(v, 1) for v in d["rect"]],
                               "items": [[str(i[0])] + [str(v) for v in i[1:]] for i in d["items"]][:6],
                               "seqno": d.get("seqno"), "layer": d.get("layer")}
                              for d in drawings if _touches(d["rect"], mid)][:400]
    return rep


def proof(ctx: BuildContext) -> list[Output]:
    outdir = ctx.out / "ndot-proof"
    outdir.mkdir(parents=True, exist_ok=True)
    try:
        html = http.get(INDEX, tries=3, timeout=40).text
    except RuntimeError as e:
        log.warning("County map page unreachable: %s", e)
        html = ""
    (outdir / "index.html").write_text(html)
    m = re.search(r"data-mapfiles-url='([^']+)'", html)
    api = urljoin(INDEX, m.group(1)) if m else urljoin(INDEX, "/api/Media/GetFilteredMediaGrid?id=9195")
    texts = [html]
    for name, u in [("FilteredMap.js", urljoin(INDEX, "/scripts/NDOTScripts/FilteredMap.js")), ("api.txt", api)]:
        try:
            t = http.get(u, tries=2, timeout=40).text
        except RuntimeError as e:
            log.warning("GET %s failed: %s", u, e)
            continue
        (outdir / name).write_text(t)
        log.info("%s: %d bytes, starts %r", u, len(t), t[:300])
        texts.append(t)
    found = set()
    for t in texts:
        for h in re.findall(r"""[\w/:.\-]*?/media/[A-Za-z0-9]+/[^"'\s<>]+?\.pdf""", t, re.I):
            found.add(urljoin(INDEX, h.replace("\\/", "/")))
    found.add("https://dot.nebraska.gov/media/cdkpc2fp/cntysarp.pdf")
    pdfs = [(u, "") for u in sorted(found)]
    (outdir / "pdfs.json").write_text(json.dumps(sorted(found), indent=0))
    log.info("County map PDFs found: %d", len(pdfs))
    for u, _ in pdfs[:200]:
        log.info("  %s", u)
    for code in PROOF:
        hits = [u for u, _ in pdfs if f"cnty{code}" in u.lower()]
        if not hits:
            log.warning("No PDF for %s", code)
            continue
        for k, u in enumerate(hits[:3]):
            name = f"{code}{k or ''}"
            dest = ctx.cache(f"ndot/{name}.pdf")
            try:
                http.download(u, dest, tries=3)
            except RuntimeError as e:
                log.warning("Download %s failed: %s", u, e)
                continue
            rep = probe_pdf(dest, outdir, name)
            rep["url"] = u
            (outdir / f"{name}.json").write_text(json.dumps(rep, indent=1, default=str))
            log.info("%s: %s pages, %s MB, %d drawings, %d images (largest page share %s), %d words, %d coord words, "
                     "geo objects %d", name, rep["pages"], rep["size_mb"], rep["drawings"], rep["image_count"],
                     max([i["page_share"] for i in rep["images"]] or [0]), rep["word_count"],
                     rep["coord_word_count"], len(rep["geo_objects"]))
            for s in rep["styles"][:25]:
                log.info("   style %s ×%d, %d pt", s["style"], s["count"], s["length_pt"])
    return []
