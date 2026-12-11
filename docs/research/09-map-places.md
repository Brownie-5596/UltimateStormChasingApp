# Research — 09 Map: places, viewpoints and chaseability

> Spec: `docs/specs/09-map-places.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Note: public Overpass servers answered "permanently banned" for this sandbox's shared IP, and Geofabrik reset the
connection, so **regional OSM tag counts for ND–KS couldn't be measured here**. Worldwide numbers come from taginfo.
The build session should measure the regional ones in CI from Geofabrik extracts (commands in §4).

## 1. Already exists

| Product | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| **GasBuddy** | https://www.gasbuddy.com/business (✅ 200) | Prices, station amenities, crowd reports. | proprietary | **No public/free developer API** (searched: only paid third-party scrapers and an unofficial GraphQL wrapper `py-gasbuddy`; scraping likely breaks its terms). Don't use. |
| **All the Places (ATP)** | https://www.alltheplaces.xyz/ (✅ 200); latest run index https://data.alltheplaces.xyz/runs/latest.json (✅) | Weekly scrape of official store locators for ~6,000 brands, normalized to OSM tags (`amenity=fuel`, `opening_hours`, `fuel:*`, `car_wash`, `hgv`). | **Data CC-0**, code MIT (LICENSE file ✅) | **Main source for chain gas stations with hours.** See §2 counts. |
| **Overture Maps Places** | https://docs.overturemaps.org/guides/places/ (✅ 200); S3 `s3://overturemaps-us-west-2/release/2026-11-18.0/` (✅ listed) | Global POIs from Meta, Microsoft, Foursquare, ATP… | mostly **CDLA Permissive 2.0**; Foursquare Apache-2.0 + notice; ATP CC0 (attribution page ✅) | Optional gap-filler for independent stations and motels that OSM/ATP miss. GeoParquet, query with DuckDB in the pipeline. |
| **HeyWhatsThat** | https://www.heywhatsthat.com/ (✅ 200) | Free web viewshed/panorama from any point. | free website, no API used | Sanity check for our viewpoint scores. |
| **PeakFinder** | https://www.peakfinder.com/ (✅ 200) | Terrain panorama app. | proprietary | Same: for checking only. |
| **StormTrack "US Chase Map Project"** | https://stormtrack.org/threads/us-chase-map-project.28377 (✅ 200) | A hand-drawn US "chaseability" map: road grid tiers, tree density, terrain tiers (≈2015). | forum post | **Copy the three ingredients** (road grid, trees, terrain) and the tiers. Ours is computed, not hand-drawn. The original blog page (perezmedia.net) returned 406. |
| Hail apps (HailScout, Hail No!, Hail Recon…) | App Store results (search) | Hail tracking and alerts. | proprietary | **None maps hail shelters / covered parking** (search found none). Our shelter layer is new. |
| NWS / state rest-area info | ND, SD, NE, IA, KS, MN 511 feeds (see research 08 and §2) | Rest areas with open/closed status. | varies | Reuse the same adapters. |

