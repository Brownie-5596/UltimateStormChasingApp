# Research — 01 Map engine, imagery and layer system

> Spec: `docs/specs/01-map-engine.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Key numbers measured in this session (with the `pmtiles` CLI v1.31.2 `extract --dry-run` against live planet files):

| Offline base map file | ND | NE | All 6 states (state outlines) |
|---|---|---|---|
| OpenFreeMap planet (OpenMapTiles schema, max z14) | 120 MB | 118 MB | **925 MB** at z14 / 395 MB at z13 |
| Protomaps daily build (Protomaps schema, max z15) | 220 MB at z15 · 100 MB at z14 · 46 MB at z13 (bbox) | 242 MB at z15 (bbox) | **713 MB** at z14 |
| Mapterhorn terrain (Terrarium WebP, max z12) | 365 MB at z12 · 92 MB at z11 (bbox) | – | – |

GitHub release files must be under 2 GiB each, so even a single six-state base map file fits.

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| MapLibre Native iOS | https://github.com/maplibre/maplibre-native (releases ✅ 2026-12-11) · SPM: `https://github.com/maplibre/maplibre-gl-native-distribution` | The map engine. Latest iOS release **ios-v7.1.0** (25 Nov 2026); 7.0.0 on 28 Oct 2026. Metal renderer. There are also "globe" pre-releases (`ios-v2026.11.2-globe`). | BSD-2 | Use the plain distribution (not the "with plugin API" variant). Pin `from: "7.1.0"`. |
| MapLibre PMTiles support | iOS CHANGELOG (`platform/ios/CHANGELOG.md`, ✅ fetched) | `pmtiles://` URL scheme added in **iOS 6.10.0**; 6.14.0 forces XYZ scheme and adds range requests in the asset file source; 6.25.0 better tile compression handling; 6.27.0 **ambient cache for PMTiles**; 6.28.0 metadata decompression errors no longer crash. | BSD-2 | Local files: `pmtiles://file:///absolute/path/nd.pmtiles` (form documented for Android ≥ 11.7.0, "URL after `pmtiles://` must be fully specified"; same core on iOS — **test on device**). |
| MapLibre offline packs | `MLNOfflineStorage` / `MLNOfflinePack` / `MLNTilePyramidOfflineRegion` | Downloads every tile + style + glyphs + sprites a region needs into an SQLite cache. 7.0.0 fixed `invalidatePack` races. `preloadData(_:for:…)` lets you push a single resource into the cache. | BSD-2 | Use packs **only** for HTTP raster imagery (USGS) and small OpenFreeMap areas. PMTiles sources are not saved by packs (Android docs: "PMTiles sources don't support offline pack downloads or caching"); local PMTiles files don't need them. |
| Protomaps basemaps | https://docs.protomaps.com/basemaps/downloads ✅ · npm `@protomaps/basemaps` 5.7.2 (BSD-3) ✅ | Daily OSM planet builds as one PMTiles file; styles as code (flavors `light`, `dark`, `white`, `grayscale`, `black`); fonts/sprites at `protomaps.github.io/basemaps-assets` ✅ | Data ODbL; style code BSD-3 | Plan B for the base map (see §4). `pmtiles extract` against `https://build.protomaps.com/YYYYMMDD.pmtiles` works (✅ 206 on 2026-12-11, build v4.15.2, max z15). Docs: "hotlinking to these downloads are discouraged". |
| OpenFreeMap | https://openfreemap.org ✅ · styles repo https://github.com/hyperknot/openfreemap-styles (MIT) | Free hosted OpenMapTiles-schema vector tiles, no key, no limits on views; styles **Liberty, Bright, Positron, Dark, Fiord**; weekly planet downloads in Btrfs/MBTiles/**PMTiles** | Data ODbL; styles MIT (+ upstream licenses) | Recommended base map (§4): same schema online and offline. |
| VersaTiles | https://versatiles.org ✅ | FLOSS tile stack, public tile server, `.versatiles` container downloads | Data ODbL | Skip: MapLibre Native can't read `.versatiles` files; ToS discourages pre-fetching large areas. |
| Mapterhorn | https://tiles.mapterhorn.com/tilejson.json ✅ · https://download.mapterhorn.com/planet.pmtiles ✅ | Open terrain (Terrarium-encoded WebP, 512 px, max z12) built from USGS 3DEP 1 m / ⅓″ in the US | Sources public domain (US); project license page did not load | Best open DEM for hillshade; extract per state with `pmtiles extract`. |
| Storm Radio's current map | (repo copy) | Apple MapKit map with warning polygons, reports, MDs, chasers | – | Keep its data models; only the drawing moves to MapLibre (spec says so). |
| Esri MapLibre ArcGIS plugin | https://developers.arcgis.com/maplibre-gl-js/maplibre-arcgis-plugin/ (unverified, JS only) | Adds Esri attribution automatically in GL JS | Apache-2 (unverified) | Not usable on iOS; copy its attribution text manually. |

