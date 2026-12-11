# Research — 03 Map: roads, railroads, bridges + the data factory

> Spec: `docs/specs/03-map-roads.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Headline findings:
- **ND, SD, MN, IA and KS DOTs publish statewide surface type for local (county/township) roads as public ArcGIS services.** North Dakota's even separates *Gravel / Graded & Drained / Unimproved / Trail / Seldom Used Trails*. Nebraska is the exception: no public surface layer found, so Nebraska relies on OpenStreetMap (79% of its rural roads carry a `surface` tag).
- OSM surface coverage measured with Overpass on 2026-12-11 (ways with `highway=unclassified|track`):

| State | Ways | with `surface` | `unpaved` | `gravel` | `dirt`/`ground` | with `maxspeed` | still `tiger:reviewed=no` |
|---|---|---|---|---|---|---|---|
| ND | 105,527 | 103,806 (98%) | 101,811 | 572 | 141 | <1% of unclassified; 4% of all road classes | ~87% (all classes) |
| NE | 38,802 | 30,731 (79%) | 21,499 | 4,180 | 512 | 27,953 (72%) | 23,393 (60%) |
| SD | 30,131 | 12,921 (43%) | 8,652 | 1,773 | 946 | 224 (<1%) | 17,132 (57%) |
| MN, IA, KS | not measured (Overpass mirror returned 504 three times) | | | | | | |

  ND OSM roads are almost all tagged just `surface=unpaved` (an old bulk tag), so OSM tells paved vs. not, but **not gravel vs. dirt vs. trail** — the NDDOT layer does.

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| OsmAnd / Organic Maps | apps | Offline maps that colour unpaved roads and route around them | GPL / Apache | Their "avoid unpaved" routing uses the same OSM `surface`/`tracktype` tags; nothing chase-specific. |
| onX Offroad, Gaia GPS | apps (paid) | Show road surface/4WD classes, offline | proprietary | Proves the colour scheme idea; no data to reuse. |
| NDDOT / SDDOT / Iowa DOT / KDOT / MnDOT web maps | see §2 | Official surface maps | public | The data in §2 is what these maps draw. |
| tippecanoe (Felt) | https://github.com/felt/tippecanoe ✅ | GeoJSON/FlatGeobuf → PMTiles directly (`-o x.pmtiles`) | BSD-2 | Main tile builder for our own layers. Flags for lines: `-zg --drop-densest-as-needed --extend-zooms-if-still-dropping -l roads`. Ubuntu: build from source (`make -j && make install`, needs `libsqlite3-dev zlib1g-dev`, C++17). v2.x. |
| Planetiler | https://github.com/onthegomap/planetiler ✅ | OSM `.pbf` → PMTiles, YAML or Java profiles | Apache-2 | Use if building OSM-derived layers straight from Geofabrik with a YAML schema; needs Java 25+ (or the single-file launcher), heap ≈ 0.5× PBF size, disk 5–10× PBF. |
| go-pmtiles CLI | https://github.com/protomaps/go-pmtiles (v1.31.2, 2026-07-22 via Go proxy ✅) | `extract`, `convert`, `show`, `verify`, `upload` | BSD-3 | `go install github.com/protomaps/go-pmtiles@v1.31.2` worked here in ~1 min; or download the release binary. |
| osmium-tool / pyosmium | https://osmcode.org (unverified this session) | Filter/clip `.pbf`, read tags in Python | GPL-3 / BSD-2 | `osmium tags-filter nd.osm.pbf w/highway w/railway n/railway=level_crossing n/highway=stop` to shrink inputs. |

Nothing makes our layer unnecessary: no free product merges DOT surface + OSM + TIGER with confidence per segment for these states.

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| OSM state extracts (Geofabrik) | `https://download.geofabrik.de/north-america/us/<state>-latest.osm.pbf` (ND 123 MB, SD 48.8 MB, NE 97.2 MB, MN 280 MB, IA 129 MB, KS 113 MB) | `.osm.pbf` (+ shp, gpkg) | daily | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL 1.0, "© OpenStreetMap contributors" | No | none stated | build input | ✅ via WebFetch; ⚠️ curl from this sandbox got connection resets (proxy) — should work from GitHub Actions |
| OSM live counts (Overpass) | `https://maps.mail.ru/osm/tools/overpass/api/interpreter` (overpass-api.de reset here) | JSON | minutely | ✅ | ✅ | ✅ | ⚠️ 504 | ⚠️ 504 | ⚠️ 504 | ODbL | No | fair use | ❌ (research only) | ✅ for ND/NE/SD |
| **NDDOT / ND GIS Hub "County and City Roads"** | `https://ndgishub.nd.gov/arcgis/rest/services/All_Transportation/MapServer/13` | ArcGIS MapServer (query JSON/GeoJSON/PBF, 5,000 per page) | weekly | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | State public data (ND GIS Hub); no license text found | No | – | build input | ✅ 200 |
| NDDOT weekly downloads | `https://www.dot.nd.gov/gis/downloads/roads_county.gdb.zip`, `roads_state.gdb.zip`, `segments.gdb.zip`, `speed_zones.gdb.zip`, `bridge.gdb.zip`, `roads_ref_pts.gdb.zip` | zipped FileGDB | weekly | ✅ | | | | | | public | No | – | build input | ⚠️ 503 to scripts on 2026-12-11 (page lists them; use the Hub service instead) |
| SDDOT Local Roads | `https://sdgis.sd.gov/dot/rest/services/TIM/Transportation_Roads/MapServer/2` | ArcGIS (2,000 per page) | monthly (per search snippet) | | ✅ | | | | | public (SDDOT) | No | – | build input | ✅ 200 |
| Nebraska NG911 Street Centerlines | `https://giscat.ne.gov/enterprise/rest/services/Street_Centerlines/MapServer/0` | ArcGIS | ongoing (PSAPs) | | | ✅ | | | | public (NE PSC / NITC) | No | – | build input | ✅ 200; 300,161 segments, **83,311 with `SpeedLimit` > 0**; `RoadClass` mostly "LOCAL"; **no surface field** |
| Nebraska DOT Speed Limits | `https://giscat.ne.gov/enterprise/rest/services/Speed_Limits/MapServer/0` | ArcGIS (state highways, `SPD_LMT_Q`) | – | | | ✅ | | | | public | No | – | build input | ✅ 200 |
| Nebraska other DOT layers | `https://giscat.ne.gov/enterprise/rest/services/` → `Highways_DOT_NE`, `Railroads_Crossing`, `Bridges`; `https://giscat.ne.gov/dot/rest/services/` → `PavementConditionDOT`, `HighwayShoulderWidthDOT`, `HighwayCamerasDOT`, `CountyNFCEmergencyReliefDOT` | ArcGIS | – | | | ✅ | | | | public | No | – | build input | ✅ 200 (service lists) |
| MnDOT Basic Pavement Type | `https://webgis.dot.state.mn.us/65agsf1/rest/services/sdw_incdt/BASIC_PAVEMENT_TYPE/FeatureServer/0` | ArcGIS (4,000 per page) | weekly (per catalog record) | | | | ✅ | | | public (MnDOT) | No | – | build input | ✅ 200; values Bituminous 232,065 · Aggregate/Gravel 113,168 · Dirt/Unimproved 22,934 · Concrete 10,133 · Other 239 |
| Iowa DOT RAMS Surface Type | `https://gis.iowadot.gov/rams/rest/services/lrs/FeatureServer/29` | ArcGIS (10,000 per page), all road systems | ongoing | | | | | ✅ | | public (Iowa DOT) | No | – | build input | ✅ 200; codes 3 graded & drained earth (8,391 records), 20 gravel/stone, 30–79 paved types. (`agshost/…/RAMS/Road_Network` returned 503.) |
| KDOT Road Surface | `https://kanplan.ksdot.gov/arcgis_web_adaptor/rest/services/Transportation/Road_Surface/MapServer/0` | ArcGIS (2,000 per page), field `HPMSSurfaceType` incl. **UPE unpaved earth, UPG unpaved gravel, UNP unpaved** | – | | | | | | ✅ | public (KDOT FAQ says some extracts are staff-only — this one answered publicly) | No | – | build input | ✅ 200; 126,515 records |
| Census TIGER/Line Roads | `https://www2.census.gov/geo/tiger/TIGER2026/ROADS/` (per county `tl_2026_<fips>_roads.zip`; TIGER2025 also present) | Shapefile | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | build input | ✅ 200 |
| FRA Highway-Rail Crossing Inventory (Form 71, current) | `https://data.transportation.gov/resource/m2f8-22s6.json` (Socrata; metadata `…/api/views/m2f8-22s6.json`) | JSON/CSV via SoQL | **updated 2026-12-10** | ✅ 3,290 | ✅ 1,873 | ✅ 2,859 | ✅ 4,182 | ✅ 4,138 | ✅ 5,092 | Public Domain | No (app token optional) | Socrata throttles anonymous use (unverified numbers) | build input | ✅ 200 (counts = open, public, at-grade crossings) |
| NTAD North American Rail Network Lines | `https://services.arcgis.com/xOi1kZaI0eWDREZv/arcgis/rest/services/NTAD_North_American_Rail_Network_Lines/FeatureServer/0` | ArcGIS | rolling | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain (BTS) | No | – | build input | ✅ 200; fields `RROWNER1`, `TRACKS`, `NET`, `PASSNGR`, `STRACNET`, `SUBDIV` |
| National Bridge Inventory (ASCII) | `https://www.fhwa.dot.gov/bridge/nbi/ascii2025.cfm` → per-state files `ND25`, `NE25`, … | delimited text | yearly; **2025 is the last Coding-Guide-format year** (moving to SNBI) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | build input | ✅ 200 |
| NTAD National Bridge Inventory | `https://services.arcgis.com/xOi1kZaI0eWDREZv/arcgis/rest/services/NTAD_National_Bridge_Inventory/FeatureServer/0` | ArcGIS (2,000 per page) | last edit Aug 2025 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | build input | ✅ 200 (`geo.dot.gov` mirror needs a token) |
| USGS NHDPlus HR | `https://hydro.nationalmap.gov/arcgis/rest/services/NHDPlus_HR/MapServer` (layer 3 NetworkNHDFlowline, 9 NHDWaterbody) | ArcGIS; bulk downloads via The National Map | static (being replaced by 3DHP) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | build input | ✅ 200 |
| USGS 3DHP | `https://hydro.nationalmap.gov/arcgis/rest/services/3DHP_all/MapServer` (layer 50 Flowline) | ArcGIS | rolling, partial coverage | ? | ? | ? | ? | ? | ? | Public domain | No | – | build input | ✅ 200 (coverage per state not checked) |
| USGS NHD | `https://hydro.nationalmap.gov/arcgis/rest/services/nhd/MapServer` | ArcGIS | static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | build input | ✅ 200 |

