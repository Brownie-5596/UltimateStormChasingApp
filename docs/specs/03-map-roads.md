# 03 — Map: roads, railroads, bridges + the data factory

**Goal:** know exactly what kind of road you're on and what's ahead, so you never get trapped. Also set up the
`data/` pipeline that every map layer module uses.

**Owns:** `data/` (framework: shared scripts, the GitHub Actions workflow, release naming), `data/pipelines/roads/`,
`App/Features/MapRoads/`, `Packages/RoadsCore/`.

## Data factory (shared framework)
- Python pipelines, one folder per module under `data/pipelines/<module>/`, each producing per-state PMTiles files
  (ND, SD, NE, MN, IA, KS to start; easy to add states).
- A GitHub Actions workflow builds them on demand and monthly, and uploads them to a GitHub release named
  `layers-<module>` with a `manifest.json` (file names, states, sizes, build date, version) that the app's download
  manager (spec 01) reads.
- If a job is too heavy for Actions, the same script runs on the PC or Google Cloud and uploads with `gh release upload`.
- README in `data/` explaining how to add a pipeline.

## Road layers
- **Road type and surface**: paved / gravel / dirt / minimum maintenance / 4WD trail, colored so transitions stand out
  ("pavement ends in 2 mi"). Combine OpenStreetMap tags, state DOT and county GIS, and Census TIGER classes as the
  research sweep recommends. Show the source and a confidence for each segment.
- **Speed limits**: posted where known; otherwise "unknown — state default applies", clearly marked.
- **Dead ends, gates, minimum-maintenance signs, seasonal roads.**
- **Railroad lines and crossings** (FRA crossing inventory + OSM): crossing type (gates, lights, signs only), and a
  "long freight trains block this road" note for busy lines.
- **Bridges** from the National Bridge Inventory: overpass vs. river/creek bridge, posted clearance. Tap: type, year,
  clearance. (Used by spec 08 black ice and spec 09 hail shelters.)
- **Rivers with few crossings**: highlight big rivers (Missouri, Red, James, Platte…) and show where the nearest
  crossings are in each direction.
- **Stop signs and uncontrolled intersections**: approaching a rural intersection at speed, warn
  "stop sign ahead" or "uncontrolled intersection" (running stop signs is the top cause of chaser crash deaths).
- **My driven roads**: every road segment the owner has driven (from ChaseKit's track), colored by how recently.
- **My corrections**: long-press a road to mark it "gravel", "dirt", "minimum maintenance", "impassable when wet",
  "closed"; corrections override the data and are exported for the pipeline to fold in.
- **Surface detection from the phone**: optional — while driving, the accelerometer's vibration pattern suggests
  paved vs. gravel; logged with GPS and offered as corrections.

## Driving alerts (spoken through the radio's speech queue at a low priority, with a short tone)
Pavement ends ahead; railroad crossing ahead; stop sign ahead; dead end ahead; minimum-maintenance road ahead.
Each alert on/off, distance, and quiet while a warning is being read.

## Done when
- Pipeline builds roads PMTiles for at least ND and NE and publishes them with a manifest.
- The app downloads and shows the layers, cards and driving alerts.
- Corrections and driven roads work offline.

## Status
**Built (first version), ND and NE published.** Release `layers-roads` holds, per state, `roads-<st>.pmtiles`
(z5–14), `roads-<st>-ahead.json` (the driving-alert index) and `roads-<st>-surface.json` (the unpaved-roads lookup for
surface detection), plus `manifest.json`. Run the "Data layers (offline map files)" workflow with more states to add
SD, MN, IA, KS (their DOT surface layers are already wired in `data/pipelines/roads/sources.py`).

Done: data factory (`data/factory/`, `data/build.py`, the workflow), road surface with source and confidence and
transitions, speed limits (posted or "state default" for ND and NE), dead ends, gates, seasonal and minimum-maintenance
roads, FRA crossings (gates / lights / signs, busy lines, the railroad's emergency number) and lines, NBI bridges,
big rivers with nearest crossings each way, mapped and probable stop signs, T intersections and uncontrolled
intersections, roads I've driven, road fixes (exported as GeoJSON for `data/pipelines/roads/corrections/`), surface
detection, and the driving alerts with per-alert on/off and distance (Settings › Roads & driving alerts).

Decisions changed or added:
- **Fixes start from a road's card ("Fix this road")**, not a long-press: the map engine (spec 01) has no long-press
  hook for modules yet. Adding one there would be a small change for a later session.
- **Rivers come from OpenStreetMap** (`waterway=river`, long named rivers) instead of NHDPlus: much smaller download,
  and good enough to find crossings.
- **Stop signs**: mapped ones are few in the countryside, so the pipeline also marks "probable" stops (a minor road
  meeting a bigger or paved road) and labels them that way. Town grids are left out.
- **Busy railroad**: 20 trains a day or more (changeable in settings).
- **Surface detection** compares what the iPad feels with the downloaded unpaved-roads lookup and only keeps the
  differences, as suggestions you keep or throw away. A kept sensor fix never overrides state DOT or detailed OSM data
  when the pipeline folds it in.
- **No routing graph yet**: spec 10 (escape routes) will add one when it needs it.

Not done: NE has no statewide DOT surface layer (OpenStreetMap only); speed defaults are only filled in for ND and NE.