Nothing here makes spec 01 unnecessary: there is no ready-made iOS "chase map" SDK; MapLibre Native + PMTiles is the right foundation.

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| USGS Imagery Only (cached tiles) | `https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}` | JPEG 256 px, Web Mercator | "Data refreshed June 2024" (copyrightText) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain (USDA/USGS) | No | none published | ✅ cacheable; `exportTilesAllowed: true`, `maxExportTilesCount: 100000` | ✅ 200 on 2026-12-11; **real tiles stop at z16** (z17–19 return 404 even though tileInfo lists LODs 0–23; `maxScale 9027.98` = z16) |
| USGS NAIP Imagery (ImageServer) | `https://imagery.nationalmap.gov/arcgis/rest/services/USGSNAIPImagery/ImageServer/exportImage?bbox={bbox-epsg-3857}&bboxSR=3857&imageSR=3857&size=512,512&format=jpg&f=image` | Dynamic JPEG/PNG per request, 4-band, 0.3–0.6 m pixels | NAIP cycle (copyright text "January 09, 2025") | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | none published | ✅ cache via offline pack (no tile cache on server; `exportTilesAllowed: false` only refers to .tpk export) | ✅ 200; 512 px JPEG 45 KB, 5.1 s cold / 0.44 s warm |
| USGS NAIP Plus | `https://imagery.nationalmap.gov/arcgis/rest/services/USGSNAIPPlus/ImageServer` | Same; adds high-res orthos (HRO) | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | as above | ✅ 200; **slow: 24.6 s** for one 256 px tile |
| USGS Shaded Relief (cached tiles) | `https://basemap.nationalmap.gov/arcgis/rest/services/USGSShadedReliefOnly/MapServer/tile/{z}/{y}/{x}` | JPEG 256 | "refreshed September 2025" | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | ✅ (export allowed) | ✅ 200 z12–16; one z10 tile 404 |
| USGS 3DEP Elevation (dynamic hillshade) | `https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage?…&renderingRule={"rasterFunction":"Hillshade Gray"}` | PNG | continuous | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | via pack | ✅ 200 |
| USGS Topo | `https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}` | JPEG | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | ✅ | ✅ 200 to z16. (`USGSImageryTopo` no longer exists: 404.) |
| Esri World Imagery (keyed) | `https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?token=KEY` | JPEG 256, real tiles to z19+ in rural ND | rolling | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Esri terms; attribution "Powered by Esri" + "Source: Esri, Vantor, Earthstar Geographics, and the GIS User Community" | **Yes** (ArcGIS Location Platform API key, privilege `premium:user:basemaps`) | **2,000,000 basemap tiles / month free**, then $0.15 per 1,000 (location.arcgis.com/pricing ✅) | ❌ not for offline export (service `exportTilesAllowed: false`); only ambient cache | ✅ keyed endpoint answers 499 "Token Required" without a key |
| Esri World Imagery (public legacy) | `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}` | JPEG | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Esri terms (keyless use is not the licensed path for apps) | No (technically) | – | ❌ | ✅ 200 to z19 without a key — **don't ship this**, use the keyed endpoint |
| OpenFreeMap vector tiles | Style `https://tiles.openfreemap.org/styles/liberty` (also `bright`, `positron`, `dark`, `fiord`); TileJSON `https://tiles.openfreemap.org/planet` | MVT (OpenMapTiles schema), max z14 | weekly planet | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL data; attribution OpenFreeMap © OpenMapTiles © OpenStreetMap | No | "no limits on the number of map views or requests"; no SLA | In-app downloads allowed only if each is ≤ 3,000 tiles, ≤ 50 MB, ≤ 4 parallel requests, unique User-Agent (ToS ✅). Planet PMTiles file published weekly for download. | ✅ 200 |
| OpenFreeMap planet PMTiles | `https://btrfs.openfreemap.com/areas/planet/<version>/tiles.pmtiles` (version list: `https://btrfs.openfreemap.com/files.txt`; latest seen `20261122_124456_pt`) | PMTiles, clustered, z0–14 | weekly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL | No | – | ✅ extract per state | ✅ range requests work |
| Protomaps daily build | `https://build.protomaps.com/YYYYMMDD.pmtiles` | PMTiles, clustered, z0–15, ~120 GB planet | daily (last 7 kept) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL "Produced Work" | No | "hotlinking … discouraged" | ✅ extract | ✅ 206 |
| Mapterhorn terrain | `https://download.mapterhorn.com/planet.pmtiles`; tiles `https://tiles.mapterhorn.com/{z}/{x}/{y}.webp` | Terrarium-encoded WebP, 512 px, z0–12 | – | ✅ (3DEP) | ✅ | ✅ | ✅ | ✅ | ✅ | Sources PD in US; Mapterhorn terms page not readable (unverified) | No | unknown | ✅ extract | ✅ 200/206 |
| AWS Terrain Tiles (Mapzen/Tilezen) | `https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png` | Terrarium PNG 256, **max z15** | static ("new data added based on community feedback") | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Open (attribution doc in tilezen/joerd) | No | AWS Open Data | ✅ via pack | ✅ 200 z15, 404 z16 |
| EOX Sentinel-2 cloudless | `https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2024_3857/default/g/{z}/{y}/{x}.jpg` (layers 2016–2025) | JPEG, 10 m | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **CC BY-NC-SA 4.0** for non-commercial; commercial needs EOX licence. Attribution: "EOxCloudless https://cloudless.eox.at by EOX IT Services GmbH (Contains modified Copernicus Sentinel data <year>)" | No | unknown | unknown (unverified) | ✅ 200 |
| NASA GIBS | `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/<Layer>/default/<YYYY-MM-DD>/GoogleMapsCompatible_Level9/{z}/{y}/{x}.jpg` | JPEG, 250 m (MODIS/VIIRS) | daily | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NASA open data | No | unknown | – | ✅ 200 for 2026-12-01; 404 for 2026-12-09/10 (data latency or layer change — check GetCapabilities) |
| MapTiler Cloud (satellite) | https://www.maptiler.com/cloud/pricing/ ✅ | raster/vector | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Free plan "personal, or non-commercial use" | Yes | 5,000 map sessions, 100,000 API requests / month; service pauses at limit | offline terms not stated (unverified) | ✅ pricing page |
| Mapbox Raster Tiles (satellite) | https://www.mapbox.com/pricing ✅ | raster | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Mapbox ToS; use with non-Mapbox SDKs not addressed on pricing page (unverified) | Yes | 750,000 raster tile requests / month | caching terms not stated (unverified) | ✅ pricing page |
| Stadia Maps | https://stadiamaps.com/pricing (via search) | vector/raster | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Free = non-commercial, 200,000 credits/month; "bulk downloading/caching (with few exceptions) are prohibited" | Yes | 200k credits | ❌ | ⚠️ docs 403 to scripts; terms from search snippets (unverified) |

