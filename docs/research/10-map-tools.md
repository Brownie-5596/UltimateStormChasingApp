# Research — 10 Map: tools (escape, intercept, chaser traffic, cell signal)

> Spec: `docs/specs/10-map-tools.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

## 1. Already exists

### Offline routing on iOS

| Option | Link | What it is | License | Fit for us |
|---|---|---|---|---|
| **valhalla-mobile** (Rallista) | https://github.com/Rallista/valhalla-mobile ✅ · SPM `https://github.com/rallista/valhalla-mobile.git` | Valhalla (3.9.x fork) compiled for iOS/Android; `route` (also OSRM-format output), `sources_to_targets` (matrix), `trace_route`, `trace_attributes`, `height`, all against tiles on the device. **No `isochrone`, `locate`, `optimized_route`.** | MIT (Valhalla itself MIT) | Real turn-by-turn quality, but: needs Valhalla tiles built per state (`valhalla_build_tiles`, Docker in Actions), iOS needs a pre-built xcframework (`./build.sh ios`), binary size not documented (unverified; expect tens of MB). Custom costs only through Valhalla costing options and `exclude_polygons` — can't directly use our surface/confidence/user corrections or "muddy after rain". Latest 0.6.6 on Swift Package Index, active (✅). |
| Ferrostar (Stadia Maps) | https://stadiamaps.github.io/ferrostar/ | Navigation **UI/guidance** SDK (Rust core, SwiftUI, MapLibre). Not a routing engine; accepts a custom route provider "for local/offline use" | BSD (per Stadia docs) | Only if we later want turn-by-turn voice guidance on top of our own routes. Not needed for escape/intercept. |
| MapLibre Navigation iOS | https://github.com/maplibre/maplibre-navigation-ios | Fork of old Mapbox Navigation SDK; needs a route from an OSRM/Valhalla-style service | MIT/ISC | Same as Ferrostar; README itself points new projects to Ferrostar. |
| GraphHopper | https://github.com/graphhopper/graphhopper | Java routing engine | Apache-2 | No maintained iOS build (old j2objc port only) — ❌ on iPad. |
| OSRM | https://github.com/Project-OSRM/osrm-backend | C++ engine | BSD-2 | No maintained iOS package; contraction hierarchies don't allow per-query custom weights (storm/mud) — ❌. |
| Mapbox Navigation SDK v3 | docs.mapbox.com | Proprietary, Mapbox maps only, token + MAU billing | proprietary | ❌ (not MapLibre, not free-only). |
| **Our own graph + Dijkstra/A\*** in Swift | – | CSR graph built by the spec 03 pipeline, searched in `MapToolsCore` | ours | ✅ Recommended (§4). Full control of costs (surface, wet roads, closures, rail, user corrections, time-varying storm polygon), Linux-testable, tiny, no native build. |

### Geometry helpers
- **turf-swift** (Mapbox) — https://github.com/mapbox/turf-swift ✅, ISC, v4.x, builds on Linux with SPM. Distance, destination point, bearing, polygon contains, line slice, nearest point on line. Good fit for `MapToolsCore` (it has no MapLibre/UIKit dependency).
- No ready-made "storm intercept" library exists; the math is small (below).

