"""The app's own report and mark icons (spec 20): funnel, wall cloud, rotating wall cloud, shelf cloud, hail,
wind damage, flooding, snow, ground blizzard, sprite, structure and lightning.

Tornado isn't drawn here: "uc.tornado" shows Apple's built-in `tornado` symbol (spec 24; see App/Map/ChaseIcons.swift).

Drawn for this app on a 24 x 24 grid, one color (template images the app tints), filled shapes with a few
round-capped strokes so they still read at map-pin size (13 pt) and look clean on the big mark buttons (40 pt+).

    python make_icons.py            # writes App/Map/ChaseIcons.xcassets and preview.html next to this file

The SVG files inside App/Map/ChaseIcons.xcassets are the sources (Xcode keeps them as vectors). Change a shape here
and run the script again. To make preview.png: open preview.html in a browser and take a screenshot (the pull request
used Playwright: see render_preview.py).
"""
from __future__ import annotations

import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
CATALOG = REPO / "App" / "Map" / "ChaseIcons.xcassets"

# A cloud base with bumps on top and a flat bottom at y = 9.5.
CLOUD = ("M3.4 9.5 C2.1 9.5 1.4 8.2 2.2 7.3 C2.7 6.8 3.4 6.6 4 6.8 C4.1 5 5.6 3.8 7.4 4 "
         "C8.3 2.4 10.1 1.6 11.9 1.9 C13.7 2.2 15.1 3.4 15.5 5 C16.2 4.6 17.1 4.5 17.9 4.8 "
         "C19.3 5.3 20.1 6.6 20 7.9 C21 7.8 22 8.5 22 9.5 Z")
FILL = 'fill="#000"'


def stroke(w: float = 1.7) -> str:
    return f'fill="none" stroke="#000" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"'


