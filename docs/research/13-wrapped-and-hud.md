# Research — 13 Chase Wrapped + HUD overlay (Windows PC)

> Spec: `docs/specs/13-wrapped-and-hud.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Answers spec 02's media items for this spec: Instagram carousel sizes. It also covers the Python libraries for the
recap images and video, the telemetry-overlay tools, map backgrounds and the data the storm timeline needs.

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| **gopro-dashboard-overlay** (`pip install gopro-overlay`, v0.134.0) | https://github.com/time4tea/gopro-dashboard-overlay (README + `docs/bin/README.md` via raw ✅) | Makes overlay videos from GoPro metadata **or any GPX/FIT file**. `--use-gpx-only --gpx track.gpx --profile overlay --overlay-size 1920x1080 out.mov` writes **PNG-in-MOV with alpha** ("useful when using another video processing system"); also webm vp8/vp9 alpha. XML layouts, ~30 map styles, privacy zones, `--video-time-start` to align with non-GoPro video. Data © OpenStreetMap; some maps © Thunderforest | **GPL-3.0-or-later** (LICENSE.md ✅; README says the icons aren't covered by the code licence) | **Could make our HUD nearly free:** feed it our GPX and let it render speed, heading, time and map. Run it as a separate CLI (no linking, so GPL doesn't spread into our code). Our own work is the storm-specific widgets (warnings, temp/dewpoint, nearest town). Needs Python ≥ 3.11 |
| Telemetry Overlay (goprotelemetryextractor.com) | https://goprotelemetryextractor.com/ ✅ 200 (telemetryoverlay.com redirects here) | GUI overlay tool. Reads GPX, many cameras including Insta360. Windows/macOS/Linux | Proprietary. **One-time $299 (on sale $199)**, 1 year of updates | A good paid fallback if the owner wants a GUI. Alpha export wasn't mentioned on the page (unverified) |
| DashWare | (no official page found) | Old GoPro-owned overlay tool | Discontinued, unsupported (forum reports, unverified officially) | Don't use |
| RaceRender | (not checked) | Commercial overlay tool forum users moved to | Proprietary | Mention only |
| Storm-chaser recap / "Wrapped" generators | App Store searches: Highways & Hailstones, Storm Chaser Atlas, WeatherBrother | None generates a Wrapped-style carousel. Storm Chaser Atlas has a drive dashboard, season grouping and leaderboard | – | **Nothing to reuse. Build it** |
| `Brownie-5596/stormChaseRadarOutput` (the owner's radar overlay repo) | https://github.com/Brownie-5596/stormchaseradaroutput (cloned read-only ✅) | — | — | **The repository is empty right now** ("You appear to have cloned an empty repository"). Nothing to reuse yet. Agree the frame size, fps and time base with it later (§6) |

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Chase export (spec 06) | app → JSON/GPX/CSV | JSON + GPX 1.1 | per chase | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | The owner's | No | – | ✅ | n/a (to be defined) |
| IEM warning polygons archive | `https://mesonet.agron.iastate.edu/cgi-bin/request/gis/watchwarn.py?accept=shapefile&sts=2025-06-20T00:00Z&ets=2025-06-20T06:00Z&wfos=BIS&limitps=yes` | Zip: SHP + CSV (`accept` must be shapefile, excel, csv or kml; **geojson is rejected, 422**) | Near-live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM free | No | be gentle | file | ✅ 200 |
| NWS Damage Assessment Toolkit tracks | `https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/DamageViewer/FeatureServer` (layers 0 points, 1 lines, 2 polygons; maxRecordCount 2000) | ArcGIS REST / JSON | As surveys are entered | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NWS public domain | No | 2000 per query | file cache | ✅ 200; line fields include `efscale, starttime, endtime, length, width, maxwind, wfo` |
| SPC storm reports / IEM LSR | see `docs/research/07-media-tools.md` | CSV | daily / live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | No | – | file | ✅ 200 |
| USGS National Map basemaps (raster tiles) | `https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}` (also `USGSImageryOnly`, `USGSShadedReliefOnly`) | JPEG tiles, LOD 0–23 | Imagery "refreshed June 2024" | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | USGS public domain (credit "USGS The National Map") | No | none stated | cache tiles locally | ✅ 200 (`?f=json`, tile 8/90/58 = image/jpeg) |
| OpenStreetMap tiles (tile.openstreetmap.org) | https://operations.osmfoundation.org/policies/tiles/ ✅ 200 | PNG tiles | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL data. Policy: unique User-Agent, cache ≥ 7 days, **no bulk/pre-emptive fetching**, visible "© OpenStreetMap contributors" | No | heavy use forbidden | ⚠️ | ✅ |
| OpenFreeMap (vector) | https://openfreemap.org/ ✅ 200 | Vector tiles / PMTiles downloads | weekly planet | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Free, no key, commercial OK. Attribution "OpenFreeMap © OpenMapTiles Data from OpenStreetMap" required in printed or video media | No | offline downloads ≤ 3,000 tiles / 50 MB each | ✅ (PMTiles) | ✅ |