### Chaser apps doing parts of this
- RadarScope / RadarOmega / GR2Analyst show SpotterNetwork positions and storm tracks; none offers offline escape routing over unpaved-road data. Storm Radio already shows SpotterNetwork positions and livestreams — reuse that code (PLAN.md "Already in Storm Radio").

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Our roads layer + routing graph (spec 03) | GitHub release `layers-roads` | PMTiles + `roadgraph-<ST>.bin` | monthly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL (OSM-derived) + public DOT data | No | – | ✅ | – (to be built) |
| SpotterNetwork positions (placefile) | `https://www.spotternetwork.org/feeds/gr.txt` · no-names variant `…/feeds/gr-no.txt` · reports `…/feeds/reports.txt` | GRLevelX placefile text (`Refresh: 1` = 1 min) | ~1 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Terms page 404 (unverified); positions are shared by members for spotting | No | be polite: ≥ 60 s polling | ❌ live only | ✅ 200 (379 positions at 02:06 UTC) |
| Storm Radio chaser livestreams | (existing Storm Radio code) | – | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | per source | – | – | ❌ | not re-checked |
| NWS alerts (warning motion) | `https://api.weather.gov/alerts/active` → `properties.parameters.eventMotionDescription` | GeoJSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain; User-Agent required | No | fair use | last copy cached | ✅ 200 (no active warning carried a motion line at check time, so the field format wasn't observed — Storm Radio already parses warnings) |
| IEM NEXRAD storm attributes | `https://mesonet.agron.iastate.edu/geojson/nexrad_attr.geojson` | GeoJSON points per storm cell: `nexrad`, `storm_id`, `drct` (deg), `sknt` (kt), `tvs`, `meso`, `poh`, `posh`, `max_size`, `valid` | ~5 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM (Iowa State), free; credit IEM | No | fair use | ❌ | ✅ 200 |
| NOAA MRMS ProbSevere v3 | `https://mrms.ncep.noaa.gov/ProbSevere/PROBSEVERE/` (latest `MRMS_PROBSEVERE_YYYYMMDD_HHMMSS.json`; old path `/data/ProbSevere/…` 301-redirects) | GeoJSON polygons with `MOTION_EAST`, `MOTION_SOUTH` (m/s per CIMSS docs — unverified), `ProbSevere`, `ProbTor`, `ProbHail`, `ProbWind`, `ID` | ~2 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA public | No | – | ❌ | ✅ 200 (19 objects, 58 KB) |
| FCC National Broadband Map – mobile coverage | https://broadbandmap.fcc.gov/data-download/nationwide-data (help: help.bdc.fcc.gov article 43909220634651) | Shapefile/GeoPackage per provider × state × technology (3G/4G/5G), **H3 resolution-9 hexagons** + raw propagation polygons | twice a year (BDC "as of" dates) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public | Bulk API needs a free account + token (unverified) | – | ✅ after conversion | ⚠️ 403 to scripts; details from FCC help snippets (unverified) |
| OpenCelliD | https://opencellid.org ✅ | CSV of cell tower *locations* (not coverage) | daily | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | CC BY-SA 4.0 | Free API key | (unverified) | ✅ | ✅ 200 home page |
| Mozilla Location Service | location.services.mozilla.com | – | – | – | – | – | – | – | – | Retired in 2024 | – | – | – | ✅ endpoint now returns only `{"request_time","country"}` |
| Our own signal log (spec 06) | app | JSON lines | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ours | No | – | ✅ | – |

Notes:
- **SpotterNetwork placefile format** (per object): `Object: <lat>,<lon>` / `Icon: 0,0,<heading 000–359>,<sheet>,<icon index>,"<name>\n<YYYY-MM-DD HH:MM:SS UTC>\n<STATIONARY|moving…>…"` / `Text: …` / `End:`. **Privacy:** both `gr.txt` and `gr-no.txt` embed member names and sometimes phone numbers/emails in the tooltip text. For the density layer parse only lat, lon, heading and timestamp, drop everything else immediately, and never log or export the tooltip text.
- **Warning motion:** the NWS text product's `TIME...MOT...LOC` line (in the API as `eventMotionDescription`) gives time, direction (deg, where the storm comes *from*), speed (kt) and one or more lat/lon points. Use it first; fall back to the nearest ProbSevere object (motion vector) or IEM storm attribute (`drct`/`sknt`, also "from" direction), or a user tap + two-point drag.

## 3. Gaps and blockers

| Gap | Why | Workaround |
|---|---|---|
| **No signal-strength API on iOS** | Apple exposes no RSSI/RSRP/bars to apps; private frameworks need entitlements a free Apple ID can't get | Measure what we can (below) and use "data worked / failed / slow" as the signal metric. |
| **Wi-Fi-only iPad on a phone hotspot sees no cellular info at all** | iPad has no cellular radio; CoreTelephony returns nothing | Log on the **iPhone** too: `CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology` (iOS 12+; values `CTRadioAccessTechnologyLTE`, `…NRNSA` (iOS 14.1+), `…NR`, `…WCDMA`, …; `nil` when not registered). Carrier name is gone (`CTCarrier` deprecated in iOS 16). On the iPad, log `NWPathMonitor` (`status`, `usesInterfaceType(.wifi)`, `isExpensive` — **true for Personal Hotspot** per Apple docs, `isConstrained` = Low Data Mode) plus active probes. |
| What an app *can* measure | – | (1) path up/down events from NWPathMonitor; (2) a tiny HTTPS probe every 30–60 s while moving (HEAD to a fast endpoint, e.g. our GitHub release CDN or api.weather.gov) → success, latency, and occasionally bytes/s from a real download; (3) iPhone only: radio access technology. Combine with GPS from the chase log. |
| iPhone background logging | App must stay alive in the background | Background location mode (allowed for sideloaded apps — check in spec 06 research); log only when moving. Sync to the iPad via the PC engine or an export file (no push). |
| FCC coverage is carrier-claimed and optimistic | Modelled, not measured | Show as a faint background ("carrier claims") under our measured log; let the owner pick his carrier. |
| FCC bulk download needs an account/API token | (unverified) | The owner downloads his carrier's state files once (or creates an account for the pipeline); pipeline converts hexes to PMTiles. |
| Routing graph size on the iPad | Must fit memory | Estimate: ND ≈ 150k ways → ~400–600k directed edges; CSR with float32 coords + 12 bytes per edge ≈ 10–20 MB per state (estimate, not measured). Load one or two states at a time; memory-map the file. |
| Turn restrictions / one-ways | Rural roads rarely have them | Honour OSM `oneway`; ignore turn restrictions (acceptable for escape/intercept on section-line roads). |
| SpotterNetwork terms unknown | ToS page 404 | Use for personal display only, poll ≤ once/min (Storm Radio already does). |
| "Storm-side" logic needs a hook/core region | No public hook geometry | Approximate: core = ProbSevere polygon or warning polygon; hook region = the right-rear quadrant relative to storm motion (configurable radius); warn when a route's segments enter it within the next N minutes. |

## 4. Recommendation

- **Routing: our own graph, not an on-device engine.**
  - Spec 03 pipeline writes `roadgraph-<ST>.bin` next to the roads PMTiles: nodes (int32 id, float32 lat/lon), CSR adjacency, per edge: length (m), `surface_class`, `speed_kmh` (posted or default), flags (oneway, dead_end_branch, min_maint, rail_crossing id, bridge id, river_crossing, user_closed), OSM/DOT ids. Little-endian, versioned header. Prune `highway=service|footway|path`, keep tracks (flagged).
  - `MapToolsCore` (Linux-testable): load/mmap graph; snap GPS to nearest edge (grid index); **one-to-all Dijkstra** (gives drive-time field for intercept and escape in one pass) and A\* for point-to-point. Cost = length / speed × multipliers: gravel ×1.3, dirt ×2 (×∞ if "muddy after rain" from spec 08), trail/min-maint ×∞ unless allowed, slow rail crossing +60 s if `busy`, closed roads ∞. Dead ends handled by penalising edges in dead-end branches (precomputed: edges not on any 2-edge-connected component path to the main network).
  - Keep `valhalla-mobile` as a documented option only if turn-by-turn voice guidance is wanted later (then pair with Ferrostar).
- **Escape check:** storm position P0, motion vector v (from warning → ProbSevere → IEM → tap). Build the threat swath for T = 0…60 min: union of circles of radius r(t) = r0 + k·t around P0 + v·t (r0 ~ 5–8 km, widening for uncertainty), or the warning polygon extended along v. Run Dijkstra from the user's position; an edge is blocked if the vehicle reaches it at time t while it lies inside the swath at t. Rank exits = reachable nodes outside the swath's 60-min footprint by arrival time, preferring paved, and avoiding exits beyond a river with no crossing before the swath. Show the best 3 routes.
- **Intercept calculator:** for candidate intercept points along the storm's future track (every 5 min, offset 3–8 km to the right of track for a classic supercell view, configurable), take arrival time from the one-to-all Dijkstra and keep points where `driveTime(point) < stormArrival(point) − margin`. Report drive time, distance, whether arrival is before sunset (use Storm Radio's sunset code), and fuel: `distance / mpg` vs. gallons left (from last fill-up in the chase log or a prompt).
- **Storm-side check:** compute bearing of each route segment relative to the storm's motion; warn when the route enters the core polygon or the right-rear/hook quadrant within the next 15 min.
- **Geometry:** turf-swift (ISC) for distance/bearing/destination/point-in-polygon; local equirectangular projection around the user for fast math.
- **Chaser traffic:** poll `gr-no.txt` once a minute while the Map tab or a chase is active, parse lat/lon/heading/time only, drop positions older than 15–30 min, render as a MapLibre `heatmap` layer (GeoJSON source) and compute "busy road ahead" = count of positions within 300 m of the road ahead in the next 10 mi. Livestream taps reuse Storm Radio's chaser code.
- **Cell signal layer:**
  - From spec 06's log: points with `{time, lat, lon, ok, latency_ms, kbps?, rat?, device}` → GeoJSON → `circle`/line layer coloured by quality; "dead zone ahead" = route segments within 500 m of ≥ 2 past failures and no recent success.
  - Optional background: pipeline converts FCC mobile hexes (H3 r9) for the owner's carrier, 4G/5G outdoor-stationary, into `coverage-<carrier>-<ST>.pmtiles` (tippecanoe), release `layers-coverage`.