### Surface fields per state (exact codes)

| State | Layer / field | Values → our class |
|---|---|---|
| ND | Hub layer 13 `SURFACE_TYPE` (+ `FUNCTIONAL_CLASS`, `RTE_SIN` C/M/S/P/I, `COUNTY_FIPS`, `THROUGH_ROUTES`) | Paved → paved · Gravel → gravel · Graded & Drained → dirt (graded) · Unimproved → dirt · Trail → 4WD trail · **Seldom Used Trails → minimum maintenance / trail**. Counts: Paved 35,005 · Gravel 36,152 · Trail 15,456 · Graded & Drained 9,347 · Unimproved 5,804 · Seldom Used Trails 2,779 segments. |
| SD | `SURFACE_TYPE` (+ `LOCAL_SYSTEM`, `FUNC_CLASS`, `SURFACE_WIDTH`) | 1 Primitive (Trail) → trail · 2 Unimproved → dirt · 3 Graded & Drained Earth → dirt · 5 Gravel or Crushed Rock → gravel · 4/8/9 Brick/Bituminous/Concrete → paved · 0 not attributed → unknown |
| NE | none public | Use OSM `surface`/`tracktype` + TIGER; NG911 `SpeedLimit` for speeds |
| MN | `BASIC_PAVEMENT_TYPE_DESC` (linear-referenced, geometry included) | Bituminous/Concrete → paved · Aggregate/Gravel → gravel · Dirt/Unimproved → dirt · Other → unknown |
| IA | `SURFACE_TYPE` (time-enabled: filter on current effective dates) | 3 → dirt · 20 → gravel · 30–79, 81, 92 → paved · 0 → unknown |
| KS | `HPMSSurfaceType` | UPE → dirt · UPG → gravel · UNP → unpaved (unknown kind) · others → paved |

