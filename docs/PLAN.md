# Master plan

One app on the iPad and iPhone, plus helpers that run on the PC or a small cloud server.

## The app: five tabs

| Tab | What's in it |
|---|---|
| **Radio** | Storm Radio's radio as it is today, plus new pings (spec 12) |
| **Feed** | Storm Radio's Radio feed and NWS offices feed, plus a new **Local** section: the local reports feed, who-to-call card and report formatter (spec 04) |
| **Map** | The chase map on MapLibre with switchable satellite imagery and every layer: roads, hazards, places, viewpoints, chaseability, tools (specs 01, 03, 08, 09, 10) |
| **Dashboard** | Storm Radio's Products tab plus weather-wall panels, modes, and a night & photo section (spec 11) |
| **Chase** | Mark button, chase log, timers, recovery log, guides, achievements, plus Storm Radio's Chasers (livestreams) as a section (spec 06) |

Settings stays a sheet (gear on the Radio tab), as in Storm Radio.

## Helpers outside the app

| Helper | Runs on | What it does |
|---|---|---|
| Background engine (spec 05) | The owner's PC (or a small cloud server) while he chases | Watches local report sources (X, Facebook pages, Bluesky, email alerts, NWS), sends pings through ntfy, publishes feeds the app reads |
| Data factory (`data/`, started in spec 03) | GitHub Actions, or the PC / Google Cloud for heavy jobs | Builds offline map layers (PMTiles) per state and publishes them as GitHub release files |
| Media tools (spec 07, 13) | Windows PC | Lightning flash timecodes, sprite frames, mark-button sync, geotagging, Chase Wrapped, HUD overlay |
| Research projects (specs 14–17) | PC or Google Cloud | Storm initiation detector, initiation timing, damage finder, drift map. Proofs of concept first |

## Map decisions (from planning)
- **Engine: MapLibre Native for iOS** (free, open source, Swift Package). Full control of sources and styling,
  PMTiles support, offline downloads. Not Apple Maps.
- **Satellite / aerial imagery, switchable in the app:**
  - **USGS Imagery (NAIP)**: free, public domain, no key, high-res US aerial (about 0.6–1 m). Default.
  - **Esri World Imagery**: high-res, sharper in many places; needs a free ArcGIS developer key (free monthly tile
    allowance). Its normal layer is not meant for offline export.
  - Optional extras behind keys (MapTiler, Mapbox satellite) if the research sweep finds them worth it.
  - Recent imagery for after-storm checks (Sentinel-2 etc.) belongs to the damage finder (spec 16).
- **Base map**: a free vector base map (the research sweep confirms the provider, e.g. OpenFreeMap or a Protomaps
  PMTiles build), plus hillshade.
- **Offline**: our own layers are PMTiles files downloaded per state into the app. Streaming PMTiles sources can't be
  saved as offline packs, so "offline" means "download the state's files".

## Modules, owners and build order