- **Skip:** GraphHopper, OSRM, Mapbox Navigation, OpenCelliD (tower locations don't tell coverage), Mozilla Location Service (dead).

## 5. Decisions that change the plan

- **Routing engine decided: a custom road graph built by spec 03's pipeline + Dijkstra/A\* in `MapToolsCore`**, not an on-device engine (valhalla-mobile is the only viable engine; kept as a later option). This means **spec 03 must also publish `roadgraph-<ST>.bin`** in `layers-roads`.
- **Storm motion fallbacks:** besides warning motion and tap, use NOAA MRMS **ProbSevere** objects (motion vector + polygon) and **IEM NEXRAD storm attributes** (`drct`/`sknt`). Not in the spec today.
- **Cell signal = "did data work" from active probes, not signal strength.** On the Wi-Fi-only iPad only connectivity/latency can be measured; radio technology (LTE/5G) can only be logged by the app running on the iPhone. Spec 06's logger should run on both devices.
- **SpotterNetwork feed contains personal details** even in the "no names" variant; the density layer must parse positions only.
- **FCC coverage needs the owner's carrier choice** and likely a manual or account-based download.

## 6. Open questions for the owner

- Which mobile carrier is your phone on (for the optional FCC coverage background)? Willing to create a free FCC broadband-map account (or download the state files by hand once)?
- Default rules for escape/intercept: allow gravel always? Allow dirt/trail only if not rained on in the last 24 h? Never minimum-maintenance roads?
- Your truck's typical mpg and tank size (for the fuel check), or should it always ask?