ICONS: dict[str, tuple[str, str]] = {
    # name: (what it is, SVG body)
    "uc.funnel": ("Funnel cloud: just a thin, wiggly funnel hanging down, not touching the ground", f"""
<path {FILL} d="M5.4 2 C9.4 2.8 11.8 4.4 12.2 6.8 C12.7 9.8 9 11.2 9 14.6 C9 17.4 12.4 18.4 13.6 21.4 C14 22.2 15.1 21.8 14.9 20.9 C14.2 17.8 11.6 17 11.7 14.8 C11.8 12.2 15.6 10.6 15.4 6.8 C15.3 4.8 16.4 2.8 18.8 2 Z"/>"""),
    "uc.wallcloud": ("Wall cloud: a lowered, flat-bottomed block under the cloud base", f"""
<path {FILL} d="{CLOUD}"/>
<path {FILL} d="M7.6 9 H16.4 V13.6 Q16.4 15 15 15 H9 Q7.6 15 7.6 13.6 Z"/>
<path {stroke(1.6)} d="M4 21 H20"/>"""),
    "uc.wallcloud.rotating": ("Rotating wall cloud: the wall cloud with a curved rotation arrow", f"""
<path {FILL} d="{CLOUD}"/>
<path {FILL} d="M8.1 9 H15.9 V13 Q15.9 14.3 14.6 14.3 H9.4 Q8.1 14.3 8.1 13 Z"/>
<path {stroke(1.7)} d="M18.6 14.6 C19.6 17.8 15.8 19.8 12 19.8 C8.6 19.8 5.4 18.3 5.2 16"/>
<path {FILL} d="M3.2 16.9 L5.1 13.4 L7.3 16.6 Z"/>"""),
    "uc.shelfcloud": ("Shelf cloud: layered shelves sweeping out ahead of the storm, rain behind", f"""
<path {FILL} d="M8.6 7.2 C7.6 5.2 9 3.4 11 3.6 C12 1.6 15 1.2 16.4 3 C18.4 2.2 20.6 3.2 20.8 5 C22 5.2 22.7 6.2 22.6 7.4 Q15 6 8.6 7.2 Z"/>
<path {FILL} d="M22.6 9 Q12.5 7.2 6 9.6 Q5 10.2 4.6 11.2 Q12.5 9 22.6 10.6 Z"/>
<path {FILL} d="M22.6 12.2 Q11 10.4 3.6 13 Q1.4 14 1.2 16.4 Q1.2 17.4 2.2 16.8 Q8 13.8 22.6 14.4 Z"/>
<path {stroke(1.6)} d="M13.4 16 L11.8 21.2 M17.3 15.8 L15.7 21.2 M21.2 15.6 L19.6 21.2"/>"""),
    "uc.hail": ("Hail: stones falling from the cloud", f"""
<path {FILL} d="{CLOUD}"/>
<circle {FILL} cx="7.2" cy="13.6" r="1.9"/>
<circle {FILL} cx="12.2" cy="15.4" r="2.2"/>
<circle {FILL} cx="17.1" cy="13.4" r="1.7"/>
<circle {FILL} cx="9.3" cy="19.6" r="1.6"/>
<circle {FILL} cx="15" cy="20.4" r="1.8"/>"""),
    "uc.winddamage": ("Wind damage: wind tearing part of a roof off a house", f"""
<path {stroke(1.7)} d="M2.5 4.8 H12.2 A2.3 2.3 0 1 0 9.9 2.5"/>
<path {stroke(1.7)} d="M2.5 8.4 H8"/>
<path {FILL} d="M6 14.6 H16.6 V21.4 H6 Z"/>
<path {FILL} d="M3.8 15.2 L11.2 8.6 L14.6 11.6 L13 13 L11.2 11.4 L5.3 16.7 Z"/>
<path {FILL} d="M16.6 6.2 L21 7.9 L20 10.4 L15.6 8.7 Z"/>
<path {stroke(1.5)} d="M2.5 21.8 H21.5"/>"""),
    "uc.flooding": ("Flooding: water over the road up to a house", f"""
<path {FILL} d="M5.5 10 L12 4.2 L18.5 10 L17 10 L17 13.5 L7 13.5 L7 10 Z"/>
<path {stroke(1.8)} d="M2.5 15.6 Q4.4 14 6.3 15.6 T10.1 15.6 T13.9 15.6 T17.7 15.6 T21.5 15.6"/>
<path {stroke(1.8)} d="M2.5 19.8 Q4.4 18.2 6.3 19.8 T10.1 19.8 T13.9 19.8 T17.7 19.8 T21.5 19.8"/>"""),
    "uc.snow": ("Snow: a six-armed snowflake", f"""
<path {stroke(1.8)} d="M12 2.5 V21.5 M3.8 7.25 L20.2 16.75 M3.8 16.75 L20.2 7.25"/>
<path {stroke(1.5)} d="M9.6 3.9 L12 6.1 L14.4 3.9 M9.6 20.1 L12 17.9 L14.4 20.1"/>
<path {stroke(1.5)} d="M4.4 10.3 L7.4 9.3 L6.7 6.2 M19.6 13.7 L16.6 14.7 L17.3 17.8"/>
<path {stroke(1.5)} d="M6.7 17.8 L7.4 14.7 L4.4 13.7 M17.3 6.2 L16.6 9.3 L19.6 10.3"/>"""),
    "uc.groundblizzard": ("Ground blizzard: snow blowing along the ground under a clear sky", f"""
<path {stroke(1.7)} d="M2.5 9.5 H14 A2.3 2.3 0 1 0 11.7 7.2"/>
<path {stroke(1.7)} d="M2.5 13.4 H18.2 A2.3 2.3 0 1 1 15.9 15.7"/>
<path {stroke(1.7)} d="M4.5 17.4 H12"/>
<circle {FILL} cx="18.6" cy="6.6" r="1.2"/>
<circle {FILL} cx="21" cy="10.4" r="1.1"/>
<circle {FILL} cx="8.4" cy="20.2" r="1.1"/>
<circle {FILL} cx="15.4" cy="19.6" r="1.2"/>
<path {stroke(1.5)} d="M2.5 22 H21.5"/>"""),
    "uc.sprite": ("Sprite: a red sprite above a thunderstorm top", f"""
<circle {FILL} cx="12" cy="8.2" r="2.3"/>
<path {stroke(1.5)} d="M12 6 V2.2 M10.4 6.6 L8 3 M13.6 6.6 L16 3"/>
<path {stroke(1.5)} d="M10.6 10 L9 14.2 M12 10.5 V15 M13.4 10 L15 14.2"/>
<path {FILL} d="M2 21.8 C3.2 19.4 5.8 18.6 8 18.9 C9.2 17.2 11.4 16.6 13.4 17.3 C15 16.6 17.6 16.9 18.9 18.5 C20.6 18.6 21.8 19.8 22 21.8 Z"/>"""),
    "uc.structure": ("Structure: a banded, rotating supercell between its anvil and wall cloud", f"""
<path {FILL} d="M2.6 3.9 C4.4 3.1 5.8 3.2 7 2.7 C8 1.4 11 1.3 12.2 2.6 C15.6 2.8 19.6 2.4 23 3.2 C21.2 5 17.4 5.2 15.4 7.2 Q11 8.8 6.6 7.8 C5.8 6 4 5.6 2.6 3.9 Z"/>
<path {FILL} d="M5.4 9.3 Q11.4 10.7 16.4 8.7 Q18.2 9.5 18.5 11.2 Q12.4 13.8 3.8 12.7 Q3.9 10.5 5.4 9.3 Z"/>
<path {FILL} d="M3 14.2 Q12.4 15.4 19.2 12.6 Q20.6 13.8 19.8 15.6 Q13 18.4 3 17.2 Q1.6 15.6 3 14.2 Z"/>
<path {FILL} d="M6.4 19 Q11.4 19.4 15.6 18.4 L14.8 20.8 Q14.4 21.8 13.4 21.8 H8.8 Q7.8 21.8 7.3 20.8 Z"/>"""),
    "uc.lightning": ("Lightning: a bolt", f"""
<path {FILL} d="M14.2 1.8 L5 13.6 H11.1 L9.4 22.2 L19.2 9.6 H13.1 Z"/>"""),
}


