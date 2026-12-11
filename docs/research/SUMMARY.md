# Research sweep — summary

> Spec 02 · Researched 2026-12-11 by six parallel research agents: map core (01, 03, 10); map layers (08, 09);
> reports and engine (04, 05); chase tab and media (06, 07, 13, 18); dashboard, radio, foundation and later
> (00, 11, 12, 19); research projects (14–17). Each file lists its sources with the HTTP result from the day it was
> checked, and marks anything not confirmed as "(unverified)".

## One line per spec

| Spec | Finding |
|---|---|
| [00 Foundation](00-foundation.md) | Copy Storm Radio's pinned `macos-15` + Xcode 16.4 pipeline. A free Apple ID allows App Groups and background location, but not push, Siri intents or Time Sensitive notifications. SideStore + Storm Radio + Ultimate Chase use all 3 sideload slots. |
| [01 Map engine](01-map-engine.md) | MapLibre Native iOS 7.1.0 (PMTiles since 6.10). OpenFreeMap base map; offline = a six-state PMTiles file cut from its planet file (~0.9 GB at z14). USGS Imagery Only stops at z16, so switch to the NAIP ImageServer above that. Esri needs a key (2 M tiles/month free). |
| 02 Research sweep | This folder. |
| [03 Roads](03-map-roads.md) | State DOT surface layers cover ND, SD, MN, IA and KS. Nebraska relies on OSM (~79% of roads have a surface tag). Add FRA crossings, NBI 2025 bridges and NHDPlus HR rivers. Build from Geofabrik extracts with osmium + tippecanoe in Actions. |
| [04 Local reports](04-local-reports.md) | The app reads the engine feed, NWS LSRs (IEM fallback), IEMBot office RSS and Bluesky author feeds. Who-to-call comes from the NWS county file, ND POST, the NE PSAP list, EIA-861 utilities and CMS hospitals. |
| [05 Background engine](05-background-engine.md) | Python engine started by Windows Task Scheduler at log-on. Playwright watches one X List plus Facebook pages slowly; also Bluesky API, an IMAP mailbox and IEMBot/NWS. Pings and a budgeted feed go through ntfy.sh. |
| [06 Chase tab](06-chase-tab.md) | GPS log works sideloaded (When In Use + `CLBackgroundActivitySession`). Primary hands-free MARK is an App Intent (Siri / iPhone Action Button). Shutter remote is foreground-only. Kestrel 3000 = manual quick entry (no export). |
| [07 Media tools](07-media-tools.md) | Copy boltseeker / lightning-finder flash detection (both MIT). Premiere markers come in via an FCP7 XML import, not CSV. Geotag with ExifTool into XMP sidecars. NEXRAD comes from `unidata-nexrad-level2`. |
| [08 Map hazards](08-map-hazards.md) | NOAA flood inundation, the MRMS QPE ImageServer, SSURGO soils and WSSI Blowing Snow cover all six states. 511 comes from state web-map JSON plus Iowa DOT's Midwest road-conditions layer. Pavement temperatures come from IEM plus ND, IA, MN and SD feeds. |
| [09 Map places](09-map-places.md) | Gas stations from OSM + All the Places (CC-0); no GasBuddy. USGS 3DEP elevation, 2025 USFS tree canopy plus canopy height, 16-direction viewpoint scores, and an H3 chaseability score weighted in the app. |
| [10 Map tools](10-map-tools.md) | Custom Swift Dijkstra over a routing graph the roads pipeline publishes (valhalla-mobile is a later option). Storm motion from warnings, ProbSevere or IEM. The signal log records whether data worked, never signal strength. |
| [11 Dashboard](11-dashboard.md) | Point soundings drawn in the app from Open-Meteo HRRR levels. Hodograph from the VWP text table. ProbSevere, LightningCast and WSSI via MRMS / RealEarth / MapServer. WoFS is a web view only. |
| [12 Radio additions](12-radio-additions.md) | Storm-track ETAs from IEM `nexrad_attr.geojson` plus ProbSevere motion. Blowing-snow ping from WSSI + ASOS/RWIS. Close lightning comes from the engine (GLM). A widget needs App Group signing work. |
| [13 Wrapped and HUD](13-wrapped-and-hud.md) | Carousel 1080×1350 (4:5), up to 20 slides, at most 5 hashtags. HUD reuses gopro-dashboard-overlay (GPL, run as an external tool) plus our storm widgets, rendered to ProRes 4444. Map tiles from USGS, not OSM. |
| [14 Initiation detector](14-initiation-detector.md) | GOES-19/16 ABI + GLM and MRMS on AWS, checked live. Tracking with tobac plus SATCAST/UWCI features. Benchmark: CSPP Geo LightningCast run locally plus MRMS LightningProbability. Correct for parallax. |
| [15 Initiation timing](15-initiation-timing.md) | HRRR + RRFS v1 + REFS via Herbie byte ranges (`noaa-hrrr-bdp-pds`, `noaa-rrfs-ops-pds`). CI = first ≥35 dBZ at −10 °C, plus a CIN/cap check. WoFS is view-only. |
| [16 Damage finder](16-damage-finder.md) | MRMS rotation/MESH tracks + LSR clusters first, then Sentinel-2 dNDVI (Earth Search, no key). Verify against NWS DAT tracks (downloadable as GeoJSON). Sentinel-1 is optional. |
| [17 Drift map](17-drift-map.md) | Driftability = NWS Aberdeen/Grand Forks blowing-snow model (Baggaley–Hanesiak), with snow age derived from SNODAS + HRRR/RRFS. Times Tabler's fetch factor from 1 m canopy height and NLCD. WSSI Blowing Snow is only a cross-check. |
| [18 Guides content](18-guides-content.md) | Recovery guide from the 2008 Titan owner's manual plus rope/strap makers' guides: kinetic pulls only on frame-mounted rated points. Damage guide uses the 2007 EF scale's 28 DIs; the ASCE 83 standard is still unpublished. |
| [19 Later](19-later.md) | Hail counter copies a published piezo-plate design. Placefiles are served by the engine. SDR scanner = Trunk Recorder / SDRTrunk + Rdio Scanner. Broadcastify's published terms forbid automated recording and transcription, but the owner reports Broadcastify OK'd his use. |
| 99 Integration | Process spec; nothing to research. |