### Minimum-maintenance designations

| State | Legal name | Source | In GIS? |
|---|---|---|---|
| ND | "Minimum maintenance road", NDCC 24-07-35 to 24-07-37; signs per NDAC 37-07-01 | ndlegis.gov | Not as a field; "Seldom Used Trails" is the closest class |
| SD | Minimum maintenance, SDCL 31-4-14.5 / 31-4-14.6 (sign wording), sign layout in SDDOT 2024 signing guide | sdlegislature.gov, dot.sd.gov | No field found |
| NE | "Minimum maintenance road", Neb. Rev. Stat. 39-2109 ff.; 39-2113 requires signs at entry points ("farm machinery and occasional … use") | nebraskalegislature.gov | No field found (OSM rarely tags it) |
| MN | Minimum-maintenance roads, Minn. Stat. 160.095 (found only in 1990/1992 editions via search — check current text) | revisor.mn.gov | No |
| IA | **Area Service "B" and "C"** roads, Iowa Code 309.57 (signed at access points; "Level B" signs) | legis.iowa.gov | Possibly in Iowa DOT RAMS road-system attributes (unverified) |
| KS | Minimum maintenance roads (K.S.A. 68-5,101 ff.) | (unverified — search found nothing) | No |

There is no common OSM tag in use: `maintenance=*` is dominated by winter tags (`gritting`, `salting`). Treat "minimum maintenance" as: DOT class Trail/Seldom-used/Primitive, TIGER `S1500`, OSM `highway=track` with `tracktype=grade4|grade5`, plus the owner's own corrections.