def svg(body: str, size: int = 24) -> str:
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 24 24">'
            f'{body.strip()}\n</svg>\n')


def contents(name: str) -> dict:
    return {"images": [{"filename": f"{name}.svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}}


def write_catalog() -> None:
    CATALOG.mkdir(parents=True, exist_ok=True)
    (CATALOG / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    for name, (_, body) in ICONS.items():
        folder = CATALOG / f"{name}.imageset"
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.svg").write_text(svg(body))
        (folder / "Contents.json").write_text(json.dumps(contents(name), indent=2) + "\n")


def write_preview() -> None:
    cells = []
    for name, (what, body) in ICONS.items():
        small = svg(body, 13).replace("#000", "currentColor")
        big = svg(body, 40).replace("#000", "currentColor")
        cells.append(f"""<div class="cell"><div class="row">
<span class="pin">{small}</span><span class="plain">{small}</span><span class="button">{big}</span></div>
<b>{name.removeprefix('uc.')}</b><small>{what}</small></div>""")
    grid = "\n".join(cells)
    html = f"""<!DOCTYPE html><html><head><meta charset="utf-8"><title>Ultimate Chase icons</title><style>
body {{ margin: 0; font: 13px -apple-system, Helvetica, Arial, sans-serif; }}
.theme {{ padding: 16px 20px; }} .light {{ background: #fff; color: #1c1c1e; }} .dark {{ background: #1c1c1e; color: #f2f2f7; }}
h2 {{ margin: 0 0 10px; font-size: 15px; }}
.grid {{ display: grid; grid-template-columns: repeat(7, 150px); gap: 12px; }}
.cell {{ display: flex; flex-direction: column; gap: 3px; }} .cell small {{ opacity: .65; font-size: 10px; line-height: 1.25; }}
.row {{ display: flex; align-items: center; gap: 10px; height: 64px; }}
.pin {{ width: 22px; height: 22px; border-radius: 11px; background: #FF9500; color: #fff; display: flex;
        align-items: center; justify-content: center; border: 1.5px solid #fff; box-shadow: 0 0 0 .5px #0006; }}
.plain {{ display: flex; }}
.button {{ width: 64px; height: 56px; border-radius: 12px; background: rgba(120,120,128,.16); display: flex;
           align-items: center; justify-content: center; color: #0A84FF; }}
</style></head><body>
<div class="theme light"><h2>Light mode · map pin (13 pt on a 22 pt pin) · 13 pt plain · 40 pt mark button · (tornado is Apple's own symbol: only an iPad or iPhone can show it)</h2><div class="grid">{grid}</div></div>
<div class="theme dark"><h2>Dark mode</h2><div class="grid">{grid}</div></div>
</body></html>"""
    (HERE / "preview.html").write_text(html)


if __name__ == "__main__":
    write_catalog()
    write_preview()
    print(f"{len(ICONS)} icons -> {CATALOG.relative_to(REPO)} and {(HERE / 'preview.html').relative_to(REPO)}")