Notes:
- **USGS max zoom.** Imagery Only is a fused cache to z16 (~1.6 m per pixel at 47° N). Set `maxzoom: 16` on that source and let MapLibre overzoom; for sharper views use the NAIP ImageServer (pixel 0.3–0.6 m, good to ~z18). The ImageServer has no tile cache, so request 512 px images (`tileSize: 512`) to cut request count by 4×, and use `format=jpg` (PNG is ~25% bigger and only needed for transparency). MapLibre Native's raster URL template supports `{bbox-epsg-3857}` (style-spec token; not exercised on device in this session — test).
- **Imagery offline sizes** (from measured ~30 KB per USGS tile): a 50 × 50 mi target box is ~12,000 tiles ≈ 370 MB to z15, ~1.5 GB to z16. A whole state at z16 is >1 million tiles (~30 GB) — not feasible. Offer imagery downloads only for a drawn box or a corridor, capped by size.
- **Esri key setup (2026):** sign up for an ArcGIS Location Platform account (free tier; the "developer account" is now this) → Content → New item → Developer credentials → API key credentials → enable the **Basemaps** privilege (`premium:user:basemaps`) → set expiration (max 1 year; changing expiration/privileges changes the key string) → copy the key once (it can't be shown again). Billing counts tile requests to `ibasemaps-api.arcgis.com`, `basemaps-api.arcgis.com`, `static-map-tiles-api.arcgis.com`. 2 M tiles/month ≈ 66k tiles/day — plenty for one chaser using ambient cache. Whether exceeding the free tier needs a card on file: (unverified — the pricing page says "Get started for free").
- **Esri attribution:** MapLibre shows the source's `attribution` string automatically, but Esri also requires the words "Powered by Esri" — add it to the source attribution text.
- **Glyphs and sprites offline:** OpenFreeMap styles use `"glyphs": "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf"` and `"sprite": "https://tiles.openfreemap.org/sprites/ofm_f384/ofm"`, fonts `Noto Sans Regular/Bold/Italic`. Bundle the needed glyph ranges (0-255, 256-511, 8192-8447 etc. ~76 KB each) and the sprite PNG/JSON (@1x/@2x) in the app bundle and rewrite the style to `file://` (or `asset://`) URLs at load. The fonts/sprites are in the `hyperknot/openfreemap-styles` repo (MIT).
- **WebP terrain on iOS:** MapLibre's Darwin platform decodes images through Apple's ImageIO, which reads WebP on iOS 14+, so Mapterhorn WebP tiles should work — (unverified on device). Fallback: re-encode to PNG Terrarium in the pipeline.

## 3. Gaps and blockers

| Gap | Why | Workaround |
|---|---|---|
| Streaming PMTiles can't be saved as offline packs | MapLibre packs only cache HTTP tile URLs | Download the whole `.pmtiles` file and point the source at `pmtiles://file://…` (as PLAN.md already says). |
| Per-state base map files need one source per state | A style source has one URL; 6 states × ~100 style layers = slow style | Build **one six-state file** (925 MB OpenFreeMap z14, or 395 MB at z13) plus per-state files for people with little storage. The app uses exactly one base map source: the downloaded region file when present, otherwise the online OpenFreeMap TileJSON. |
| USGS imagery stops at z16 | Service cache limit | Overzoom; switch to NAIP ImageServer above z16 (two raster sources with min/max zoom). |
| Esri can't be offline | Terms + `exportTilesAllowed: false` | Ambient cache only; label "online only" in the switcher. |
| NAIP ImageServer is slow cold (3–25 s) | Dynamic mosaic rendering | 512 px requests; prefer cached USGS Imagery Only by default; prefetch a corridor as an offline pack before leaving Wi-Fi. |
| OpenFreeMap has no SLA | Single volunteer operator | Offline file covers the chase states anyway; keep Protomaps as a drop-in backup (needs its own style). |
| Sentinel-2 cloudless is non-commercial only and 10 m | License | Fine for a personal app but too coarse for roads; skip in 01, maybe use in spec 16. |
| Big downloads on a hotspot | Wi-Fi only iPad on phone data | Default "Wi-Fi only" downloads; NWPathMonitor `isExpensive` is **true on Personal Hotspot**, so treat expensive paths as cellular (Apple docs ✅). |
| Free Apple ID re-sign every 7 days | Reinstall may wipe app data? | Sideload re-signing keeps the container if the bundle ID is unchanged (unverified); keep downloads in Application Support and make them re-downloadable from the manifest. |

## 4. Recommendation

- **Engine:** MapLibre Native iOS via SPM `https://github.com/maplibre/maplibre-gl-native-distribution`, `from: "7.1.0"` (≥ 6.27 needed for PMTiles ambient cache). Wrap `MLNMapView` in a `UIViewRepresentable`; keep all style/source/layer descriptions in `Packages/MapCore` as plain Swift structs that serialize to style JSON (Linux-testable), and let `App/Map` apply them.
- **Vector base map: OpenFreeMap (OpenMapTiles schema).**
  - Online: `https://tiles.openfreemap.org/styles/liberty` (day), `…/dark` or `…/fiord` (night), `…/positron` (labels-over-imagery base). Send a unique User-Agent.
  - Offline: the data factory (spec 03) runs monthly: `pmtiles extract https://btrfs.openfreemap.com/areas/planet/<latest>/tiles.pmtiles basemap-6states.pmtiles --region=six-states.geojson --maxzoom=14` (~925 MB) plus per-state files (`--region=<state>.geojson`, ~120 MB each), and uploads them to release `layers-basemap` with the shared `manifest.json`. Read `<latest>` from `https://btrfs.openfreemap.com/files.txt`.
  - Ship styles in the app: copy OFM style JSON, swap the `openmaptiles` source URL for `pmtiles://file:///…/basemap-*.pmtiles` when a download exists, and point `glyphs`/`sprite` at bundled files. Drop the `ne2_shaded` raster source offline.
  - Labels over imagery: show only the OFM `symbol` + road `line` layers on top of the raster.
  - Plan B (if OpenFreeMap objects to extraction or goes down): Protomaps daily build, same extract command (`build.protomaps.com/YYYYMMDD.pmtiles`, 713 MB six states at z14), style generated once at build time from `@protomaps/basemaps` (BSD-3) with assets from `protomaps/basemaps-assets`.
- **Imagery switcher** (a list in `MapCore`, one struct per source with `id, name, tiles, tileSize, minzoom, maxzoom, attribution, requiresKey, offlineAllowed`):
  1. `usgs-imagery` (default): `https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}`, 256, maxzoom 16, attribution "USGS The National Map: Orthoimagery", offline allowed.
  2. `usgs-naip-hires`: NAIP ImageServer `exportImage` URL above, tileSize 512, minzoom 15, maxzoom 19; offline allowed (small areas).
  3. `esri-world-imagery` (hidden until a key is in the Keychain): `https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?token=<key>`, 256, maxzoom 19, attribution "Powered by Esri · Source: Esri, Vantor, Earthstar Geographics, and the GIS User Community", offline **not** allowed. Optionally mark the source volatile (`MLNSource.isVolatile`, in the 2026 globe pre-releases) so its tiles never hit the disk cache — check it exists in the release you pin.
  4. Optional keyed extras: MapTiler satellite (free plan, 100k requests/month), Mapbox satellite (750k raster tiles/month). Leave them as commented entries until the owner wants them; neither adds much over NAIP + Esri in the plains.
- **Hillshade:** Mapterhorn extract per state at `--maxzoom=11` (~92 MB for ND; z10 for smaller) as a `raster-dem` source with `"encoding": "terrarium", "tileSize": 512` and a `hillshade` layer; online fallback `https://tiles.mapterhorn.com/tilejson.json`. If WebP fails on device, use AWS Terrain Tiles (`terrarium`, PNG, z≤15) or USGS Shaded Relief raster tiles.
- **Offline imagery:** `MLNTilePyramidOfflineRegion` with a style that contains only the chosen imagery source, bounds = user-drawn box or route corridor, zoom 8–15 (16 optional), with a size estimate shown first (≈30 KB per tile). Only USGS sources.
- **Download manager:** reads each module's `manifest.json` from GitHub releases (`https://github.com/<owner>/<repo>/releases/download/layers-<module>/manifest.json`), downloads with `URLSession` background-capable download tasks over Wi-Fi only by default (`allowsExpensiveNetworkAccess = false`, `allowsConstrainedNetworkAccess = false`), verifies size/sha256, stores in `Application Support/Layers/<module>/`.
- **Night:** OFM Dark/Fiord style + imagery opacity slider + a dim overlay.

## 5. Decisions that change the plan

- **Base map provider decided: OpenFreeMap** (OpenMapTiles schema, styles Liberty/Positron/Dark/Fiord), offline via a monthly per-state + six-state extract of OpenFreeMap's weekly planet PMTiles; Protomaps daily builds are the backup. PLAN.md said "e.g. OpenFreeMap or a Protomaps PMTiles build".
- **"USGS Imagery (NAIP)" is two different services:** the cached *USGS Imagery Only* tiles (fast, to z16 only) and the *USGS NAIP* ImageServer (sharp to ~z18, dynamic, slow cold). The spec's single "USGS Imagery Only (NAIP-based)" default should become "USGS Imagery" with automatic switch to NAIP ImageServer above z16.
- **Base map offline should be one region file, not only per-state files,** to keep a single vector source in the style (per-state files still offered).
- **Imagery offline is box/corridor only** (a full state is ~30 GB at z16).
- **Esri free tier is 2,000,000 basemap tiles per month** on ArcGIS Location Platform (key privilege `premium:user:basemaps`, max 1-year expiry). The public keyless `server.arcgisonline.com` endpoint still works but must not be used.
- **Hillshade source: Mapterhorn** (open, 3DEP-based Terrarium PMTiles) at z10–11 per state, instead of an unspecified hillshade.
- **MapLibre iOS version floor: 7.1.0** (the spec only names the package).

## 6. Open questions for the owner

- Create an **ArcGIS Location Platform** account and an API key with the Basemaps privilege if you want Esri imagery (free tier, 2 M tiles/month). Paste it into the app's Settings; it's stored in the Keychain, never in the repo. Remember it expires (max 1 year).
- Storage budget on the iPad for offline maps: the six-state base map is ~0.9 GB, terrain ~0.5 GB for six states at z11, plus imagery boxes. Is ~2–3 GB OK?
- Optional: do you want MapTiler or Mapbox satellite as extra keyed options? (Both free tiers need an account; neither is required.)
