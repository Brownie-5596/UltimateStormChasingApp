# 02 — Research sweep (no app code)

**Goal:** before building, check for every module whether something already exists (apps, open-source code, official
products) and which free data sources to use, so the build sessions copy what works instead of guessing.

**Owns:** `docs/research/` only. Don't write app code.

## How
- Use subagents in parallel, one per group of specs (map; reports and engine; chase tab and media; dashboard and radio;
  research projects). Each subagent reads the specs it covers and searches the web.
- For each spec, write `docs/research/<spec file name>` with:
  1. **Already exists**: apps, sites, open-source projects, NOAA/NWS/university products doing the same thing; what to
     copy or learn from; anything that makes our version unnecessary.
  2. **Data sources**: name, URL, format, update rate, coverage (ND/SD/NE/MN/IA/KS), license/terms, key needed?,
     free limits, and whether it works offline.
  3. **Gaps and blockers**: what isn't possible on a sideloaded free-Apple-ID iPad app (e.g. iOS doesn't give apps the
     cellular signal strength), and the best workaround.
  4. **Recommendation**: the exact approach for the build session, in a few bullets.
- Then write `docs/research/SUMMARY.md`: one line per spec, and a list of decisions that change the plan.

## Must answer
- Map (01): best free vector base map for MapLibre (OpenFreeMap, Protomaps, others), and its offline terms;
  confirm USGS Imagery Only and NAIP service URLs and max zoom; Esri World Imagery key setup and terms; other
  satellite options worth adding; MapLibre iOS offline and PMTiles from local files.
- Roads (03): road surface / type / speed limit sources (OpenStreetMap coverage in rural ND/NE, NDDOT and Nebraska DOT
  GIS, county GIS, Census TIGER 4WD class), minimum-maintenance roads, FRA railroad crossing inventory, National
  Bridge Inventory, rivers and their crossings.
- Hazards (08): flood inundation mapping and low-water crossing lists, soils (clay), MRMS rainfall, WSSI ground
  blizzard/blowing snow GIS, NWS blowing snow models, road weather sensors (RWIS) pavement temperature feeds for
  ND/NE/MN/SD, 511 data feeds for each state (including the Iowa open-data road conditions set), plow cameras/trackers,
  deer–vehicle collision data.
- Places (09): gas station data and pay-at-pump signals, covered parking / canopies / car washes and clearance heights,
  3DEP elevation, tree canopy (NLCD), viewshed tools.
- Tools (10): offline routing on iOS (e.g. on-device routing engines vs. a simple graph from our road layer),
  SpotterNetwork positions, cell coverage data (FCC maps) and what an iOS app can measure itself.
- Local reports (04/05): logged-in browser automation for X and Facebook pages (Playwright with a saved profile), safe
  polling rates, Bluesky API, Nixle/email alerts by county, ntfy (self-host vs ntfy.sh limits, iOS app), NWS office
  phone numbers, sheriff non-emergency numbers by county, utility service territories and outage numbers.
- Chase tab (06): what iOS allows for a Bluetooth shutter remote as a mark button, background location for a GPS log,
  Kestrel weather meter export (his is a red Kestrel model; check which models have Kestrel LiNK).
- Dashboard (11): Warn-on-Forecast viewer images, LightningCast and ProbSevere imagery, WSSI images, point model
  soundings (free pressure-level data APIs vs. an engine-rendered SounderPy image), radar VAD wind profiles,
  sprite viewing geometry, moon/Milky Way calculations.
- Media (07/13): finding flash frames in video, Insta360 .insv handling, importing markers into Premiere Pro,
  exiftool geotagging of Sony .ARW files with a GPX track, Instagram carousel sizes.
- Research (14–17): GOES-19 ABI and GLM on AWS, MRMS on AWS, LightningCast as a benchmark, convective initiation
  literature (SATCAST etc.), HRRR/RRFS/HREF access, Sentinel-1/2 access, NWS Damage Assessment Toolkit archive,
  NOHRSC snow depth and age.

## Done when
Every spec 01–19 has a research file and SUMMARY.md exists. Open one pull request.

## Status
_Done 2026-12-11._ `docs/research/` has one file for each of specs 00, 01 and 03–19, plus `SUMMARY.md`. Specs 02 and
99 are process specs and have no research file. Map work ran as two agents (map core; map layers) instead of one,
and the 00 foundation research was added to the dashboard/radio group. Decisions that change the plan are listed in
`docs/research/SUMMARY.md`; `docs/PLAN.md` itself was not edited.
