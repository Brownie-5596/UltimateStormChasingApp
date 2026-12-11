# Bundled map resources: where they come from

Shipped inside the app so the base map has labels and icons with no signal.

| Folder | What | Source | License |
|---|---|---|---|
| `styles/` | Map styles Liberty, Positron, Dark, Fiord (MapLibre style JSON), fetched from `https://tiles.openfreemap.org/styles/<name>` on 2026-12-11 | [OpenFreeMap styles](https://github.com/hyperknot/openfreemap-styles) | MIT. Liberty is a fork of OSM Liberty / OSM Bright (code BSD 3-Clause, design CC BY 4.0); Positron is derived from CartoDB Basemaps (code BSD 3-Clause, design CC BY 4.0); Dark and Fiord are OpenMapTiles styles (code BSD 3-Clause, design CC BY 4.0). |
| `glyphs/` | Noto Sans Regular / Bold / Italic label glyphs (SDF `.pbf`), ranges 0–1023, 7680–7935, 8192–8703 | `https://tiles.openfreemap.org/fonts/…` | Noto Sans: SIL Open Font License 1.1 |
| `sprites/` | The `ofm` icon sprite (@1x, @2x) | `https://tiles.openfreemap.org/sprites/ofm_f384/ofm` | Maki icons CC0 1.0; arrow from Wikimedia Commons (public domain) |
| `data/counties.geojson` | County boundaries for ND, SD, NE, MN, IA, KS, MT, WY, CO, MO, WI, OK (simplified to ~40 m, 4 decimals) | U.S. Census Bureau cartographic boundary file `cb_2024_us_county_500k` | Public domain (U.S. Government work) |

Map data shown by the styles: © OpenStreetMap contributors (ODbL), served by OpenFreeMap, schema © OpenMapTiles.
