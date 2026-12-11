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
_Not started._