## Decisions that change the plan

### Platform and build (00, 06, 12)
- **Widgets and Live Activities need signing work** (00/12). CI must ad-hoc sign with an entitlements file, list the
  App Group in the AltStore/SideStore source, and the app must find its group at run time, because SideStore renames
  it. Spec 00 should add a small `SharedContainer` helper instead of hard-coding the group name.
- **All 3 free sideload slots are used** by SideStore, Storm Radio and Ultimate Chase (00). There is no room for
  another sideloaded app.
- **Pin `macos-15` + Xcode 16.4** in CI (00): `macos-latest` is now macOS 26 / Xcode 26.6. Keep branch `.ipa` artifacts
  7 days instead of 30. Add `data/`, `engine/`, `research/` and `tools/media/` to `paths-ignore` so Python pushes
  don't use macOS minutes.
- **App Shortcuts work sideloaded** (00/06): they don't need the Siri entitlement. Don't add SiriKit intents.

### Map (01, 03, 08, 09, 10)
- **Base map = OpenFreeMap** (01): `tiles.openfreemap.org` online; offline from one six-state PMTiles file cut from its
  weekly planet build (fits under GitHub's 2 GiB release-file limit). Protomaps daily builds are the backup.
- **"USGS imagery" is two services** (01): the cached Imagery Only tiles stop at z16 (z17+ return 404; confirmed over
  ND). The NAIP ImageServer is sharp to ~z18 but slow on first request. Switch to NAIP above z16.
- **Offline imagery is a drawn box or route corridor only** (01). A whole state at z16 is ~30 GB.
- **Esri** (01): needs an ArcGIS Location Platform key with the Basemaps privilege (2 M tiles/month free; keys expire
  after at most a year). Don't use the keyless public endpoint.
- **Hillshade from Mapterhorn** terrain tiles (built from 3DEP), cut at z10–11 per state (01).
- **Never use Overpass in pipelines** (03/09): it returned 504s, resets and an IP ban during the sweep. Use Geofabrik
  extracts + osmium.
- **State DOT layers are the main road-surface source** for ND, SD, MN, IA and KS (03); county GIS isn't needed. No state
  has a GIS field for legal minimum-maintenance roads: use the closest classes, TIGER 4WD trails and the owner's marks.
  Stop signs are mostly inferred and must be labelled "assumed".
- **The roads release must also publish a routing graph per state** (03/10). Spec 10 routes with a small Swift
  Dijkstra over it.
- **No WSSI Ground Blizzard layer** (08/12/17): NWS folded it into Blowing Snow in 2025. Its GIS file is stale since
  2025-10-20 and it's missing from the MapServer. Use WSSI Blowing Snow (MapServer layers 23–27).
- **Low-water crossings must be derived** (08): no official list exists for any of the six states. Layer = "possible
  low-water crossing" (OSM fords + road/stream crossings with no bridge or culvert + the owner's marks).
- **Soil and deer risk become road-segment attributes** baked by the pipeline (08). The app combines them with live
  rain and never ships soil rasters.
- **Rain overlay via the MRMS QPE ImageServer** (`exportImage` / `getSamples`), not GRIB2, in the app (08). Check its
  units once (it says inches; one sample looked like mm).
- **ND, SD and MN have 511 websites but no documented 511 developer API** (08). Adapters read the same files their
  511 web maps load. For ND these are plain GeoJSON files on `travelfiles.dot.nd.gov` (roads, cameras, plows, RWIS,
  work zones), which work today but could change without notice.
  Iowa DOT's CC BY 4.0 Midwest road-conditions layer covers five of the six states and is the backup.
- **RWIS from IEM is thin** (08/12/17): no live ND or KS rows, no SD pavement temperatures, visibility only in MN. Use
  ND and SD state feeds directly.
- **Viewpoints: 16-direction line-of-sight scores** at high spots on roads, not full viewsheds (09). Chaseability on
  H3 resolution-7 hexes with weights applied in the app (09). Places needs spec 03's road graph and bridges first.
- **The Wi-Fi-only iPad can only log whether data worked and how fast** (10). The LTE/5G log needs the iPhone, so the
  spec 06 logger should run on both devices.
- **SpotterNetwork's public feed contains names and some contact details** (10). The chaser-density layer must keep
  only position, heading and time.

### Reports, engine and pings (04, 05, 12)
- **No free way to read X remains** (05): the X API is pay-per-read only, and Nitter received cease-and-desist letters in
  2026. Keep browser automation watching one X List page; the X API is an optional paid plugin.
- **Facebook Graph API is out** (05): it needs App Review plus business verification, and RSS-Bridge removed its
  Facebook bridge. Browser automation only.
- **Run the engine from Task Scheduler at log-on, not as a Windows service** (05): a service can't show the browser
  window or tray icon.
- **ntfy.sh anonymous limits shape the feed** (05): 250 messages/day per IP, messages kept 12 h, 4,096 bytes each. Use a
  daily budget counter; the upgrade path is self-hosted ntfy exposed with Tailscale Funnel.
- **Time Sensitive pings are possible through the ntfy app** (05/12), not from our sideloaded app: priorities 4–5
  arrive as Time Sensitive.
- **Turn on per-account notifications in the X and Facebook phone apps** for instant pings (04/05). The engine's value
  is the map, de-duplication, ranking and replay.
- **HIFLD Open shut down on 2025-08-26** (04): sheriff numbers come from state sources (ND POST, NE PSAP list),
  utilities from EIA-861, ERs from CMS. NWS spotter phone lines aren't public: the owner enters his own.
- **Bluesky search without login only works on `api.bsky.app`** (04); `public.api.bsky.app` returns 403 for search.
- **Storm-track ETAs from IEM `nexrad_attr.geojson`** plus ProbSevere v3 motion (12): no Level III decoding.
- **Lightning is engine-first (GLM)** (11/12). No free live ground-strike feed exists, and Blitzortung needs a station.
  The 30-minute safety countdown starts by hand first.
- **NWS has no "ground blizzard" alert type** (12): the ping combines WSSI Blowing Snow, ASOS/RWIS visibility and
  gusts, and alert text.

### Chase tab and media (06, 07, 13, 18)
- **The volume-up shutter remote is not the primary MARK** (06): it only works with the app on screen and changes the
  radio volume on every press. Primary is the on-screen button plus an App Intent. The remote maps Enter/arrow keys,
  with volume-change detection as an opt-in fallback that never resets the volume. A Flic 2 button is optional for
  background marks.
- **Automatic chase start needs "Always" location**, so it's optional; manual start needs only When In Use (06).
- **iNWS was shut down on 2026-10-22** (06): link the NWS online report form and mPING instead.
- **Kestrel = manual quick entry** (06). The owner's meter is a Kestrel 3000: no Bluetooth, logging, export or pressure.
  CSV import from the Kestrel LiNK app is only for a future LiNK meter.
- **Premiere can't import markers from CSV** (07): generate an FCP7 XML sequence and use File ▸ Import. A small UXP
  plugin is plan B.
- **Add a clock-slate screen** to the Chase tab (big UTC clock + QR code) so camera offsets are measured by filming it
  (07).
- **`noaa-nexrad-level2` returns AccessDenied**; use `unidata-nexrad-level2` (07).
- **Python version** (07): current PyAV 19 and librosa 1.0.1 need Python 3.12. Use 3.12 in `tools/media/`, or pin older
  versions (RULES says 3.11+).
- **Don't bulk-fetch OSM raster tiles** for Wrapped maps (13); use USGS National Map tiles or our own PMTiles.
- **Damage indicators use the 2007 EF scale's 28 DIs** (18). ASCE 83 is still in committee. SPC's degree-of-damage
  tables are images and must be retyped.

### Research projects (14–17)
- **NAM 3 km, HREF, SREF and HiresW were retired on 2026-11-03** (SCN 26-48), replaced by RRFS v1 and REFS (15). The
  NOMADS `nam/prod` and `href/prod` folders return 404 (confirmed). Backtests before 2026-08-12 can only use HRRR.
- **One CI definition for 14 and 15**: first ≥35 dBZ at −10 °C (MRMS `Reflectivity_-10C`; `REFD` at 263 K in
  HRRR/RRFS).
- **No public LightningCast archive** (14): run CSPP Geo LightningCast on archived ABI (needs Linux: WSL2 or a cloud VM),
  and add MRMS `LightningProbabilityNext30/60min` as a second benchmark.
- **Use `noaa-goes16` for cases before 2025-04-07**, when GOES-19 became GOES-East (14). **Correct for parallax**: 8–20 km
  in ND.
- **WoFS has no public data** (11/15): it's a web-view link only. NWS's demonstration ran April 2025–September 2026.
- **NWS DAT tracks download as GeoJSON** from its ArcGIS REST service and are the damage finder's truth (16).
  Sentinel-1 drops to optional. Earth Search Landsat/Sentinel-1 files are requester-pays: use Planetary Computer or
  CDSE. MRMS on AWS starts 2020-10-14, so pick validation events from 2021 on.
- **Drift model** (17): no snow-age product exists, so derive it. Port NWS Aberdeen's `BlowingSnow()` function, whose
  code is in the page source of https://www.weather.gov/abr/BLSN-Model (confirmed by the coordinator). Replace the hard
  1,000 ft rule with Tabler's fetch factor. Get shelterbelts from the WRI/Meta 1 m canopy height (CC BY 4.0, needs
  credit); NLCD misses most of them.