Instagram specs. The Instagram Help Center (help.instagram.com) renders with JavaScript and returned no content, so
these come from dated third-party guides:

| Item | Value | Source / confidence |
|---|---|---|
| Feed portrait (recommended) | **1080 × 1350 (4:5)** | Buffer guide, 17 Mar 2026 (fetched ✅): "the format Instagram recommends for feed posts" |
| Feed tall option | **1080 × 1440 (3:4)** accepted when posting from the app (2025 change). Some guides say ads don't accept 3:4 | Buffer table lists it; several 2026 guides agree (search). Medium confidence |
| Profile grid | Shows every post as a **3:4 centre crop** | Buffer ✅ + several guides |
| Carousel size limit | **20 photos/videos** (raised from 10 in Aug 2024) | MacRumors 8 Aug 2024 ✅ (headline + "the limit has now doubled") |
| Carousel aspect | First slide sets the frame for all slides; mixing video forces portrait | Buffer ✅ |
| Reels / Stories | **1080 × 1920 (9:16)**; keep ~250 px clear top and bottom on Stories | Buffer ✅ |
| Caption | 2,200 characters | Multiple guides (search) |
| Hashtags | **Instagram announced a cut to 5 per post/Reel (Dec 2025)**; some pages still say 30 | Social Media Today / Business Today via search. Medium confidence |

## 3. Gaps and blockers

- **4:5 vs 3:4:** 1080 × 1350 is safe everywhere. 3:4 fills more of the feed and matches the grid crop, but support
  depends on the posting surface. → Make the canvas size a setting, default **1080 × 1350**, with key content kept
  inside the central **1012 × 1350** strip. A 3:4 grid crop of a 4:5 image cuts ~34 px from each side, so keep text
  margins ≥ 60 px.
- **Map backgrounds without breaking tile terms:** bulk-fetching OSM tiles from a script breaks the OSM policy.
  Options: (a) **USGS National Map** raster tiles (public domain, no key) through `contextily` with a custom URL and an
  on-disk cache; (b) render our own vector style from the **data factory's PMTiles** / OpenFreeMap PMTiles (most
  stylish, more work); (c) plain cartographic map from Census TIGER/Natural Earth with geopandas/matplotlib (fully
  offline). Pick (a) for v1 and (c) as fallback; always draw the attribution on the image.
- **Storm timeline "first echo":** needs radar (Level II from the case kit, spec 07) and a simple threshold
  (≥ 35–40 dBZ cell at the storm location). Heavy to do. → v1 takes "first echo" from a manual time in the decision
  journal, or skips it if missing; v2 computes it from the case-kit radar.
- **NWS survey result:** the DAT FeatureServer is the reliable source (track lines with `efscale`). Survey entry lags
  by days, so Wrapped should re-query when re-run. Storm Radio's survey watcher is also a source.
- **HUD alpha format for Premiere:** ProRes 4444 with alpha imports cleanly in Premiere on Windows. FFmpeg:
  `-c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le` (`prores_ks` profiles incl. `4444`, `4444xq` per ffmpeg
  docs ✅). gopro-dashboard-overlay's default alpha output is PNG-in-MOV, which is also fine but large. PNG sequences
  work everywhere.