| # | Module | Owns (folders) | Depends on | Wave |
|---|---|---|---|---|
| 00 | Foundation: copy Storm Radio, tabs, shared kit, release channel | everything at first; afterwards `App/ContentView`, `Packages/ChaseKit`, CI | – | 0 |
| 02 | Research sweep (no app code) | `docs/research/` | – | 0 |
| 07 | Media tools: lightning timecodes, sprites, mark sync, geotag | `tools/media/` (except `hud/`, `wrapped/`) | – | 0 |
| 18 | Guides content: recovery hookups, damage indicators | `docs/guides/` | – | 0 |
| 01 | Map engine, imagery switcher, layer system, offline downloads | `App/Map/`, `Packages/MapCore/` | 00 | 1 |
| 04 | Feed › Local: reports feed, who-to-call, report formatter | `App/Features/Local/`, `Packages/LocalCore/` | 00 (05 for live data) | 1 |
| 05 | Background engine + ntfy pings | `engine/` | 02 helpful | 1 |
| 06 | Chase tab | `App/Features/Chase/`, `Packages/ChaseLogCore/` | 00 | 1 |
| 20 | Fixes from Wave 1 testing (map hookups, all alerts on the map, icons, imagery speed…) | `App/Map/`, `Packages/MapCore/`, `App/Features/Local/`, `Packages/LocalCore/`, `App/Features/Chase/`, `Packages/ChaseLogCore/` | 01, 04, 06 | 1 fixes |
| 21 | Tow-eye lookup: can you pull with it? (manual research) | `docs/guides/recovery/tow-eye-lookup.*`, `TowEye.swift`, the tow-eye lookup view | 06, 18 | 1 fixes |
| 27 | Core check: hail, echo tops, rotation and ways out before entering a core | `App/Features/CoreCheck/`, `Packages/CoreCheckCore/` | 03, 08, 10, 11 | anytime |
| 26 | Trusted sources, damage watch, PC-to-iPad link | `engine/`, `Packages/LocalCore/`, `App/Features/Local/` | 04, 05 | anytime |
| 25 | Storm watch: turning storms, rotation trend, debris signatures (proof of concept) | `research/storm-watch/` | 16 (feeds it) | anytime |
| 24 | Swarm plan: storm-ready build, then specs 08–10 and 13–17 | coordinates the specs it lists | all | next |
| 23 | State and county borders: all states, every zoom, style controls | `App/Map/`, `Packages/MapCore/`, `data/pipelines/borders/` | 01 | anytime |
| 22 | Nebraska road surfaces from NDOT county maps | `data/pipelines/roads/` | 03 | anytime |
| 03 | Map: roads, railroads, bridges + data factory | `data/` (framework), `data/pipelines/roads/`, `App/Features/MapRoads/`, `Packages/RoadsCore/` | 01 | 2 |
| 11 | Dashboard tab + night & photo | `App/Features/Dashboard/`, `Packages/DashboardCore/` | 00 | 2 |
| 12 | Radio additions (new pings, README ideas) | `App/Features/RadioPlus/`, small hooks in StormRadioCore | 00, 05 | 2 |
| 08 | Map: hazards (mud, flood, deer, black ice, 511, drifting…) | `App/Features/MapHazards/`, `Packages/HazardsCore/`, `data/pipelines/hazards/` | 01, 03 | 3 |
| 09 | Map: places, viewpoints, chaseability | `App/Features/MapPlaces/`, `Packages/PlacesCore/`, `data/pipelines/places/` | 01, 03 | 3 |
| 10 | Map: tools (escape, intercept, chaser traffic, cell signal) | `App/Features/MapTools/`, `Packages/MapToolsCore/` | 01, 03 | 3 |
| 13 | Chase Wrapped + HUD overlay | `tools/media/wrapped/`, `tools/media/hud/` | 06 export format | anytime |
| 14 | Storm initiation detector (proof of concept) | `research/initiation-detector/` | 02 | anytime |
| 15 | Initiation timing | `research/initiation-timing/` | 02 | anytime |
| 16 | Damage finder (proof of concept) | `research/damage-finder/` | 02 | anytime |
| 17 | Snow driftability + drift map | `research/drift-map/`, later `data/pipelines/drift/` | 02 | anytime |
| 19 | Later: hail impact counter, GR2Analyst placefiles, SDR scanner | – | – | later |
| 99 | Integration (after each wave) | merges, fixes | – | after each wave |

Run 2–3 sessions at a time at first. After each wave, run spec 99 to merge, fix, build and test on the iPad.

## Already in Storm Radio (don't rebuild)
Watch/MD/outlook alerts and HWO spotter activation; damage survey parsing with map and speech (the NWS survey watcher);
chaser livestreams and SpotterNetwork positions; Broadcastify scanner mixer; LSR, SpotterNetwork and mPING reports;
sunset countdown; no-signal warning; Data Saver; Siri shortcuts; past-event replay; settings export and web editor.