### Speed defaults (for "unknown — state default applies")

- ND: 55 mph on gravel/dirt/loose-surface roads and on unposted paved two-lane county and township roads; 65 mph on paved two-lane highways only if posted (NDCC 39-09-02, per ND Highway Patrol FAQ/UGPTI study — statute text not fetched).
- NE: 50 mph on gravel / not-dustless-surfaced roads; 55 mph on dustless-surfaced roads off the state system (Neb. Rev. Stat. 60-6,186(1)(c), per search snippets).
- SD, MN, IA, KS: (unverified — look up before shipping; store as a small table in `RoadsCore`).

### TIGER classes worth using

`MTFCC`: S1100 primary, S1200 secondary, S1400 local/rural road, S1500 **vehicular trail (4WD)**, S1640 service drive, S1740 private road, S1780 parking lot road. TIGER has no surface field; S1500 is the only surface-like signal. ND OSM is 87% unreviewed TIGER import geometry, so TIGER mostly adds the S1500 flag.

### Rail

- FRA Form 71 fields useful per crossing: `crossingid`, `latitude`, `longitude`, `crossingposition` (At Grade / RR Under / RR Over), `crossingtype` (Public/Private), `crossingclosed`, `countroadwaygatearms`, `countflashinglightpair`, `countmastmountedflashinglight`, `countcantilever*`, `numberstopsigns`, `numbercrossbuckassemblies`, `highwaytrafficsignal`, `totaldaylightthrutrains`, `totalnighttimethrutrains`, `totalswitchingtrains`, `trainsperweek`, `maximumtimetablespeed`, `railroadname`, `highwayname`, `emergencytelephonenumber` (railroad's public ENS number — useful for "report a stuck vehicle/gate"). Example: `…/m2f8-22s6.json?$where=statename='NORTH DAKOTA' AND crossingclosed='No'&$limit=50000`.
- Busy-line rule: total thru trains/day ≥ ~20 or `NET` = main line on the NARN line → "long freight trains may block this road" (threshold is our choice).

### Bridges (NBI items to keep)

`STRUCTURE_NUMBER_008`, `LAT_016`/`LONG_017` (DDMMSSss format) or `LATDD`/`LONGDD` (NTAD), `FEATURES_DESC_006A` (what it crosses), `FACILITY_CARRIED_007`, `SERVICE_UND_042B` (1 highway, 2 railroad, 5 waterway, 6 highway-waterway…), `MIN_VERT_CLR_010` (min vertical clearance over the deck, metres), `VERT_CLR_UND_054B` (under-clearance), `OPEN_CLOSED_POSTED_041` (A open, B/P posted, K closed), `OPERATING_RATING_064`, `YEAR_BUILT_027`, `STRUCTURE_KIND_043A`, `STRUCTURE_LEN_MT_049`, `DECK_COND_058`, `SCOUR_CRITICAL_113`. Overpass vs river bridge = `SERVICE_UND_042B`.

## 3. Gaps and blockers

| Gap | Workaround |
|---|---|
| Nebraska has no public surface layer | OSM (79% tagged) + TIGER S1500 + the owner's corrections; mark confidence "medium" for OSM `unpaved` without detail. Check the NDOT county "Functional Classification" PDFs only if needed. |
| ND OSM says only `unpaved` | Join NDDOT `SURFACE_TYPE` onto OSM ways by geometry (buffer match ~15 m, ≥ 70% overlap). |
| DOT layers are linear-referenced (MN, IA, KS) | All three services return geometry with the event, so no LRS processing is needed; still dedupe overlapping time-versioned rows (Iowa: keep rows whose end date is null). |
| Speed limits are sparse (OSM ND/SD ≈ 1%) | Use DOT state-highway speed layers (NDDOT `speed_zones`, NE `Speed_Limits`), NE NG911 `SpeedLimit`, then state default by surface. Label the source. |
| Stop signs: OSM `highway=stop` coverage in rural areas unknown (Overpass timed out) | Derive "uncontrolled vs. stop" with a rule: at a crossing of a lower-class road with a higher-class paved road, assume the lower road stops; label as "assumed". Use OSM `highway=stop`/`give_way` nodes where present. Count them in the pipeline log per state. |
| NDDOT FileGDB downloads gave 503 to scripts | Page from ArcGIS REST with `resultOffset` instead (5,000 per page; ~105k ND segments ≈ 22 requests). |
| NBI 2025 is the last old-format year | Use 2025 ASCII or NTAD now; plan an SNBI mapping later. |
| Overpass is unreliable | Never use Overpass in the pipeline; use Geofabrik `.pbf` + osmium. |
| GitHub Actions runner: 4 CPU, 16 GB RAM, **14 GB SSD**; release files < 2 GiB | Per-state jobs (matrix) keep each well inside limits; ND OSM pbf is 123 MB. |
| Phone vibration surface detection | iPad mounted in a truck works with CoreMotion (no special entitlement); it's a heuristic — log as "suggested" corrections only. |

## 4. Recommendation

- **Pipeline (`data/pipelines/roads/`)**, Python 3.11, per state in a GitHub Actions matrix (`ubuntu-latest`), monthly + `workflow_dispatch`:
  1. Download Geofabrik `<state>-latest.osm.pbf`; `osmium tags-filter` to roads, rail, crossings, stop/give_way nodes, gates, `noexit`, bridges/waterways.
  2. Read with `pyosmium` (or `osmium export -f geojsonseq`) → GeoPandas.
  3. Fetch the state DOT layer (table above) with a small paged ArcGIS REST client (`where=1=1&outFields=…&f=geojson&resultOffset=…`), cache the raw GeoJSON in the job workspace.
  4. Conflate DOT surface onto OSM ways (buffer + overlap ratio) → `surface_class` ∈ {paved, gravel, dirt, trail, min_maint, unknown} with `surface_source` ∈ {dot, osm, tiger, user} and `confidence` (dot=high, osm detailed=high, osm `unpaved`=medium, tiger S1500=medium, inferred=low).
  5. Speeds: posted (OSM `maxspeed`, DOT speed layers, NE NG911) else `speed_default=true` with the state default by surface.
  6. Rail: FRA crossings (Socrata, filtered to state, open, at-grade) + NARN lines; tag crossings `warning=gates|lights|signs`, `busy=true` by train counts.
  7. Bridges: NTAD NBI (or 2025 ASCII), classify overpass/water/rail, keep clearance and posting.
  8. Big rivers: NHDPlus HR flowlines filtered by name list (Missouri, Red River of the North, James, Sheyenne, Platte, Loup, Niobrara, Big Sioux, Minnesota, Mississippi, Des Moines, Republican, Kansas, Arkansas, Smoky Hill) or stream order ≥ 6 (threshold to tune); crossings = bridges whose `FEATURES_DESC_006A` names the river, or OSM `bridge=yes` ways intersecting the river line. Store crossing points with river id and sorted order along the river so the app can say "next crossing 18 mi north".
  9. Write GeoJSON layers (`roads`, `rail`, `crossings`, `bridges`, `rivers`, `river_crossings`, `stops`) and run tippecanoe: `tippecanoe -o roads-ND.pmtiles -zg --drop-densest-as-needed --extend-zooms-if-still-dropping -L roads:roads.geojson -L crossings:crossings.geojson …` (keep points at all zooms ≥ 10 with `-r1` for crossings/stops).
  10. Also write the **routing graph** for spec 10 (`roadgraph-ND.bin`, see research/10).
  11. Upload to release `layers-roads` with `gh release upload --clobber` and update `manifest.json` (`{module, version, built, files:[{state, name, bytes, sha256, layers}]}`).
- **Tools:** tippecanoe 2.x (build from source in the workflow, cache the binary), go-pmtiles v1.31.2 for `verify`/`show`, osmium-tool from apt, Python: `geopandas`, `shapely>=2`, `pyogrio`, `requests`, `osmium` (pyosmium).
- **App (`Packages/RoadsCore`)**: segment model with surface/confidence/source; "ahead of me" queries over the downloaded roads layer (decoded vector tiles or a parallel compact GeoJSON per state); corrections stored as GeoJSON with OSM way ids/DOT ids and exported for the pipeline.
- **Start states:** ND (best data) and NE (OSM-based) as the spec asks; SD/MN/IA/KS follow by adding a DOT adapter each.

## 5. Decisions that change the plan

- **State DOT layers are the primary surface source for ND, SD, MN, IA and KS; OSM is primary only for Nebraska.** The spec said "combine OSM, DOT, county GIS and TIGER as research recommends" — county GIS is not needed (DOT layers already cover county/township roads).
- **Never use Overpass in the pipeline** (504s and resets today); Geofabrik + osmium only.
- **ND "Seldom Used Trails" and SD "Primitive" classes stand in for minimum-maintenance roads**; there is no state GIS field for legal minimum-maintenance designation in any of the six states (Iowa Area Service B unconfirmed).
- **Stop signs are mostly inferred** from road class at intersections and must be labelled "assumed".
- **NBI: use 2025 data (last old-format year)**; budget a later switch to SNBI.
- The data factory also emits the **routing graph** used by spec 10 (see research/10).

## 6. Open questions for the owner

- OK to label inferred stop signs as "assumed stop" (rather than not warning at all)?
- Which big rivers matter most to you beyond Missouri, Red, James, Platte, Sheyenne, Big Sioux, Minnesota, Loup, Niobrara? (Used for "few crossings" highlighting.)
- Threshold for "busy railroad" warnings (e.g. ≥ 20 trains/day)?
