# 01 — Map engine, imagery and layer system

**Goal:** replace the Apple Maps screen with a MapLibre map that every map module (03, 08, 09, 10) adds layers to.

**Owns:** `App/Map/`, `Packages/MapCore/`. Replaces the Map tab view left as a seam by spec 00.

## Map
- MapLibre Native for iOS via Swift Package Manager (`maplibre-gl-native-distribution`).
- Keep everything the current map shows: warning polygons, storm reports, MDs, chasers and spotters, monitoring area,
  tap-a-county for scanners. Reuse StormRadioCore's data; only the drawing changes.
- User location with heading; follow mode; north-up / heading-up; a "where am I relative to the storm" quick button.
- Smooth on a 13" iPad; usable one-handed on iPhone.

## Base maps and imagery (switcher in the map's layer menu)
- **Imagery:**
  - USGS Imagery Only (NAIP-based, public domain, no key) — default.
  - Esri World Imagery — needs a free ArcGIS developer API key entered in Settings (store in the Keychain). Hide
    the option until a key is entered. Respect its terms (attribution; no bulk offline export of that layer).
  - Room for more sources with keys (MapTiler, Mapbox) — a list in code, so adding one is a few lines.
- **Vector base map** (roads, towns, labels) from a free provider (research sweep confirms which), shown alone or as
  labels on top of imagery. Hillshade option.
- Opacity slider for imagery; dark style for night chasing.

## Layer system (MapCore + App/Map)
- A `MapLayerModule` protocol: id, name, group (Roads / Hazards / Places / Tools / Weather), icon, sources (GeoJSON,
  vector PMTiles, raster), style layers, legend, settings, tap handler (shows a detail card), and optional "alerts while
  driving" hook (e.g. "railroad crossing in 0.5 mi").
- Layer menu grouped by category with toggles, saved per profile (Chase / Home / Winter…).
- **Presets**: one tap for "Chase", "Winter", "Night photo" layer sets.
- Detail cards: one consistent card style for anything tapped.
- An "ahead of me" helper: given the GPS track and heading, which features are on the road ahead within X miles.
  Modules use it for driving alerts.

## Offline
- Download manager: pick states (ND, SD, NE, MN, IA, KS to start) → downloads each layer module's PMTiles files for
  that state from this repo's GitHub releases (format and naming defined here and in spec 03), plus base map data for
  the state if the provider allows it.
- Shows size, date and update available; works over Wi-Fi only by default.
- Map works with no signal using downloaded files; imagery shows what's cached.

## Done when
- The Map tab runs on MapLibre with the old overlays, the imagery switcher and the layer menu.
- A sample module (e.g. county lines from a bundled GeoJSON) proves the layer protocol, detail card and ahead-of-me alert.
- The download manager downloads and loads a test PMTiles file from a GitHub release.
- `docs/ARCHITECTURE.md` has a "Map layers" section other sessions can follow.

## Status
_Not started._
