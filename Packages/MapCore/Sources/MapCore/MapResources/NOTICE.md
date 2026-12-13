# Bundled map resources: where they come from

Shipped inside the app so the base map has labels and icons with no signal.

| Folder | What | Source | License |
|---|---|---|---|
| `styles/` | Map styles Liberty, Positron, Dark, Fiord (MapLibre style JSON), fetched from `https://tiles.openfreemap.org/styles/<name>` on 2026-12-11 | [OpenFreeMap styles](https://github.com/hyperknot/openfreemap-styles) | MIT. Liberty is a fork of OSM Liberty / OSM Bright (code BSD 3-Clause, design CC BY 4.0); Positron is derived from CartoDB Basemaps (code BSD 3-Clause, design CC BY 4.0); Dark and Fiord are OpenMapTiles styles (code BSD 3-Clause, design CC BY 4.0). |
| `glyphs/` | Noto Sans Regular / Bold / Italic label glyphs (SDF `.pbf`), ranges 0–1023, 7680–7935, 8192–8703 | `https://tiles.openfreemap.org/fonts/…` | Noto Sans: SIL Open Font License 1.1 |
| `sprites/` | The `ofm` icon sprite (@1x, @2x) | `https://tiles.openfreemap.org/sprites/ofm_f384/ofm` | Maki icons CC0 1.0; arrow from Wikimedia Commons (public domain) |
| `data/counties.json` | Every county's outline (50 states, DC, Puerto Rico), simplified to ~40 m, for "which county am I in" | U.S. Census Bureau cartographic boundary file `cb_2024_us_county_500k` | Public domain (U.S. Government work) |
| `data/borders.pmtiles` | State, county, NWS office-area and country lines (vector tiles, zooms 0–10), built by `tools/borders/make_borders.py` | Census `cb_2024_us_county_500k`; NWS County Warning Areas `w_16ap26`; Natural Earth `ne_10m_admin_0_boundary_lines_land` | Public domain (U.S. Government work; Natural Earth is public domain) |
| `data/nws-outlines.json` | NWS public zone and county outlines for drawing alerts | NWS shapefiles | Public domain (U.S. Government work) |

Map data shown by the styles: © OpenStreetMap contributors (ODbL), served by OpenFreeMap, schema © OpenMapTiles.
