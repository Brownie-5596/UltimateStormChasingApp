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
**Built (branch `feat/01-map-engine`).** What's in it:
- Map tab on MapLibre Native 7.1 (SPM). The old map's overlays are layers: warnings (same 150-alert limit and
  out-of-range option), MDs under 4 hours old, storm reports, followed chasers and nearby spotters (same refresh loop),
  monitoring area and fixed point, and tap-for-scanners (bundled county shapes first, NWS lookup as fallback).
- Big map buttons: layers, follow / heading-up / off, north up, "where am I relative to the storm" (one-line summary,
  then the alert and you fitted on screen) and offline maps.
- Imagery switcher: USGS Imagery Only (default; sharper NAIP above zoom 16), USGS Topo, Esri World Imagery once a key
  is saved in Settings › Map (Keychain, never exported; attribution shown; never saved offline). Opacity slider.
- OpenFreeMap vector base map (glyphs and sprites bundled), as a map or as roads and labels over imagery; dark style for
  night; hillshade (AWS Terrain Tiles by default, Mapterhorn optional, downloaded terrain files when present).
- Layer system: `MapLayerModule` (MapCore), `MapLayerCenter` (app), layer menu by category saved per profile, presets
  Chase / Winter / Night photo, one detail card style, "ahead of me" helper with driving banners and spoken hints.
- Sample module: county lines from bundled Census GeoJSON with its card and an "Entering Clay County, Minnesota" alert.
- Download manager: pick states, files per package from GitHub releases `layers-<package>` (manifest format in
  ARCHITECTURE.md "Map layers"), size/date/update available, SHA-256 and header checks, Wi-Fi only by default.
  Saved imagery areas (USGS, offline packs) and a 400 MB browsing cache so seen imagery shows without signal.

Decisions that differ from the research or need a note:
- Hillshade defaults to AWS Terrain Tiles (PNG, no doubt MapLibre decodes it); Mapterhorn's WebP terrain is an option.
- The map shows your position with MapLibre's own location puck (like MapKit did); it never asks for location
  permission itself. Driving alerts read the radio's location stream.
- County-line alerts are shown, not spoken: the radio already announces county changes.
- The `layers-test` release has to be published by the owner (cloud sessions can't create releases). The files are in
  `Packages/MapCore/tools/layers-test/`.
- No base map or terrain files are published yet (`basemap`, `terrain` packages show "Not published yet"); the
  online base map and the browsing cache cover it until a data pipeline builds them.