### Rights and terms
- **Broadcastify** (19): the published terms require a commercial license for automated access, recording, relaying
  or use in third-party apps, and say Premium doesn't grant those rights. **The owner reports Broadcastify told him his use
  is OK (2026-12-11)**, so Storm Radio's mixer stays as it is. Keep that reply on file. Transcribing Broadcastify audio
  needs the OK to cover transcription; otherwise use our own SDR audio.
- **North Dakota's SIRN P25 system encrypts law enforcement** (AES-256), so a scanner is of limited use there (19).
- **Credits needed in the app**: OpenFreeMap/OSM, WRI/Meta canopy height (CC BY 4.0), Iowa DOT layers (CC BY 4.0),
  Open-Meteo (CC BY 4.0), Esri when used.

## Not verified (sandbox limits)
Some sources blocked this sandbox and should be rechecked from a normal machine or from GitHub Actions: Overpass (IP
ban), Geofabrik (connection resets), FCC broadband map downloads (403), kestrelmeters.com (406), PowerOutage.us
terms, Stadia docs, SpotterNetwork terms (404), Instagram Help Center. Also not yet tested in practice: MapLibre iOS
opening a local `pmtiles://file://` file, and the ad-hoc signing route for App Groups. Each file lists its own
unverified items.

## Answered by the owner
- **Engine host (05):** local reports are fine as long as the engine runs on his own computer. Build it for the home PC;
  no cloud VM.
- **Broadcastify (19):** Broadcastify told him his use is OK. The mixer stays as it is.
- **Kestrel (06):** a Kestrel 3000, so the Chase tab gets a manual quick-entry sheet; no import.
- **Watcher accounts (05):** a separate X account. For Facebook, use the gaming account (he has a personal and a
  gaming one and doesn't mind which), so the personal one is never at risk.
- **ND 511 (08):** ND has a 511 website (the NDDOT travel map). The research means there is no documented developer
  API; the app reads the same public GeoJSON files that site loads.

## Questions for the owner
Each file ends with its own list; these are the ones that block or shape a build.
- **SideStore on the iPad or Sideloadly from the PC?** It decides how the three-app limit and the widget App Group
  behave. (00, 12)
- **Truck facts**: 2WD or 4WD, stock height or lift/rack, tank size and mpg, factory front tow hooks? (08, 09, 10, 18)
- **Accounts and keys, all optional**: ArcGIS key for Esri imagery; mPING key; a dedicated alert mailbox; a
  Castle Rock 511 XML login as a backup; a Copernicus account only if Sentinel Hub is used. (01, 04, 05, 08, 16)
- **Offline storage budget** on the iPad (~2–3 GB for base map + terrain)? (01)