**Nothing makes the module unnecessary.** Gas, shelter, viewpoints and chaseability are not combined anywhere for
chasers.

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **OSM `amenity=fuel`** (+ `brand`, `opening_hours`, `payment:*`, `fuel:*`, `self_service`, `compressed_air`) | Geofabrik `https://download.geofabrik.de/north-america/us/<state>-latest.osm.pbf` | PBF | daily | ? | ? | ? | ? | ? | ? | ODbL (attribution + share-alike for the derived DB) | no | – | bake | ⚠️ Geofabrik reset from sandbox. taginfo worldwide (✅): 572,163 fuel objects; `brand` 57 %, `opening_hours` 17.9 % (`24/7` 12.0 %), `fuel:diesel` 22 %, `self_service` 9.6 %, **`payment:cash` 2.4 %** (any card-payment tag is rarer still) |
| **All the Places, fuel chains** | per spider: `https://alltheplaces-data.openaddresses.io/runs/<run_id>/output/<spider>.geojson` (run `2026-12-05-13-32-33`); everything: `output.parquet` (6.4 GB), `output.pmtiles`, `output.zip` | GeoJSON / GeoParquet / PMTiles | weekly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **CC-0** | no | be polite (static files) | bake | ✅ fetched 7 spiders; counts in our 6 states below |
| Overture Places | `s3://overturemaps-us-west-2/release/2026-11-18.0/theme=places/` | GeoParquet | monthly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | CDLA-P-2.0 (+ notices) | no | – | bake | ✅ release prefix listed; places content not sampled |
| GasBuddy | – | – | – | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | proprietary | – | no free API | – | ❌ (confirmed by search, no official API) |
| OSM hail-shelter candidates | `amenity=parking` + `parking=multi-storey|underground`; `amenity=car_wash`; `building=roof` (canopies, often at fuel stations); `covered=yes`; `amenity=fuel` area polygons; `maxheight=*` / `maxheight:physical` | PBF | daily | ? | ? | ? | ? | ? | ? | ODbL | no | – | bake | ⚠️ worldwide taginfo: `maxheight` 515,670 objects (mostly roads/bridges, rarely canopies); regional counts not measured |
| NBI bridges / overpasses | from spec 03 roads pipeline | – | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | bake | (spec 03) |
| Rest areas | ND `https://travelfiles.dot.nd.gov/geojson/restareas/restareas.json`; SD `https://aggregator.iteris-atis.com/aggregator/services/layers/group/sddot/current/?layer_type=rest_area`; MN `https://api-511x-mn.carsprogram.org/rest-areas/map-features`; NE/IA/KS GraphQL slug `restAreas` (see research 08); IA also `.../511Incidents_RestAreas/FeatureServer` | GeoJSON / JSON | live (open/closed) | ✅ | ✅ | ✅ 22 | ✅ | ✅ 54 | ✅ 44 | undocumented (IA ArcGIS: Iowa DOT open data) | no | – | bake + live status | ✅ 200 each |
| Hospitals | OSM `amenity=hospital` + `emergency=yes`; HIFLD Open Hospitals **archived** (HIFLD Open shut down 2025-08-26; copies on DataLumos DOI 10.3886/E239108V1 and Rearc/AWS) | PBF / GeoJSON | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL / public domain | no | – | bake | ⚠️ HIFLD shutdown and archive from search results, not fetched |
| Motels/hotels, truck stops | OSM `tourism=motel|hotel`, `amenity=fuel`+`hgv=yes`; ATP hotel-brand spiders; Overture | PBF / GeoJSON | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL / CC0 / CDLA | no | – | bake | ⚠️ not sampled |
| "Sturdy building" fallback | OSM `building=school|church|hospital|retail|commercial|industrial` with names; Overture buildings (ODbL) | PBF / GeoParquet | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL | no | – | bake | ⚠️ not sampled |
| **USGS 3DEP Elevation ImageServer** | `https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer` (raster functions: Hillshade Gray, Multidirectional, Slope, Contour…; `exportImage` max 8000×8000; WMS/WCS too) | ArcGIS Image | as new lidar lands | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | no (pipeline) | ✅ 200 |
| 3DEP point elevation (EPQS) | `https://epqs.nationalmap.gov/v1/json?x=<lon>&y=<lat>&wkid=4326&units=Feet` | JSON | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | unpublished | no | ✅ 200 (returned value + `resolution: 1`) |
| **3DEP 1/3 arc-second (~10 m) tiles** | `https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/13/TIFF/current/n48w098/USGS_13_n48w098.tif` (1°×1°, ~385 MB) | GeoTIFF, tiled (`LAYOUT=IFDS_BEFORE_DATA`), so `/vsicurl/` windowed reads work | rolling | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | bake | ✅ 200 (dated 2026-01-23) |
| **3DEP 1 m DEM** | find tiles with TNM Access API: `https://tnmaccess.nationalmap.gov/api/v1/products?datasets=Digital%20Elevation%20Model%20(DEM)%201%20meter&bbox=<w,s,e,n>&outputFormat=JSON` | GeoTIFF (10 km tiles) | rolling | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | bake (too big for statewide app use) | ✅ spot check **10/10 rural points have 1 m**: Minot & Watford City ND, Philip & Mobridge SD, Valentine & McCook NE, Marshall MN, Storm Lake IA, Dodge City & Hays KS (projects 2017–2024) |
| AWS Terrain Tiles (Terrarium PNG, z0–15) | `https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png`; registry https://registry.opendata.aws/terrain-tiles/ | PNG (Terrarium encoding) | static (old) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | mixed sources, attribution required (registry page) | no | – | streaming only | ✅ 200 |
| **USFS Tree Canopy Cover v2025-6** (NLCD TCC and Science TCC, 30 m, 1985–**2025**) | page https://data.fs.usda.gov/geodata/rastergateway/treecanopycover (✅ 200); file `https://data.fs.usda.gov/geodata/rastergateway/treecanopycover/docs/v2025-6/nlcd_tcc_conus_2025_v2025-6_wgs84.zip` (3.6 GB; Science TCC 6.25 GB) | GeoTIFF in zip | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public; data.gov lists **CC BY 4.0** for the NLCD TCC image service (search) | no | – | bake | ✅ HEAD 200 |
| NLCD TCC via MRLC | https://www.mrlc.gov/node/205 (✅ 200) | GeoTIFF / WMS | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | no | – | – | ⚠️ MRLC WMS GetCapabilities timed out |
| **Meta/WRI 1 m Global Canopy Height** | `s3://dataforgood-fb-data/forests/v1/alsgedi_global_v6_float/` (registry https://registry.opendata.aws/dataforgood-fb-forests/ ✅) | Cloud GeoTIFF tiles | static (imagery ~2018–2020, unverified) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **CC BY 4.0** | no | – | bake | ✅ bucket listed |
| LANDFIRE Existing Vegetation Height | https://landfire.gov/vegetation/evh (✅ 200) | GeoTIFF 30 m | ~2 yr | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | bake | ✅ 200 (alternative to Meta) |
| H3 hexagons for chaseability | `h3` 4.5.1 (PyPI ✅) | library | – | – | – | – | – | – | – | Apache-2.0 | no | – | – | ✅ |
| Viewshed tools | GDAL `gdal_viewshed` / `gdal raster viewshed` (GDAL 3.13.3 on PyPI ✅; docs https://gdal.org/en/stable/programs/gdal_viewshed.html ✅); WhiteboxTools via `whitebox` 2.3.6 (PyPI ✅, MIT): `viewshed`, `visibility_index` | CLI / Python | – | – | – | – | – | – | – | MIT/X (GDAL), MIT | no | – | – | ✅ |

**ATP chain counts in our states** (run 2026-12-05; `addr:state` filter; hours = has `opening_hours`):

| Spider | ND | SD | NE | MN | IA | KS | Hours | 24 h |
|---|---|---|---|---|---|---|---|---|
| `caseys_general_store_us` | 36 | 4 | 187 | 193 | 600 | 253 | 1272/1273 | 407 tagged `24/7` |
| `cenex` | 128 | 89 | 85 | 218 | – | 114 | 0 | – |
| `kwik_trip` | 5 | 17 | – | 234 | 154 | – | 409/410 | 346 |
| `sinclair_us` | 7 | 99 | 106 | 41 | 71 | 39 | yes | mostly `Mo-Su 00:00-24:00` |
| `maverik` (incl. former Kum & Go) | 6 | 3 | 23 | 2 | 73 | 5 | 110/112 | 110 |
| `loves_us` | 5 | 3 | 8 | 4 | 13 | 32 | yes | `Mo-Su 00:00-24:00` |
| `pilot_flying_j` | 6 | 4 | 6 | 4 | 15 | 4 | yes | `Mo-Su 00:00-24:00` |

Other fuel spiders present (not split by state): `phillips_66_conoco_76` 6,008, `shell` 50,127, `bp` 20,097,
`circle_k` 6,047, `quiktrip_us` 1,264, `murphy_usa_us` 1,680, `valero` 4,210, `speedway_us` 2,803, `allsups_yesway_us`
425, `hy_vee_us` 294 (whether these are fuel or grocery locations is unverified). Cenex has no hours, and many small-town
co-ops and independents are not in any chain list, so **OSM stays the base** and ATP fills brand/hours.
Treat `Mo-Su 00:00-24:00` as 24/7.

Notes:
- **Pay-at-pump:** no free dataset has it. OSM `payment:*` is on ~2 % of fuel stations worldwide. Use the spec's rule:
  "likely yes" for big chains (Casey's, Kwik Trip, Cenex, Sinclair, Maverik, Love's, Pilot/Flying J, Phillips 66/Conoco,
  Shell, BP, Holiday/Circle K, Murphy, QuikTrip), "unknown" otherwise. The owner's marks override. (The chain list is a
  judgment, not a verified fact.)
- **Clearance:** gas-station canopies are almost never tagged with `maxheight` in OSM. A stock 2008 Titan (roughly 6 ft 4 in–6 ft 6 in,
  unverified) clears normal fuel canopies. The clearance check matters for **parking garages and car-wash bays**, where
  `maxheight` is sometimes tagged. Show "clearance unknown" plainly.
- **Canopy shapes:** OSM maps canopies as `building=roof` (often inside the `amenity=fuel` area). Where there's no roof
  polygon, show the station as "canopy likely".

## 3. Gaps and blockers

- **No open "pay at pump", "open now" for independents, or live fuel availability.** GasBuddy has no free API.
  **Workaround:** chain rules + ATP/OSM hours + the owner's marks ("pay at pump ✓", "inside only", "old pumps", "closed").
- **Regional OSM completeness unknown from here** (Overpass banned, Geofabrik blocked in this sandbox). **Workaround:**
  the pipeline prints a coverage report per state (count of fuel stations, % with brand/hours/payment, % with a roof
  polygon) on each build, so gaps are visible.
- **Viewshed is heavy.** A full viewshed for every road point in six states is too much for GitHub Actions' 6-hour job
  limit. **Workaround:** (1) pick candidates first (road points that are local high spots); (2) compute cheap directional
  line-of-sight profiles (8 or 16 bearings, out to 40 km) on a 30 m DEM, not full 2-D viewsheds; (3) run the heavy states
  on the PC/Google Cloud as the spec already allows. On the iPad, only read the precomputed scores.
- **Trees block views, but TCC is cover %, not height.** Use Meta's 1 m canopy height (CC BY 4.0) or LANDFIRE EVH as
  obstruction height, and TCC for "how wooded" in chaseability. Shelterbelts (narrow tree rows) are often only partly
  visible at 30 m. The 1 m canopy height catches them.
- **Tree data age:** TCC goes to 2025. Meta canopy height comes from older imagery (unverified date). Shelterbelts come and go, so
  the owner's "view blocked here" marks should override.
- **1 m lidar is too big to ship.** Use 1/3 arc-second (10 m) for viewpoint candidates and 1 m only in the pipeline for
  close-range checks if needed. The app gets PMTiles points/hexes, not DEMs.
- **Terrain-RGB for MapLibre hillshade:** `rio-rgbify` is old (0.4.0, 2022) but works; GDAL alone can't write
  Terrain-RGB/Terrarium encoding. Hillshade/terrain belongs to spec 01, so share one DEM tile set.
- **HIFLD Open is gone** (archived). Use OSM for hospitals; the archive is only a cross-check.
- **Cell signal** for chaseability comes from spec 10's logs. Until there are logs, that factor is "no data" (not zero).

## 4. Recommendation

- **Pipeline `data/pipelines/places/`** (Python 3.11, GitHub Actions monthly; heavy viewshed step on PC/GCP) →
  `layers-places` per-state PMTiles:
  - **OSM extract:** `osmium tags-filter <state>.osm.pbf nwr/amenity=fuel,parking,car_wash,hospital,shelter nwr/building=roof,school,church nwr/tourism=motel,hotel nwr/highway=rest_area,services -o places.osm.pbf`
    (pyosmium 4.4 or osmium-tool), then GeoJSON via `osmium export`. Don't use public Overpass in CI.
  - **Gas stations:** OSM fuel + ATP spiders (download the per-spider GeoJSON for the ~15 fuel brands, not the 6.4 GB
    parquet). Match ATP to OSM within 75 m by brand (ATP adds `opening_hours`, `fuel:diesel`, `car_wash`, `hgv`); add
    unmatched ATP points. Attributes: brand, `is24h` (`24/7` or `Mo-Su 00:00-24:00`), opening_hours string, payAtPump
    (`likely`/`unknown`), diesel, car wash, source, last-seen run. Evaluate opening_hours in the app with a small parser
    in `PlacesCore` (subset: `Mo-Su hh:mm-hh:mm`, day lists, `24/7`; unparsable → "hours unknown").
  - **Hail shelters:** fuel stations (canopy likely or `building=roof` inside/adjacent), `parking=multi-storey|underground`,
    `amenity=car_wash`, `covered=yes` parking, large `building=roof` > 300 m². Attributes: type, clearance (from
    `maxheight`/`maxheight:physical`, else unknown), opening hours. Sturdy-building fallback: named schools, churches,
    hospitals, big retail. Card text always includes "Never park under an overpass."
  - **Viewpoints:** 3DEP 1/3″ DEM (windowed `/vsicurl/` reads per state, resampled to 30 m). Candidates = road vertices
    every 200 m (spec 03 roads) whose elevation is ≥ 15 m above the mean within 2 km (topographic position), minus wooded
    spots (TCC ≥ 40 %). For each candidate, 16 bearings × radial profiles to 40 km with earth-curvature/refraction correction
    (k = 0.13), observer 2 m, obstructions = DEM + canopy height (Meta 1 m aggregated to 30 m max, or LANDFIRE EVH). Score
    per bearing = distance to first blocked ray at a 0° to −1° look angle, i.e. "open view to the W, 25 mi". Write the
    profile code with numpy. `gdal_viewshed` (`-oz 2 -md 40000`) or WhiteboxTools `viewshed` only to check samples.
    Keep the best N points per 5 km cell.
  - **Chaseability:** H3 resolution 7 (~5 km²) hexes. Per hex: road density and "grid-ness" (share of roads within ±10°
    of N–S/E–W), paved/gravel/min-maintenance shares (spec 03), mean TCC, terrain roughness (std-dev of slope from 3DEP),
    river-barrier penalty (distance to nearest crossing of big rivers, spec 03), cell signal (spec 10 logs, optional), and
    "driven by the owner" (on-device overlay, not baked). Store each part as a hex attribute, and compute the weighted total
    in the app so the legend and the tap card can show the breakdown and the owner can change the weights.
- **App (`PlacesCore` + `MapPlaces`):**
  - Filters: open now, 24 h, diesel, pay-at-pump likely, shelter type, clearance OK for the truck height setting
    (default 6 ft 6 in).
  - **"Last gas for X miles":** walk spec 03's road graph ahead along the current/likely route (or along the road you're on
    if there's no route) and find the next open station. Warn when it's > 40 mi or more than the remaining fuel range (setting).
  - Rest areas: static from the pipeline + live open/closed from the 511 adapters (spec 08).
  - Pull-off spots: local, Codable, with photos, exported with Chase data.
- **Skip:** GasBuddy, NREL AFDC (alternative fuels only, needs a key; not checked), HIFLD, the AWS Terrarium tiles for
  analysis (old/mixed sources; fine for display only).

## 5. Decisions that change the plan

- **Spec 09 gas data:** use **OSM + All the Places (CC-0)** together. ATP supplies hours/24 h for most chains in
  our states (Casey's, Kwik Trip, Sinclair, Maverik, Love's, Pilot). There's **no GasBuddy**. Pay-at-pump is a chain
  rule plus the owner's marks, never data.
- **Spec 09 tree cover:** use **USFS TCC v2025-6 (2025 data)** for "how wooded", and a **canopy height** layer (Meta 1 m,
  CC BY 4.0, or LANDFIRE EVH) for view blocking. TCC alone can't say whether trees block a view.
- **Spec 09 viewpoints:** precompute **directional radial line-of-sight scores** (16 bearings) at candidate high spots,
  not full viewsheds, to fit CI limits. GDAL/WhiteboxTools are only for checking.
- **Spec 09 chaseability:** use **H3 res 7 hexes** with per-factor attributes. The weighted score is computed in the app
  (adjustable weights, tap breakdown).
- **Spec 03 dependency:** places needs spec 03's road graph and NBI bridges for candidates, last-gas distance and river
  barriers. Build places after the roads pipeline publishes.

## 6. Open questions for the owner

- Is the 2008 Titan stock height, or does it have a lift, rack or tall antennas? The clearance default is 6 ft 6 in.
- What fuel range should "last gas" use (tank size and typical mpg), and at how many miles should it warn?
- Which gas brands do you trust for pay-at-pump in small towns (e.g. Cenex co-ops)? That seeds the chain rule.