- **"Nearest town"** for the HUD needs a places gazetteer offline. Census Gazetteer "Places" file (public domain) or
  the GNIS populated places. Not fetched here (unverified URLs). Use a static CSV under the tool.
- **Pressure from the iPhone barometer** only exists if spec 06 logs `CMAltimeter` relative/absolute pressure
  (`absoluteAltitude`/`pressure`, iOS 15+). The iPad Pro also has a barometer (unverified for the 13" M4). Add that
  field to the chase export so the HUD can use it.

## 4. Recommendation

- **Libraries (PyPI, checked 2026-12-11):** Pillow 13.0.0 (MIT-CMU, Py ≥ 3.11) for cards; matplotlib 3.11.2 +
  contextily 1.7.1 (BSD-3) or cartopy 0.26.0 for the route map; geopandas/shapely for warning polygons; moviepy 2.2.1
  (MIT) **or** raw ffmpeg for the vertical video; gpxpy 1.6.2. Fonts: an OFL font such as Inter or Barlow Condensed
  (bundle the font files with their OFL licence).
- **Wrapped carousel** (`tools/media/wrapped/`): `wrapped chase.json photos/ --size 1080x1350 --out out/`
  → `01_cover.jpg … NN_photo.jpg` (≤ 20 slides), `caption.txt` (≤ 2,200 chars, **≤ 5 hashtags**), `slides.json`.
  - Slides: cover (date, target, best photo), route map (track, warnings in polygon colours from the IEM shapefile,
    DAT track line, marks as icons), stats (miles, hours, warnings-inside count and minutes, largest hail, closest
    approach to a tornado using the DAT track and the GPX), storm timeline (horizontal time axis: first echo,
    warnings, LSRs, your marks, survey rating), then photos (centre-crop to 4:5 with optional face-safe crop off).
  - Season Wrapped: same engine over all chase JSONs (totals, heat map of tracks with a hexbin, top days).
  - Vertical video: ffmpeg concat of the slides (Ken Burns via `zoompan`) at 1080 × 1920, 30 fps, optional
    prepend/append of the owner's clip (scaled/padded to 9:16), H.264 + AAC.
- **HUD** (`tools/media/hud/`): v1 **wraps gopro-dashboard-overlay**. Convert our chase JSON to a GPX with extensions
  it can show, and provide an XML layout with time, speed, heading and mini-map. Our own Pillow layer renders
  storm-specific text (active warnings, temp/dewpoint, pressure, nearest town) as a PNG sequence at the clip fps.
  ffmpeg merges both into **ProRes 4444** with alpha, trimmed to the clip's start time (from spec 07's mark-sync clip
  start logic) and duration.
  - If GPL tooling isn't wanted, render everything with Pillow ourselves. It's straightforward at 1 fps-of-data
    interpolated to video fps.
- **Skip:** OSM raster tiles in scripts, DashWare, paid Telemetry Overlay (unless the owner asks).

## 5. Decisions that change the plan

- **Spec 13 (HUD):** reuse **gopro-dashboard-overlay** (GPL-3.0, run as an external CLI) for the generic speed, map
  and time gauges instead of writing them. We only build the storm widgets.
- **Spec 13 (Wrapped):** captions must respect the **5-hashtag limit** and a 20-slide maximum. Keep 1080 × 1350 as
  default, with 1080 × 1440 as an option.
- **Spec 13 (inputs):** spec 06's export must include warning IDs/times, Kestrel/barometer samples and the clip-start
  sync info. The radar overlay repo is empty, so there's no shared format to follow yet.
- **Spec 13 (map):** use USGS National Map tiles or our own PMTiles for maps. Don't use OSM's tile server.

## 6. Open questions for the owner

- Post at **4:5 (1080 × 1350)** or try the taller **3:4 (1080 × 1440)**?
- OK to use **gopro-dashboard-overlay** (free, GPL, installs with pip) for the HUD gauges, or do you want a paid GUI
  like Telemetry Overlay instead?
- What resolution and frame rate will your radar overlay (`stormChaseRadarOutput`) export, so the HUD matches it? The
  repo is currently empty.
- Which font and colour style for the recap (dark storm theme vs light)?
