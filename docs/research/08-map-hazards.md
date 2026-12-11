# Research — 08 Map: hazards

> Spec: `docs/specs/08-map-hazards.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Checks were run from a cloud sandbox on 2026-12-11 around 01:45–02:10 UTC (a quiet December evening, no active storm),
so "0 features" on plow or flood layers means "nothing active right now", not "no data".

## 1. Already exists

| Product | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| **NWS National Water Center flood inundation maps (FIM)** | https://maps.water.noaa.gov/server/rest/services (✅ 200) · viewer https://water.noaa.gov/ (✅ 200) | Hourly NWM analysis inundation polygons, 18 h rapid-onset flooding, 5- and 10-day max inundation, RFC-based 5-day max inundation, static stage-based CatFIM libraries. All ArcGIS MapServer + FeatureServer. | US Gov, public domain; services marked **EXPERIMENTAL** | Use as-is for the flood layer. Nothing for us to model. The service text still says "30% of US population", but on 2026-12-11 `nwm/ana_inundation_extent` returned **41,670 polygons inside a ND–KS box (-104,37,-89,49)**, so it covers our area now. |
| **NWS NWPS gauges API** | https://api.water.noaa.gov/nwps/v1/docs/ (✅ 200) | River gauges with observed/forecast stage and flood category. | public domain | "Heavy rain upstream" check: gauges whose category is action/minor or rising. Test: bbox around the Red River at Fargo returned 19 gauges with `status.observed.floodCategory`. |
| **FEMA NFHL** | https://hazards.fema.gov/arcgis/rest/services/public/NFHL/MapServer (✅ `?f=json`) | Regulatory 100/500-yr flood zones. | public domain | Static "flood-prone" background only. Coverage has holes in rural ND/SD/NE (see §2). |
| **Iowa Flood Information System (IFIS)** | https://ifis.iowafloodcenter.org/ifis/ (✅ 200) | Iowa stream-stage sensors, including bridge-mounted sensors, and flood maps. | unknown (unverified) | Iowa only. Nice to link from a card. Not needed for v1. |
| **WPC Winter Storm Severity Index (WSSI)** | https://www.wpc.ncep.noaa.gov/wwd/wssi/wssi.php (✅ 200) | Impact polygons for Overall, Snow Amount, Snow Load, Ice, **Blowing Snow**, Day 1–3. | public domain; "experimental" | Use the Blowing Snow layer for drifting/ground-blizzard areas. **Ground Blizzard was removed** (see §3). |
| **NWS Aberdeen blowing-snow calculator** | https://www.weather.gov/abr/BLSN-Model (✅ 200) | Enter temperature, wind (kt), blowable depth, snowfall rate, snow age → P(visibility < ½, 1, 3 mi) and a headline table (25–49% "advisory if significant drifting", 50–79% advisory/warning, 80–100% warning). | US Gov work | **The model code is in the page source** (`function BlowingSnow(temp,wspd,snwdpth,snowRate,snowAge,TYPE,visStandard)`, ~lines 2657–3000, with the quadratic-in-temperature coefficients for the ½, 1 and 3 mi thresholds). It can be ported to Swift/Python for a per-point "blowing snow likely" number. (Research 17 said the source isn't public. It is readable in the page, so 17 can port it too.) |
| **NWS Grand Forks Blowing Snow Model** (TA 16-02) | https://www.weather.gov/media/crh/publications/TA/TA_1602.pdf (✅ 200) | Baggaley & Hanesiak (2005)-based P(vis < ½ mi) and gridded GFE guidance used by FGF/BIS. | public | Science basis for the above. Spec 17 owns the per-road drift layer. |
| **State 511 sites and apps** (ND Roads, SD511, 511 Nebraska, 511mn, 511ia, KanDrive) | see §2 | Conditions, closures, incidents, cameras, plows/plow cams, RWIS. | varies | We can't beat them. Re-show their data on our map and add the driving alerts. |
| **Iowa DOT Track-a-Plow** | https://iowadot.gov/trackaplow (search result; it now redirects into 511ia) | Plow positions, plow-cam photos, plow road temperature. | Iowa DOT open data CC BY 4.0 / CC0 | Use the public ArcGIS feature services (§2). |
| **MnDOT plow cameras** | 511mn.org (✅ 200) | Plow positions and dash photos (photos shown for 2 h per MnDOT press material, unverified). | unknown | Use the 511mn JSON (§2). |
| **Iowa DOT Historic Deer Kill Locations** | ArcGIS service (§2) | 138,965 deer-carcass pick-up points on Iowa primary roads, 2005–2026. | **CC0** | Use it to validate/calibrate the deer-zone model in Iowa. |
| **State Farm animal-collision odds** | https://www.statefarm.com/simple-insights/safety/watch-out-for-animals-in-the-road (✅ 200); newsroom pages ⚠️ 401 to scripts | Odds per state, July 2025–June 2026: national 1 in 145, Iowa 1 in 81 (from search snippets; page blocked). Autumn peak. | © State Farm | One line of context on the deer card at most. Not a map layer. |
| **METRo** (road-surface temperature model, Environment Canada) / **RoadSurf** (FMI, MIT) | https://github.com/K0I05/METRo (unverified, search result) / fmidev/RoadSurf (unverified) | Physical pavement-temperature forecasts from RWIS + a weather forecast. | METRo GPL (unverified), RoadSurf MIT | Too heavy for v1. A simple rule-based "black ice likely" is enough (§4). |
| **Road511 (commercial aggregator)** | search result only | Normalized REST API over 30+ state 511 systems. | paid | Not needed. Our states' feeds are reachable directly. |

**Nothing makes the module unnecessary.** No single app combines mud risk, low-water crossings, deer zones, black ice
and 511 for these six states on one map with driving alerts. The pieces all exist as feeds.

## 2. Data sources

### 2a. Water, mud, rain

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| NWM analysis inundation extent | `https://maps.water.noaa.gov/server/rest/services/nwm/ana_inundation_extent/MapServer` (layer 0 polygons: `feature_id, streamflow_cfs, reference_time, update_time`; min scale 1:400,000) | ArcGIS Map/FeatureServer | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain, experimental | no | maxRecordCount applies | cache last pull | ✅ 200 |
| NWM 18 h rapid-onset flooding | `.../nwm/srf_18hr_rapid_onset_flooding/MapServer` (arrival time, duration, HUC10 % flooded) | ArcGIS | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200 |
| NWM 5/10-day max inundation, high-water probability | `.../nwm/mrf_gfs_5day_max_inundation_extent`, `mrf_nbm_5day_max_inundation_extent`, `srf_12hr_max_high_water_probability` … (≈75 services listed under `nwm/`) | ArcGIS | 6-hourly / hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200 (list) |
| RFC-based 5-day max inundation | `.../rfc/rfc_based_5day_max_inundation_extent/MapServer`, `rfc/rfc_max_forecast` | ArcGIS | ~6-hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200 |
| Stage-based CatFIM (static, per forecast point, 1-ft steps) | `.../fim_libs/static_stage_based_catfim/MapServer` (layers 0–13) | ArcGIS | static | ⚠️ 19/27 sites mapped | ⚠️ 25/30 | ⚠️ 35/64 | ⚠️ 23/62 | ✅ 60/71 | ✅ 80/117 | public domain | no | – | yes (bake to PMTiles) | ✅ counts by `states` + `mapped='yes'` |
| NWPS gauges | `https://api.water.noaa.gov/nwps/v1/gauges?bbox.xmin=..&bbox.ymin=..&bbox.xmax=..&bbox.ymax=..&srid=EPSG_4326` | JSON | ~15–60 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | unpublished | cache | ✅ 200 (19 gauges in test box) |
| FEMA NFHL | `https://hazards.fema.gov/arcgis/rest/services/public/NFHL/MapServer` (28 Flood Hazard Zones, 0 Availability) | ArcGIS | static | ⚠️ | ⚠️ | ⚠️ | ✅ | ✅ | ✅ | public domain | no | 2,000 records/query | yes (bake) | ✅ 200; availability spot check: Fargo, Watford City, Pierre, Omaha, Des Moines, Marshall, Dodge City, Hays **covered**; **Minot, Mobridge, Valentine not covered** |
| NWM flowlines (for road ∩ stream) | `.../reference/static_nwm_flowlines/MapServer` | ArcGIS | static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | bake | ✅ listed |
| OSM fords / low-water crossings | `highway=ford` or `ford=yes` on the road node/way; `bridge=low_water_crossing` | OSM PBF | daily | ? | ? | ? | ? | ? | ? | ODbL | no | – | bake | ⚠️ taginfo worldwide: `ford=yes` 1.62 M, `bridge=low_water_crossing` 8,742. Regional counts not measured: Overpass returned "permanently banned" for this sandbox IP and Geofabrik reset the connection |
| Official low-water-crossing lists | – | – | – | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | – | – | – | – | ❌ none found for our six states (searched; only Texas has them). A KDOT report documents 9 LWSC projects, not an inventory |
| **SSURGO via Soil Data Access (SDA)** | POST `https://sdmdataaccess.sc.egov.usda.gov/tabular/post.rest` (`query=`, `format=JSON+COLUMNNAME`) | JSON | yearly refresh | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain (USDA) | no | 100,000 rows / 32 MB per query (soilDB docs) | no (pipeline) | ✅ 200; test at a Red River Valley point returned *Fargo silty clay, depressional*, `drainagecl`=Poorly drained, `hydgrp`=C/D, surface `claytotal_r`=48 % |
| gSSURGO / gNATSGO (10/30 m mukey rasters + `Valu1` table) | https://nrcs.app.box.com/v/soils (✅ 200); Planetary Computer `gnatsgo-rasters` / `gnatsgo-tables` STAC (✅, **CC0-1.0**) | FGDB / COG + parquet | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain / CC0 | no | – | bake | ✅ (NRCS web page itself 403s to scripts) |
| **ISSR-800 soil property grids** (UC Davis) | `https://casoilresource.lawr.ucdavis.edu/800m_grids/rasters/clay_025.tif` (53.6 MB), `.../drainage_class_int.tif` (2.4 MB) + lookup `.../800m_grids/RAT/drainage_class.csv`; list at `/soil-properties/download.php` | GeoTIFF, EPSG:5070, 800 m | yearly (files dated 2026-10-16) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | no license stated (derived from public SSURGO/STATSGO) | no | – | bake | ✅ 200 (HEAD) |
| **MRMS on AWS** | `s3://noaa-mrms-pds/CONUS/<product>/<YYYYMMDD>/MRMS_<product>_<YYYYMMDD-HHMMSS>.grib2.gz` (anonymous; HTTPS listing `https://noaa-mrms-pds.s3.amazonaws.com/?list-type=2&prefix=CONUS/...`) | GRIB2.gz | 2 min (rate), hourly (QPE) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA open data | no | – | no | ✅ products present: `MultiSensor_QPE_{01,03,06,12,24,48,72}H_Pass{1,2}_00.00`, `RadarOnly_QPE_{15M,01H…72H,Since12Z}_00.00`, `PrecipRate_00.00`. Latest seen: PrecipRate 01:44Z, 72H Pass2 00Z (Pass2 has ~1 h latency) |
| MRMS on NCEP web | https://mrms.ncep.noaa.gov/2D/ (e.g. `/2D/MultiSensor_QPE_72H_Pass2/`) | GRIB2.gz | same | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | no | – | no | ✅ 200 |
| **MRMS QPE ImageServer** (radar-only, 1 km) | `https://mapservices.weather.noaa.gov/raster/rest/services/obs/mrms_qpe/ImageServer` — catalog items named `conus_QPE_01H…72H`; raster functions `rft_1hr…rft_72hr` | ArcGIS Image (`exportImage` PNG, `getSamples` JSON) | hourly ("usually by :04") | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache PNG | ✅ `exportImage` 512² PNG = 14 KB; `getSamples` multipoint returned values (4.6 at a point in E Nebraska for 72 h). **The description says inches, but 4.6 in/72 h in December is implausible: confirm units (likely mm) against the AWS GRIB2 before use** |
| NWS RFC QPE MapServer | `https://mapservices.weather.noaa.gov/raster/rest/services/obs/rfc_qpe/MapServer` | ArcGIS | daily/6-h | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ listed |
| ND load-restriction (frost law) map | `https://travelfiles.dot.nd.gov/geojson/loadrestrict/<date>/loadrestrict-current.json` (date from the travel map's status table; see 511 notes) | GeoJSON | as changed | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | NDDOT: must state "provided as-is, without liability" | no | – | cache | ⚠️ path read from the map's JS, not fetched |

### 2b. Winter: snow, blowing snow, black ice (RWIS)

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| WSSI MapServer | `https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer` (0–4 Overall, 5–9 Snow Amount, 10–14 Snow Load, 15–19 Ice, **23–27 Blowing Snow**; no Ground Blizzard layers) | ArcGIS | every 2 h | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain, experimental | no | – | cache | ✅ 200 |
| WSSI SHP / KMZ | `https://www.wpc.ncep.noaa.gov/wwd/wssi/gis/shp/BLOWING_SNOW_Day_1_latest.zip` (also Day_2, Day_3, Days_1_3; `gis/kmz/*.kmz`) | SHP / KMZ | every 2 h | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | yes | ✅ 200, files dated 2026-12-11 00:28; `GROUND_BLIZZARD_Days_1_3_latest.zip` stale (2025-10-20) |
| WSSI-P (probabilistic, 6-h steps to 168 h) | `https://www.wpc.ncep.noaa.gov/wwd/wssi/gis/prob_wssi/{shp,kmz}/` | SHP / KMZ | WPC cycles | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | yes | ✅ links found on `prob_wssi.php` (dirs not listed) |
| NWS ABR blowing-snow model code | https://www.weather.gov/abr/BLSN-Model (view source) | JavaScript | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | US Gov work | no | – | port to code | ✅ 200 |
| **IEM RWIS (Iowa Environmental Mesonet)** | Current: `https://mesonet.agron.iastate.edu/api/1/currents.json?network=MN_RWIS` · stations: `https://mesonet.agron.iastate.edu/geojson/network/<NET>.geojson` · archive: https://mesonet.agron.iastate.edu/request/rwis/fe.phtml | JSON | ~10–20 min | ❌ (48 stations listed, **0 current rows**) | ⚠️ 133 rows, **pavement temp in 1** | ✅ 35 rows, 25 with `tsf0` | ✅ 171 rows, 159 with `tsf0` | ✅ 89 rows, 53 with `tsf0` | ❌ (55 listed, 0 current) | "public domain and may be used freely by anyone for any lawful purpose"; attribution appreciated | no | none published | cache | ✅ 200 (fields `tsf0`…`tsf3` pavement °F, `scond0` condition, `vsby`, `sknt`, `gust`) |
| **ND ESS (NDDOT RWIS)** | `https://travelfiles.dot.nd.gov/geojson/ess/ess.json` | GeoJSON | ~5 min (map refresh 300 s) | ✅ 51 stations | – | – | – | – | – | NDDOT web-service terms: show "provided as-is and without liability from the NDDOT" | no | – | cache | ✅ 200; fields include `surface_temp`, `friction`, `gust_speed`, `ave_speed` |
| Iowa DOT RWIS surface sensors | `https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/RWIS_Surface_Data_View/FeatureServer/0` (also `RWIS_Atmospheric_Data_View`, `RWIS_SubSurface_All_View`, `RWIS_Station_Info_View`) | ArcGIS | ~10 min | – | – | – | – | ✅ 214 sensors, **includes bridge-deck sensors** (e.g. "US-20 WB Deck") | – | Iowa DOT open data, CC BY 4.0 | no | 1,000 rec/query | cache | ✅ 200 (`SURFACE_TEMP`, `SURFACE_CONDITION`, `FREEZE_TEMP`, `ICE_PERCENTAGE`, `DATA_LAST_UPDATED`) |
| MnDOT RWIS via 511mn | `https://api-511x-mn.carsprogram.org/rwis/map-features` | GeoJSON-like JSON | ~10 min | – | – | – | ✅ 164 | – | – | **undocumented**, terms unknown | no | unknown | cache | ✅ 200 (`rwisData`, `status: FREEZING`, `isFreezing`) |
| SD511 RWIS | `https://sd.cdn.iteris-atis.com/geojson/icons/metadata/icons.rwis.geojson` | GeoJSON | unknown | – | ✅ 140 (with `surface` and `atmos` arrays, camera links) | – | – | – | – | **undocumented**, terms unknown | no | unknown | cache | ✅ 200 |
| KanDrive RWIS stations | `https://www.kandrive.gov/api/graphql` layer `stationsNormal` / `stationsAlert` | GraphQL | unknown | – | – | – | – | – | ⚠️ 43 stations, positions only (readings need another query, not found) | **undocumented** | no | unknown | cache | ✅ 200 |
| MADIS (NOAA) | https://madis.ncep.noaa.gov/madis_restrictions.shtml (✅ 200) | netCDF | 5 min | ? | ? | ? | ? | ? | ❌ KDOT "sponsored access only" (per MADIS notes in search) | per-provider restriction codes | account for restricted | – | no | ⚠️ not used; IEM is simpler |
| Synoptic (MesoWest) | https://synopticdata.com/open-access (✅ 200) | JSON | 5 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **Open Access = .edu students/faculty, non-commercial coursework or research, 1 concurrent request, 1 yr history, renew yearly**; otherwise paid | token | see terms | no | ✅ 200 |
| Iowa DOT plow AVL (with **road temp**) | `.../AVL_Direct_View/FeatureServer/0` (`ROADTEMP`, `AIRTEMP`, plow states, heading, speed); photos `AVL_Images_Past_1HR_View`, `AVL_Images_By_Region_View` | ArcGIS | ~1–2 min while plowing | – | – | – | – | ✅ | – | CC BY 4.0 (Iowa DOT open data item "Snow Plow Truck Location AVL") | no | – | no | ✅ 200, 0 trucks active at check time |
| Nearby visibility (whiteout escape) | IEM currents for ASOS: `https://mesonet.agron.iastate.edu/api/1/currents.json?network=ND_ASOS` (same for SD/NE/MN/IA/KS) + RWIS `vsby` | JSON | 5–20 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ (RWIS rows include `vsby`; ASOS network names follow the same pattern, unverified this session) |
| Snow on the ground | NOHRSC https://www.nohrsc.noaa.gov/nsa/ (✅ 200); IMS 1 km `https://mapservices.weather.noaa.gov/raster/rest/services/obs/usnic_ims_snow_ice_1km/ImageServer` (✅) | various | daily | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ |

### 2c. 511: closures, conditions, incidents, cameras, plows (one row per state)

| State | Source | URL | Format | Update | Content | License / terms | Key? | Checked |
|---|---|---|---|---|---|---|---|---|
| **ND** | NDDOT travel map files (what travel.dot.nd.gov loads) | `https://travelfiles.dot.nd.gov/geojson/<id>/<id>.json` for `roads`, `cameras`, `ess`, `restareas`, `trucks/trucks_trails.json` (plows); also `alerts`, `travelalerts`, `dms`, `watchwarns/watchwarn.json`, `icone/icone_wzdx.json`; messages `https://travelfiles.dot.nd.gov/json/messages.json`. The map polls a status table every 60 s and refreshes every 300 s | GeoJSON | 5 min | roads 749 segments (`CondDesc` e.g. "Seasonal Conditions", closures, "No Travel Advised"), cameras 190 (by region), ESS 51, plows (0 at check) | NDDOT web-service rule: include "data is provided as-is and without liability from the NDDOT" (https://www.dot.nd.gov/node/5736 ✅ 200). The files themselves are **undocumented** | no | ✅ 200 for roads, cameras, ess, trucks_trails, restareas, messages |
| ND | WZDx (work zones) | `https://travelfiles.dot.nd.gov/geojson_nc/wzdx_geojson.json` | WZDx v4 GeoJSON | 5 min | construction | listed in USDOT WZDx registry | no | ✅ 200 |
| **SD** | SD511 (Iteris) CDN | `https://sd.cdn.iteris-atis.com/geojson/icons/metadata/icons.{rwis,cameras,road-work,incidents-accidents,obstructions,restriction,disasters,scheduled-events}.geojson`; rest areas etc. `https://aggregator.iteris-atis.com/aggregator/services/layers/group/sddot/current/?layer_type=rest_area` | GeoJSON | unknown | RWIS 140, camera sites 40, road work 28, incidents 0 at check | **undocumented**; terms unknown | no | ✅ 200 |
| SD | WZDx | `https://sd.cdn.iteris-atis.com/wzdx/sd_wzdx_v1.geojson` | CWZ 1.0 GeoJSON | 5 min | construction | USDOT registry | no | ✅ 200 |
| SD | Winter road conditions | see Midwest layer below (875 SD segments) | | | | | | ✅ |
| **NE** | 511 Nebraska GraphQL (Castle Rock platform) | POST `https://511.nebraska.gov/api/graphql` with `query MapFeatures($input: MapFeaturesArgs!){ mapFeaturesQuery(input:$input){ mapFeatures{ title tooltip uri __typename features{ id geometry properties type } } error{ message type } } }`, `input = {north,south,east,west,zoom,layerSlugs:[...],nonClusterableUris:["dashboard"]}` | JSON | live | slugs that returned data: `normalCameras` 353, `winterDriving` 436, `roadReports` 10, `roadClosures` 12, `restAreas` 22. Other slugs in the app: `plowLocations`, `plowCameras`, `stationsNormal`, `stationsAlert`, `floodReports`, `constructionReports`, `weatherWarningsAreaEvents`, `electronicSigns` | **undocumented internal API**; the site loads reCAPTCHA but the query worked without a token | no | ✅ 200 |
| NE | Iowa-hosted copy of NE events | `https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/CARS511_NE_Events_View/FeatureServer/0` | ArcGIS | ~live | 142 events (`headline`, `phrase`, `cause`, `Priority`, `msg0`) | Iowa DOT org, license not checked for this item | no | ✅ 200 |
| NE | Official CARS XML | `https://ne.carsprogram.org/hub/data/feu-g.xml` | XML | live | events + winter conditions | request form at https://www.castlerockits.com/xml-data-feeds (✅ 200) → login/password | yes (login) | ⚠️ 401 without login (expected) |
| NE | WZDx | only City of Omaha in the registry (needs an `app_key` in the URL) | | | | | | ⚠️ no statewide NE feed listed |
| **MN** | 511mn JSON (Castle Rock "511x") | `https://api-511x-mn.carsprogram.org/{events,cameras,rwis,avl,rest-areas}/map-features` | GeoJSON-like JSON | live | events 569 (incl. winter driving segments), cameras 1,540, RWIS 164, **plows 5 with photo URLs** (`imageRef` on `crc-public-s3…/avl/prod/MN/…`) | **undocumented**; terms unknown | no | ✅ 200 |
| MN | Iowa-hosted copy of MN events | `.../CARS511_MN_Events_View/FeatureServer/0` | ArcGIS | ~live | 102 | – | no | ✅ 200 |
| MN | Official CARS XML / WZDx | `mn.carsprogram.org/hub/data/feu-g.xml` (login); WZDx `https://mn.carsprogram.org/carsapi_v1/api/wzdx` | XML / WZDx v4 | live / 1 min | | XML by request; WZDx public | XML: login | ⚠️ 401 / ✅ 200 |
| **IA** | **Iowa DOT open data (official, documented)** — the "Iowa open-data road conditions set" | Winter road conditions: `https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/511_IA_Road_Conditions_View/FeatureServer/0` (portal page https://data.iowadot.gov/datasets/181770a5c1bf498797245c13afffa155_0/explore). 511 events: `.../CARS511_Iowa_View/FeatureServer/0` (item 5e924db1…). Cameras: `.../Traffic_Cameras_View/FeatureServer/0` (1,248 cams with `ImageURL` snapshot JPEGs incl. 364 RWIS cams). Feed list: https://iowadot.gov/travel-tools/iowa-511/511-data-feeds | ArcGIS | ~10 min in season (Oct 15–Apr 15) | conditions 1,014 segments (`ROAD_CONDITION`, `HL_PAVEMENT_CONDITION`, `CARS_MSG_UPDATE_DATE`); events 311 | **CC BY 4.0**; page says these "do not require credentials" | no | ✅ 200 |
| IA | Plows / plow cams | `AVL_Direct_View`, `AVL_Images_Past_1HR_View` (see 2b); also `https://cloud.iowadot.gov/GIS/data/winterroadconditions/tv/plows.kml` | ArcGIS / KML | 1–2 min | positions, road temp, photos | CC BY 4.0 | no | ✅ 200 |
| IA | 511ia GraphQL | `https://511ia.org/api/graphql` (same query as NE) | JSON | live | `normalCameras` 848, `winterDriving` 582, `stationsNormal` 95, `stationsAlert` 13, `restAreas` 54 | undocumented | no | ✅ 200 |
| IA | WZDx | `https://iowa-atms.cloud-q-free.com/api/rest/dataprism/wzdx/wzdxfeed` | WZDx v4 | 1 min | construction | public | no | ✅ 200 |
| **KS** | KanDrive GraphQL | `https://www.kandrive.gov/api/graphql` (same query) | JSON | live | `normalCameras` 462, `roadReports` 3, `roadClosures` 39, `restAreas` 44, `stationsNormal` 43 | undocumented | no | ✅ 200 |
| KS | Official CARS XML / WZDx | `ks.carsprogram.org/hub/data/feu-g.xml` (login); WZDx `https://ks.carsprogram.org/carsapi_v1/api/wzdx` | XML / WZDx | live / 60 s | | XML by request | XML: login | ⚠️ 401 / ✅ 200 |
| **Multi-state** | **Midwest Winter Road Conditions** (Iowa DOT republishes 8 neighbors) | `https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/Midwest_Winter_Road_Conditions_View/FeatureServer/0` (item c8475c490fd24aee8bdbbe5b2c0392c4) | ArcGIS polylines | every 10 min Oct 15–Apr 15 | segments by `SOURCE`: ND 749, SD 875, NE 886, MN 883, KS 1,029 (+ IL, MO, WI); fields `ROAD_CONDITION`, `HEADLINE`, `REPORT_UPDATED`, `ROUTE_NAME` (**Iowa is not in it**: use `511_IA_Road_Conditions_View`) | CC BY 4.0; "should only be used for reference" | no | ✅ 200 |
| Multi-state | Iowa DOT TV-station KML | `https://cloud.iowadot.gov/GIS/data/winterroadconditions/tv/` → `Iowa.kml`, `NorthDakota.kml` (0.5 MB), `SouthDakota.kml`, `Nebraska.kml` (34 MB), `Minnesota.kml`, `Kansas.kml`, `current.kml` (80 MB), `plows.kml` | KML | 10 min | same conditions as above | Iowa DOT | no | ✅ 200 (listing dated 2026-12-10 19:45 local) |

### 2d. Animals, crashes, other

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Iowa DOT Historic Deer Kill Locations | `https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/Iowa_Historic_Deer_Kill_Locations_Public_View/FeatureServer/0` | ArcGIS points | ongoing (2005–2026) | – | – | – | – | ✅ 138,965 pts | – | **CC0** | no | 1,000–2,000 rec/query (page it) | bake | ✅ 200 |
| Iowa DOT crash-reduction layers | `Primary_Road_Segments_PCR_*`, `Paved_Secondary_Roads_PCR_*`, `Intersections_*` on the same org (2016–2020) | ArcGIS | static | – | – | – | – | ✅ | – | Iowa DOT | no | – | bake | ✅ listed (not winter-specific) |
| NLCD land cover + USFS Tree Canopy (deer habitat) | see research 09 (TCC v2025-6) | GeoTIFF | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public / CC BY 4.0 | no | – | bake | ✅ (TCC) |
| OSM shelterbelts / woods / rivers | `natural=tree_row`, `natural=wood`, `landuse=forest`, `waterway=river|stream` | OSM PBF | daily | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ODbL | no | – | bake | ⚠️ not counted (Overpass blocked from sandbox) |
| Nebraska animal crashes | https://dot.nebraska.gov/safety/crash/animal (❌ 404 now); crash portal https://ntip.nebraska.gov (✅ 200) | web | – | – | – | ⚠️ | – | – | – | – | – | – | – | county-level only per search |
| MN deer-vehicle collision study | https://www.cts.umn.edu/research/featured/ruralneeds/DVC (✅ 200) | report | – | – | – | – | ⚠️ ~1,200 reported DVCs/yr | – | – | – | – | – | – | background only |
| State Farm odds | statefarm.com newsroom | web | yearly | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ IA 1 in 81 | ⚠️ | © | – | – | – | ⚠️ 401 to scripts; figures from search snippets (unverified) |
| FRA Blocked Crossing reports | https://www.fra.dot.gov/bcirIncidents (✅ 200) | web | ongoing | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | no | – | – | ⚠️ bulk download not found. History only ("often blocked"), not live |

Notes:
- **Iowa DOT's ArcGIS Online org** (`services.arcgis.com/8lRhdTsQyJpO52F1`) is the best single source in the region. It also
  hosts `511_MO_View`, `Closure_Gate_View`, `Winter_Storm_Analysis_48HR_View` and `511Incidents_RestAreas`. List it:
  `https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services?f=json`.
- **Castle Rock "CARS" platform** runs IA, NE, KS (GraphQL at `/api/graphql`) and MN (new "511x" REST JSON). The official
  route for third parties is the CARS XML feed (login by request). The GraphQL/JSON endpoints are what the public web maps
  use. Treat them as unofficial: cache, poll gently (≥ 5 min), identify the app in the User-Agent, and fall back to the
  official ArcGIS/WZDx/XML sources if they change.
- **Camera images**: Iowa `ImageURL` (e.g. `https://atmsqf.iowadot.gov/SNAPSHOTS/PUBLIC/Metro/wwdtv039hd.jpeg`); MN
  `views[].url`; ND `Cameras[].LinkPath`; SD `cameras[].image` on `sd.cdn.iteris-atis.com/camera_images/...`; NE/KS/IA
  GraphQL `... on Camera { views(limit:5){ ... on CameraView { url } } }`. Load the image only when a camera card is opened.
- **SDA query that worked** (dominant component, surface horizon):
  ```sql
  SELECT mu.mukey, mu.muname, c.compname, c.comppct_r, c.drainagecl, c.hydgrp, ch.hzdept_r, ch.claytotal_r
  FROM mapunit mu
  JOIN component c ON c.mukey = mu.mukey AND c.majcompflag = 'Yes'
  LEFT JOIN chorizon ch ON ch.cokey = c.cokey AND ch.hzdept_r = 0
  WHERE mu.mukey IN (SELECT * FROM SDA_Get_Mukey_from_intersection_with_WktWgs84('point(-96.85 47.0)'))
  ```
  For whole states use gNATSGO or gSSURGO rasters plus a component-weighted clay table, not thousands of SDA calls.
- **MRMS `getSamples` example** (values along a route, one call):
  `GET .../obs/mrms_qpe/ImageServer/getSamples?geometry={"points":[[lon,lat],...],"spatialReference":{"wkid":4326}}&geometryType=esriGeometryMultipoint&mosaicRule={"mosaicMethod":"esriMosaicLockRaster","lockRasterIds":[<objectid of conus_QPE_72H>]}&returnFirstValueOnly=true&f=json`.
  Find the current objectid first with `query?where=name='conus_QPE_72H'&outFields=objectid,idp_validendtime&f=json`. The ids change every hour.

## 3. Gaps and blockers

- **WSSI Ground Blizzard no longer exists.** NWS notice SCN 25-72
  (https://www.weather.gov/media/notification/pdf_2025/scn25-72_wssi2025.pdf ✅ 200) removed "Ground Blizzard" because
  its science is now inside **Blowing Snow**. Flash Freeze was removed too. The GIS file `GROUND_BLIZZARD_Days_1_3_latest.zip` is stale
  (2025-10-20), and the MapServer has no layer for it. **Workaround:** use WSSI Blowing Snow (layers 23–27), plus our own
  ABR/FGF blowing-snow model at points (snow depth from NOHRSC, wind/temperature from obs or a forecast), plus spec 17.
- **No public low-water-crossing lists** for ND/SD/NE/MN/IA/KS. **Workaround:** derive candidates in the pipeline:
  (1) OSM `highway=ford` / `ford=yes` / `bridge=low_water_crossing`; (2) every place a non-paved or local road crosses an
  NHD/NWM flowline **without** an NBI bridge (spec 03) or OSM `bridge=*` / `tunnel=culvert` within ~30 m, ranked by
  stream order and by the road being lower than the land around it (3DEP 10 m DEM). (3) the owner's own marks. Label them
  "possible low-water crossing". Many will be culverts.
- **Mud is not measured anywhere.** It must be a model: rain (MRMS) × surface (spec 03) × clay/drainage (SSURGO) ×
  drying time × thaw season, with the owner's "muddy here" marks as ground truth. Expect false alarms; say "risk", not
  "muddy".
- **RWIS coverage holes:** IEM has no current ND or KS rows, and SD pavement temperatures are missing. **Workaround:** ND
  from `travelfiles.dot.nd.gov/geojson/ess/ess.json`, SD from the SD511 CDN geojson, KS station positions from KanDrive
  (readings unverified). So KS black-ice relies on the probability model.
- **Undocumented 511 endpoints can change without notice** (ND travelfiles, SD Iteris CDN, MN 511x, IA/NE/KS GraphQL).
  Build each as a small adapter with a schema test against a saved sample. Show "source unavailable" rather than crash.
  The official CARS XML needs a login that the owner would have to request (§6).
- **Synoptic** free access is limited to .edu users for coursework/research. A personal chase app is a stretch of those
  terms. Use IEM and the state feeds instead.
- **MRMS GRIB2 is too heavy for the iPad on a hotspot** (CONUS files; GRIB2 decoding needs eccodes). **Workaround:** the
  app uses the MRMS **ImageServer** (`exportImage` PNG ≈ 14 KB for a state at 512 px; `getSamples` for points ahead).
  The engine/pipeline decodes AWS GRIB2 only for heavy jobs (multi-sensor Pass2, days-since-rain history).
- **Experimental NOAA services** (FIM, WSSI) can lag or change. Cache the last response and show its age.
- **iOS/sideload limits:** no push notifications. Driving alerts work because the app keeps running in the background with
  its audio session (the radio) and location updates. Speak alerts through the existing speech queue; nothing here
  needs paid entitlements.
- **Deer zones are a model**, validated only where data exists (Iowa CC0 carcass data). Other states have only
  county-level or report-level numbers.
- **"Stuck drivers near you"** has no data source. Use 511 incidents with `cause`/`headline` text (crash, vehicle off
  road, jackknife), spec 04/05 local reports, and Iowa crash layers for clusters.
- **Overpass/Geofabrik weren't reachable from this sandbox** (Overpass: "permanently banned" for the shared IP;
  Geofabrik: connection reset). GitHub Actions runners likely work. Prefer Geofabrik `.osm.pbf` + `osmium` over public
  Overpass in CI, since Overpass bans heavy CI use.

## 4. Recommendation

- **Pipeline `data/pipelines/hazards/` (static, monthly), per state → `layers-hazards` PMTiles:**
  - `soils`: join gNATSGO/gSSURGO mukey → component-weighted surface clay % (0–25 cm) and drainage class (use ISSR-800
    `clay_025.tif` / `drainage_class_int.tif` as a quick 800 m first version). Then **attach `clay_pct` and `drain_cls`
    to every road segment from spec 03's road layer** (sample along the segment, take the 80th percentile) so the app needs no
    soil raster.
  - `lowwater`: candidate crossings as above (OSM ford tags + road∩flowline without bridge/culvert), with stream order,
    "unpaved road" flag and NFHL zone if present.
  - `deer`: per road segment a static habitat score = share of 150 m buffer that is forest/woody wetland (NLCD) or TCC ≥
    30 %, plus within 300 m of a river/stream or OSM `natural=tree_row` (shelterbelt). Calibrate thresholds against the
    Iowa CC0 deer-kill density. Ship as a road-segment attribute.
  - `catfim` and NFHL flood-zone polygons (simplified), and RWIS/ESS station locations with "on bridge" flags (Iowa
    sensor names contain "Deck"; match others to NBI bridges within 50 m).
  - Tools: Python 3.11, `pyogrio`/`geopandas`, `rasterio` 1.5.x, GDAL 3.13, `osmium` 4.4 (pyosmium), tippecanoe →
    `pmtiles` 3.8 CLI. All are free.
- **Live data in the app (`HazardsCore` adapters, cached with age shown, Data Saver aware):**
  - **Rain/mud:** MRMS QPE ImageServer `getSamples` for the road ahead (24/48/72 h), every 30 min, and `exportImage` PNG for
    the overlay. Mud score per segment = f(rain 24/48/72 h, `clay_pct`, `drain_cls`, surface class from spec 03, hours since
    last ≥ 0.25″ rain, thaw flag Mar–Apr or ND load restrictions active) + boost from the owner's marks. Keep the formula in
    `HazardsCore` with unit tests. Confirm the ImageServer units against AWS GRIB2 once.
  - **Flood:** NWM `ana_inundation_extent` + `srf_18hr_rapid_onset_flooding` queried by bbox around you (FeatureServer
    `query` with `geometry=envelope`, `outFields=streamflow_cfs,update_time`, `maxAllowableOffset` for simplification);
    NWPS gauges in view. Low-water-crossing alert = candidate crossing ahead AND (≥ 1″/24 h within 10 km upstream area via
    MRMS samples OR a rapid-onset / inundation polygon within 1 km OR the nearest gauge at action stage or above).
  - **Hydroplaning:** use the radar the map already shows (spec 01) at your position, or MRMS `PrecipRate` via the engine.
    Caution when rate ≥ ~1″/h on roads with speed ≥ 55 mph. Spoken once per cell.
  - **Black ice ("likely", never certain):** pavement temperature from IEM (IA/MN/NE/SD), ND `ess.json`, Iowa RWIS deck
    sensors, MN 511 RWIS, SD511 RWIS, and Iowa plow `ROADTEMP`. Rule: nearest sensor ≤ 32 °F (or air ≤ 34 °F with clear
    sky/calm wind at night) AND moisture (precip in last 6 h from MRMS, or dewpoint ≥ surface temp ⇒ frost). **Bridges first:**
    raise one level on NBI bridges (spec 03). Skip METRo/RoadSurf for v1.
  - **511:** one adapter per state: ND travelfiles (roads, cameras, plows), SD Iteris CDN + Midwest layer, NE GraphQL,
    MN 511x JSON, IA official ArcGIS (CC BY 4.0), KS GraphQL. Winter road conditions for ND/SD/NE/MN/KS from the **Midwest
    layer** (one query) and IA from `511_IA_Road_Conditions_View`. Work zones from WZDx (ND, SD, MN, IA, KS). Poll every
    5 min while on the Map tab or while driving, 15 min otherwise. Fetch camera images only on tap.
  - **Drifting:** WSSI Blowing Snow layers 24–27 `query` by your area every 2 h in Winter mode, plus the ABR blowing-snow
    function ported from the page JS (inputs: obs/forecast temp and wind, NOHRSC snow depth, snow age from last snowfall).
    Plug in spec 17's per-road drift layer when it exists.
  - **Whiteout escape:** IEM ASOS + RWIS `vsby` within 30 mi. If ≤ ½ mi nearby, show the nearest town, truck stop (spec 09
    gas stations with 24/7) and rest area (ND/SD/IA/NE/KS/MN rest-area feeds above).
  - **Stuck drivers:** 511 incidents/crashes with text match ("in the ditch", "slide-off", "vehicle off road", "jackknife")
    plus spec 04/05 local reports. Label "best effort".
- **Skip:** Synoptic, MADIS, Road511, CARS XML (unless the owner requests a login), State Farm as a layer, METRo.
- **Attribution card** in the layer legend: NOAA/NWS, USDA-NRCS, Iowa DOT (CC BY 4.0), NDDOT "provided as-is and
  without liability", OpenStreetMap (ODbL), IEM.

## 5. Decisions that change the plan

- **Spec 08 "WSSI ground blizzard":** use WSSI **Blowing Snow** (MapServer layers 23–27). Ground Blizzard was removed
  in 2025 (SCN 25-72) and is stale in GIS.
- **Spec 08 low-water crossings:** there are no official lists in our six states. The layer is a **derived "possible
  low-water crossing"** layer (OSM fords + road∩stream without bridge/culvert) plus the owner's marks.
- **Spec 08 data flow:** soils and deer habitat are **baked into spec 03's road segments as attributes** in the hazards
  pipeline (needs read access to the roads pipeline output). The app computes mud and deer risk from these plus live
  MRMS samples, so it doesn't ship soil rasters.
- **Spec 08 rain source:** the app uses the **MRMS ImageServer** (exportImage/getSamples), not GRIB2. GRIB2 from AWS is
  for the engine/pipeline only.
- **Spec 08 "511 for each state":** every state has a 511 website (ND's is the NDDOT travel map / ND Roads, travel.dot.nd.gov).
  What 3 of 6 states (ND, SD, MN) lack is a *documented developer API* for it. We read the same JSON/GraphQL files their
  511 web maps load. For ND those are plain GeoJSON files on `travelfiles.dot.nd.gov`, which returned 200 on 2026-12-11.
  We also use and on Iowa DOT's CC BY 4.0 **Midwest Winter Road Conditions**
  layer, which already covers ND, SD, NE, MN and KS conditions.
- **Spec 17:** the NWS Aberdeen blowing-snow model code is readable in the page source. It can be ported directly, so
  there's no need to re-derive BH05 from the paper.

## 6. Open questions for the owner

- Do you want to request the **official Castle Rock CARS XML feeds** (NE, MN, KS, IA) at
  https://www.castlerockits.com/xml-data-feeds? It's free as far as the page says, but needs a login. The app works
  without it using the public web-map endpoints. The login is a backup if those change.
- What **truck/driving style** should "mud risk" assume? A 2008 Titan, 2WD or 4WD? This sets how much rain on clay
  counts as "don't go".
- Should the app be allowed to poll 511 feeds in the background while the radio plays (more data use on the hotspot), or
  only while the Map tab is open?
