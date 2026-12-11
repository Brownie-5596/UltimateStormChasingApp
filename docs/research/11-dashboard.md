# Research — 11 Dashboard tab (weather wall + night & photo)

> Spec: `docs/specs/11-dashboard.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

## 1. Already exists

| Name | Link | What it does | License / terms | What to copy / learn |
|---|---|---|---|---|
| **UND Virtual Weather Wall** (the thing the owner liked) | https://weather.atmos.und.edu/weather-wall ✅ 200 | Panels: Regional ASOS time series, ceilometer time series, sounding analysis, NEXRAD analysis, surface analysis, RAP analysis, HRRR / GFS / CONUS WRF / regional WRF forecasts, forecast meteogram, NWS products. Images are static PNGs, e.g. `/uploads/graphics/asos_timeseries/asos_timeseries_20261211_015002_00-GFK.png`, `/uploads/graphics/sounding/sounding_20261211_000000_01-anl-kgfk.png` (file names change every run) | No terms found (unverified) | **The panel list to copy.** All of it is Grand Forks-centred, so for "wherever he is" we rebuild the same panels from the national sources below. Linking to the UND page from the Grand Forks region preset is easy and free. |
| SPC Mesoanalysis | https://www.spc.noaa.gov/exper/mesoanalysis/ ✅ | Hourly RAP-based parameter maps by sector | Public domain (NOAA) | Use its images directly (section 2). |
| SounderPy | https://pypi.org/project/sounderpy/ ✅ (v3.3.0, 2026-11-23, MIT per PyPI classifier); site https://sounderpy.app | Python: gets observed / model / reanalysis profiles and draws SPC-style soundings and hodographs | MIT | The engine-rendered sounding option. Depends on cartopy, metpy, arm-pyart, cfgrib/eccodes (heavy, but fine on the PC). |
| MetPy | https://pypi.org/project/MetPy/ (1.7.1 installed and tested here) | Thermodynamics, `Level3File` reader for NEXRAD Level III | BSD-3 | Tested: reads the VAD Wind Profile (product 48) and its text table. Reference for the Swift formulas. |
| SHARPpy / NSHARP | (not re-checked) | Classic sounding analysis | BSD | Formula reference only. |
| CIMSS ProbSevere / LightningCast pages | https://cimss.ssec.wisc.edu/severe_conv/probsev.html ✅, https://cimss.ssec.wisc.edu/severe_conv/pltg.html ✅ | Docs and links to RealEarth viewers | "Do not reproduce or disseminate without consent of University of Wisconsin-Madison CIMSS/SSEC" (disclaimer page ✅) | Personal viewing in our own app is not dissemination. Don't republish their images publicly. |
| WoFS viewer | https://cbwofs.nssl.noaa.gov/forecast ✅, https://cbwofs.vlab.noaa.gov/forecast ✅ | Interactive Warn-on-Forecast viewer | "When WoFS data is presented publicly please include the acknowledgement, 'WoFS data courtesy of the National Severe Storms Laboratory using federal funding.'" | Web view / link, not a feed (section 3). |
| NASA Spritacular | https://science.nasa.gov/citizen-science/spritacular/ ✅, https://spritacular.org/ ✅ | Sprite citizen science, how-to | – | Their advice: be **60–250 miles** from the storm with a clear dark view above it, aim above the storm, 20–85 mm lens, sync camera clock. Matches our sprite finder. |
| PhotoPills / Stellarium (apps) | – | Moon and Milky Way planning | paid / GPL | Our planner needs only a small part of that; we compute it ourselves. |
| Light pollution maps | https://www.lightpollutionmap.info/ ✅, https://djlorenz.github.io/astronomy/lp/ ✅ | Sky-brightness overlays | see table | Use for "dark spot" suggestions (or leave to spec 09 places). |

Nothing makes the Dashboard unnecessary. The pieces exist but are spread over a dozen sites, and none is centred on
your GPS position.

## 2. Data sources

Coverage: ✅ covers the state, ⚠️ partial, ❌ no. "National" products cover all six states.

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **ProbSevere v3 (NCEP operational feed)** | `https://mrms.ncep.noaa.gov/ProbSevere/PROBSEVERE/` (old `/data/ProbSevere/` path 301-redirects) | GeoJSON (gzip ≈ 5 KB, raw ≈ 40–55 KB) | every 2 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA operational, public domain | no | none stated | cache last | ✅ 200 on 2026-12-11 |
| ProbSevere v3 via RealEarth | `https://realearth.ssec.wisc.edu/api/shapes?products=PROBSEVEREV3` | GeoJSON | 2 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | CIMSS disclaimer | no | none stated | cache | ✅ 200 |
| **LightningCast** (RealEarth) | `https://realearth.ssec.wisc.edu/api/image?products=PLTGGOESEastRadC&bounds=S,W,N,E&width=&height=` | PNG (watermarked) | 5 min (CONUS), 1 min (meso) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | CIMSS disclaimer; RealEarth states no terms or limits | no | none stated | cache | ✅ 200 |
| RealEarth GOES-19 imagery | `…/api/image?products=G19-ABI-CONUS-BAND02` (vis), `G19-ABI-CONUS-BAND13` (IR), `G19-ABI-CONUS-true-color` | PNG | 5 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | as above | no | none stated | cache | ✅ 200 |
| RealEarth point values | `…/api/data?products=G19-ABI-CONUS-BAND13&lat=&lon=` → `["249.7 brightness temp. (K)"]` | JSON | 5 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | as above | no | – | no | ✅ 200 (GLM FED returns only "RGB") |
| GOES-19 sector images (NESDIS STAR) | `https://cdn.star.nesdis.noaa.gov/GOES19/ABI/SECTOR/{umv,nr,sp,cgl}/{GEOCOLOR,02,13}/latest.jpg` (also `600x600.jpg`, ≈ 270 KB) | JPG | 5 min | ⚠️ umv east / nr west | ⚠️ nr/umv | ⚠️ (umv south edge / sp?) | ✅ umv | ✅ umv | ⚠️ sp | public domain | no | – | cache | ✅ 200 |
| **WSSI images** (WPC) | `https://www.wpc.ncep.noaa.gov/wwd/wssi/images/web_CONUS_WSSI_Maximum_{Overall,Blowing_Snow,Snow_Amount,Snow_Load,Ice_Accumulation}.png`, `web_CONUS_r24h_BlowingSnow_f{24,48,72}.png` | PNG ≈ 560–660 KB | WPC cycles (unverified: 2–4/day) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200 |
| **WSSI MapServer** | `https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer` (layers 0–27; Blowing Snow = 23 group, 24 Day 1, 25 Day 2, 26 Day 3, 27 Days 1–3) | ArcGIS REST (export PNG / query JSON) | same | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200; `export?bbox=-104,40,-89,49.4&bboxSR=4326&layers=show:24&f=image` → 3 KB PNG |
| WSSI KMZ / SHP | `https://www.wpc.ncep.noaa.gov/wwd/wssi/gis/kmz/BLOWING_SNOW_Day_1_latest.kmz` (+ `gis/shp/`) | KMZ / SHP | same | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | yes (file) | ✅ 200 |
| **Open-Meteo pressure levels** | `https://api.open-meteo.com/v1/forecast?latitude=..&longitude=..&hourly=temperature_850hPa,dew_point_850hPa,wind_speed_850hPa,wind_direction_850hPa,geopotential_height_850hPa,...&models=gfs_hrrr&forecast_hours=18&wind_speed_unit=kn` | JSON | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **CC BY 4.0**; free only for non-commercial use (personal apps OK) | no | **600/min, 5,000/h, 10,000/day, 300,000/month.** More than 10 variables counts as fractional extra calls (15 vars = 1.5 calls) | cache | ✅ 200 (tested) |
| NOMADS grib filter | https://nomads.ncep.noaa.gov/gribfilter.php?ds=hrrr_2d ✅ (RRFS under `/pub/data/nccf/com/rrfs/prod/`, REFS ensemble under `/refs/`) | GRIB2 subset | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | **120 hits/min per IP** (2021 NWS notice; current page not found; unverified) | – | ✅ 200 |
| HRRR on AWS | `https://noaa-hrrr-bdp-pds.s3.amazonaws.com/hrrr.YYYYMMDD/conus/` | GRIB2 (+ `bufrsnd`) | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA Open Data | no | – | – | ✅ 200 |
| BUFKIT point soundings (Penn State) | `https://www.meteo.psu.edu/bufkit/data/{HRRR,RAP}/latest/hrrr_kgfk.buf` | BUFKIT text (75–90 KB) | hourly | ✅ (station list) | ✅ | ✅ | ✅ | ✅ | ✅ | academic, no terms found | no | – | cache | ✅ 200 |
| **Observed soundings** (IEM RAOB) | `https://mesonet.agron.iastate.edu/json/raob.py?ts=YYYYMMDDHH00&station=KOAX` | JSON (≈ 11 KB) | 00/12 UTC (+ specials) | ✅ BIS | ✅ ABR, UNR | ✅ OAX, LBF | ✅ MPX, INL | ⚠️ none in state (use OAX/MPX/DVN) | ✅ DDC, TOP | IEM, free | no | be polite | cache | ✅ 200 (KOAX 00Z, KBIS 12Z tested) |
| **SPC Mesoanalysis images** | `https://www.spc.noaa.gov/exper/mesoanalysis/s{SECTOR}/{param}/{param}.gif`. Sector 13 = Northern Plains, 14 = Central Plains, 15 = Southern Plains, 19/20 = national (unverified which), 16 NE, 11 NW, 12 SW. Underlays: `s13/{cnty,topo,hiway,cwa,population}/*.gif`. Overlays: `s13/{otlk,warns,rgnlrad,rpts}/*.gif` | GIF 1000×750, **transparent overlay** (tested) | hourly | ✅ s13 | ✅ s13 | ✅ s13/s14 | ✅ s13 | ✅ s13/14 | ✅ s14 | public domain | no | – | cache | ✅ 200 (s11–s20 sbcp) |
| SPC outlooks, MDs, watches | already in Storm Radio (`SPCProducts.swift`, `WeatherClient.outlookLayer`) | GeoJSON / text | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | – | reused |
| **NEXRAD VWP (Level III product 48, "NVW") latest** | `https://tgftp.nws.noaa.gov/SL.us008001/DF.of/DC.radar/DS.48vwp/SI.k{site}/sn.last` (≈ 7.5 KB) | NEXRAD Level III binary with a text table | each volume scan (4–10 min) | ✅ MVX, BIS, MBX | ✅ ABR, FSD, UDX | ✅ OAX, UEX, LNX | ✅ MPX, DLH | ✅ DMX, DVN | ✅ ICT, TWX, DDC, GLD | public domain | no | – | cache last | ✅ 200 (KOAX 01:37Z at 01:50Z) |
| NEXRAD Level III archive | `https://unidata-nexrad-level3.s3.amazonaws.com/?list-type=2&prefix=OAX_NVW_2026_12_11` | same | same | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA Open Data | no | – | – | ✅ 200 (same latency as tgftp) |
| Nearest radar | `https://api.weather.gov/points/{lat},{lon}` → `radarStation` (Storm Radio's `PointInfo.radarStation` already parses it) | JSON | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | – | ✅ |
| **Surface obs (ASOS) now** | `https://mesonet.agron.iastate.edu/api/1/currents.json?network=ND_ASOS` (fields include `tmpf, dwpf, sknt, gust, drct, vsby, mslp, wxcodes, utc_valid`) | JSON | 5–20 min | ✅ 40 stn | ✅ 31 | ✅ 45 | ✅ 102 | ✅ 61 | ✅ 65 | IEM, free | no | be polite | cache | ✅ 200 |
| ASOS time series | `https://mesonet.agron.iastate.edu/cgi-bin/request/asos.py?station=GFK&data=tmpf&data=dwpf&data=sknt&data=drct&data=vsby&year1=..&format=onlycomma&report_type=3` | CSV | same | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM | no | – | cache | ✅ 200 |
| RWIS via IEM | `currents.json?network={MN,SD,NE,IA}_RWIS` | JSON | 10–20 min | ❌ (ND_RWIS empty) | ✅ 133 (no vsby) | ✅ 35 (no vsby) | ✅ 171 (161 with vsby) | ✅ 89 | ❌ (KS_RWIS empty) | IEM | no | – | cache | ✅ 200 |
| NDAWN | `https://ndawn.ndsu.nodak.edu/table.csv?station=78&variable=hdt&ttype=hourly&quick_pick=1_d` | CSV | hourly | ✅ | ⚠️ few | ❌ | ⚠️ west MN | ❌ | ❌ | NDSU, no terms found | no | – | cache | ✅ 200 |
| Nebraska Mesonet | https://mesonet.unl.edu/ ✅ (`nsm.unl.edu` ❌ proxy 502) | web maps / PNG | – | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | unknown | – | – | – | ⚠️ no machine feed found (unverified); also not in IEM currents |
| ISU Soil Moisture network | `currents.json?network=ISUSM` | JSON | 1 min | ❌ | ❌ | ❌ | ❌ | ✅ 25 | ❌ | IEM | no | – | cache | ✅ 200 |
| WPC surface analysis | `https://www.wpc.ncep.noaa.gov/sfc/namussfcwbg.gif` | GIF | 3 h | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200 |
| **Warn-on-Forecast** | https://cbwofs.nssl.noaa.gov/forecast, https://cbwofs.vlab.noaa.gov/forecast | JS viewer (SignalR hub `/forecastHub`), PNGs on Azure Front Door (`root_graphics` = `https://ep-wofs-postv2-…azurefd.net/tertiary` or `/primary`) | every 30 min during runs | ⚠️ only when a domain is placed there | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | NSSL experimental; acknowledgement required when shown publicly | no | – | no | ✅ 200; image URLs ❌ 404 (see notes) |
| HRRR/RRFS images | SPC HREF https://www.spc.noaa.gov/exper/href/ ✅, NCEP MAG https://mag.ncep.noaa.gov ✅, GSL https://rapidrefresh.noaa.gov/hrrr/HRRR/ ✅ | JS viewers | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | – | ⚠️ direct image URL patterns not confirmed (pages are JS-built; MAG guesses 404) |
| SWPC OVATION aurora | `https://services.swpc.noaa.gov/json/ovation_aurora_latest.json` | JSON ≈ **925 KB** | 5 min (unverified) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | cache | ✅ 200 |
| GOES-19 GLM flashes | `https://noaa-goes19.s3.amazonaws.com/GLM-L2-LCFA/YYYY/DDD/HH/` (20-s NetCDF ≈ 450–500 KB each) | NetCDF | 20 s | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA Open Data | no | – | – | ✅ 200. **Engine only** (≈ 90 MB/h) |
| Falchi et al. World Atlas of sky brightness (2016) | DOI 10.5880/GFZ.1.4.2016.001 ✅ | GeoTIFF 2.9 GB, 30″ | static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **CC BY-NC 4.0** | request form | – | yes (after processing) | ✅ 200 (landing) |
| Lorenz light pollution atlas 2025 | https://djlorenz.github.io/astronomy/lp/ ✅ | PNG, 1/120° | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **no license stated** (contact author) | no | – | yes | ✅ 200 |
| lightpollutionmap.info | https://www.lightpollutionmap.info/help.html ✅ | tiles, GeoTIFF downloads, raster query API | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | credit "Jurij Stare, www.lightpollutionmap.info"; tile use / API: email for permission and key | API key | – | GeoTIFF yes | ✅ 200 |

### Notes per source

- **ProbSevere v3 JSON** (`MRMS_PROBSEVERE_YYYYMMDD_HHMMSS.json`; list the directory and take the newest file, since
  there's no "latest" alias). Top-level keys: `source, product ("ProbSevere 3.0"), validTime, productionTime, type,
  features`. Each feature is a Polygon with string properties, including `ProbSevere, ProbHail, ProbWind, ProbTor,
  MESH, MUCAPE, MLCAPE, EBSHEAR, SRH01KM, FLASH_RATE, FLASH_DENSITY, MaxFED, COMPREF, EchoTop_50, VIL, MOTION_EAST,
  MOTION_SOUTH, SIZE, ID`. **`MOTION_EAST`/`MOTION_SOUTH` give per-cell storm motion** (units are probably m/s;
  check against radar before relying on them). The same feed is useful to spec 12 (storm-track ETAs) and to the
  sprite finder (`FLASH_RATE`). Send `Accept-Encoding: gzip`; the server compresses it to about 5 KB.
- **LightningCast** products in RealEarth: `PLTGGOESEastRadC` (v1 CONUS), `PLTG-abi-mrms-GOESEastRadC` (v2, ABI +
  MRMS predictors), `PLTGGOESEastRadM1/M2` (1-min mesoscale sectors). Times: `/api/times?products=…`, latest:
  `/api/latest?products=…`. `/api/image` takes `bounds=S,W,N,E` or `center=lat,lon&zoom=` with `width`, `height`,
  `time`, `format`. Several products can be stacked in one call (`products=A,B`). Images are watermarked.
  RealEarth also serves `G19-ABI-CONUS-BAND02/13` and GLM flash extent density (`GOESEastGLMFEDRadC`).
- **WSSI:** prefer the MapServer `export` with a bbox around you (≈ 3 KB) over the CONUS PNGs (≈ 600 KB each) on a
  phone hotspot. `query` on layer 24 returns polygons with `impact`, `valid_time`, `start_time`, `end_time`.
- **Open-Meteo levels**, tested 2026-12-11 at 41.3 N 96.0 W, one forecast hour:
  - `gfs_hrrr` returns **1000, 975, 950, 925, 900, 875, 850, 825, 800, 775, 750, 700, 650, 600, 550, 500, 450, 400,
    350, 300, 275, 250, 225, 200, 175, 150, 125, 100, 50 hPa** (no 70/30/20/10).
  - `gfs_global` returns all of those plus 70/30/20/10.
  - `ecmwf_ifs025` and `gem_hrdps_continental` also return levels.
  - `ncep_nbm_conus` returns nulls, and `ncep_nam_conus` returned nothing (connection reset; unverified).
  - Variables per level: `temperature_`, `dew_point_` (or `relative_humidity_`), `wind_speed_`, `wind_direction_`,
    `geopotential_height_`. Add surface fields: `temperature_2m, dew_point_2m, surface_pressure, wind_speed_10m,
    wind_direction_10m`.
  - Cost: one sounding ≈ 29 levels × 5 variables + 5 ≈ 150 variables ≈ **15 calls**. Hourly refresh over a 12-hour
    chase ≈ 180 calls/day, far under the limits.
- **VWP parsing** (tested with MetPy 1.7.1 on the live KOAX file). The product's text block holds a table:
  ```
                      VAD Algorithm Output  12/11/26  01:37
      ALT      U       V       W    DIR   SPD   RMS     DIV     SRNG    ELEV
     100ft    m/s     m/s    cm/s   deg   kts   kts    E-3/s     nm      deg
      029    -0.0     2.0    -1.6   179   004   6.1    0.0330   16.20    0.9
  ```
  In the raw bytes each line is a 2-byte big-endian length (0x0050 = 80) followed by 80 ASCII characters, and pages end
  with 0xFFFF. **Swift can parse it without a Level III decoder**: find `"VAD Algorithm Output"`, then read
  length-prefixed lines. ALT is in hundreds of feet MSL, so subtract the radar elevation for AGL. Build the hodograph
  from (U, V) by height; compute 0–1 / 0–3 km SRH and Bunkers storm motion in DashboardCore.
- **WoFS:** the viewer page embeds `model_defaults` (e.g. `model: "WOFSRun20261205-151228d1", rd: "20261205",
  rt: "202612060300", product: "t_2__ens_mean"`), so runs happen even in December. Images are built as
  `{root_graphics}/{image_directory}/{YYYYMMDD}/{HHMM}/{product}_f{minutes:000}.png`. `image_directory` comes from the
  SignalR hub, and our guess using the model name returned 404, so direct images aren't reliably reachable
  (unverified). The NWS WoFS demonstration ran April 2025 – September 2026
  (https://vlab.noaa.gov/web/osti-modeling/warn-on-forecast-system ✅). Domains are relocatable, about 900 × 900 km,
  3 km grid.
- **Model images:** SPC HREF, MAG and GSL pages are JavaScript-built, and we couldn't confirm a stable image URL. Pivotal
  Weather and College of DuPage are websites, not APIs. Link to them, don't scrape them.

### Sprite viewing geometry (computed, spherical Earth R = 6371 km, no refraction)

Elevation angle `e = atan2(cos(d/R) − R/(R+h), sin(d/R))` for a sprite at height h above a storm at ground distance d:

| Distance | 50 km (sprite bottom) | 70 km (bright body) | 90 km (top) |
|---|---|---|---|
| 100 km / 62 mi | 26.0° | 34.4° | 41.3° |
| 150 km / 93 mi | 17.7° | 24.2° | 30.1° |
| 200 km / 124 mi | 13.1° | 18.3° | 23.2° |
| 250 km / 155 mi | 10.1° | 14.4° | 18.5° |
| 300 km / 186 mi | 8.1° | 11.7° | 15.2° |
| 400 km / 249 mi | 5.3° | 8.1° | 10.8° |
| 500 km / 311 mi | 3.4° | 5.7° | 7.9° |

So at the spec's 100–300 mi, aim about 5–25° above the horizon toward the storm (bearing = great-circle bearing to the
storm or its trailing stratiform region). A 15 km anvil at 300 km sits only about 2° up, so the sprite appears well
above the anvil. Spritacular says to be 60–250 mi away. Sprites come mostly from large positive CG flashes in the
stratiform regions of MCSs. That isn't measured in any free feed, so use high `FLASH_RATE` (ProbSevere) / GLM flash
density as a proxy.

### Moon and Milky Way

- Swift libraries:
  - **SwiftAA** (https://github.com/onekiloparsec/SwiftAA, MIT, SPM, last commit 2026-05-31, wraps the AA+ C++
    library, builds on Linux per its README) is accurate but heavy.
  - **suncalc.js** (https://github.com/mourner/suncalc, BSD-2-Clause, last commit 2026-11-10) has a moon
    position/illumination/rise-set algorithm of about 300 lines, easy to port.
  - `shogo4405/SunCalc` (a Swift port) couldn't be checked: clone failed, probably moved or private.
- **Recommendation: port suncalc.js's moon functions into `DashboardCore`** (pure Swift, Linux-testable, attribute
  BSD-2). Reuse Storm Radio's `SunTimes` (NOAA) for the sun.
- Galactic Center: RA 17h45m40s, Dec −29.008° (J2000). Altitude/azimuth comes from local sidereal time; "core
  visible" = GC altitude > 5–10°, sun altitude < −18° (astronomical night), and the moon below the horizon or
  < 30 % lit. **At Grand Forks (47.9° N) the core never rises above ≈ 13°; at Omaha (41.3° N) about 20°.** Tell
  the owner the core is low on the southern horizon up there and needs a clear, dark southern view.
- Aurora: SWPC OVATION JSON is a 360 × 181 lon/lat grid of probabilities (≈ 925 KB). Fetch it only when the Night
  section is open and on Wi-Fi, or let the engine trim it. The spec says "room for the owner's existing aurora tools", so
  link or embed those instead of rebuilding.

## 3. Gaps and blockers

- **No push / no background budget:** panels refresh only while the app runs. The app already runs in the background
  for the radio (audio/location), but downloading images in the background wastes hotspot data. Refresh visible tiles
  only, and keep the last copy with its age (as the spec says).
- **Hotspot data:** the big items are WSSI CONUS PNGs (600 KB), the OVATION JSON (925 KB), STAR GeoColor (270 KB at
  600×600) and SPC mesoanalysis GIFs (40–70 KB each). Use RealEarth/MapServer bbox images sized to the tile, and
  respect Storm Radio's Data Saver (`DataSettings`).
- **WoFS:** no public API, and images sit behind a hub-driven viewer. Best workaround: a WoFS tile that opens the
  viewer in a `WKWebView` (both NSSL and VLAB URLs), plus a "Running near you?" hint only if the engine can find it
  later (unverified, see section 6). Don't scrape the Azure image store.
- **Model images for the region:** no stable free image API was confirmed. Workarounds:
  (a) draw a **forecast meteogram** and **point sounding** in the app from Open-Meteo HRRR;
  (b) let the engine render a few regional HRRR/RRFS maps (simulated reflectivity, UH tracks) with Herbie (MIT,
  v2026.11.0) from `noaa-hrrr-bdp-pds` and publish PNGs in its feed;
  (c) link-out tiles to SPC HREF, Pivotal and COD.
- **Point sounding accuracy:** Open-Meteo's HRRR is interpolated to the point and has 25 hPa spacing near the ground,
  coarser than native HRRR (50 levels). That's fine for CAPE/shear/SRH at a glance, not for fine inversion detail.
  BUFKIT has full resolution but only at fixed stations.
- **Lightning for "close strike" safety:** no free, real-time ground-strike feed for an app. NLDN/ENTLN are paid, and
  Blitzortung forbids commercial use and wants apps to use their own server, with access tied to running a station
  (see `docs/research/12-radio-additions.md`). GLM has a few km resolution and about 20 s+ latency, and misses some
  flashes. **The 30-minute countdown must work from a manual "I heard thunder / saw a close strike" button**, with
  GLM-via-engine as an optional automatic trigger.
- **Clear sky between you and the storm (sprite finder):** no cloud-mask API. Workaround: sample GOES band 13
  brightness temperature with RealEarth `/api/data` at 5–8 points along the line to the storm. Warm (> 260 K at
  night) means mostly clear, cold means cloud tops in the way. That's a rough heuristic, labelled as such.
- **Backup targets by drive time:** needs routing (spec 10). MapKit `MKDirections` works with a free Apple ID (the
  Maps capability is in Apple's free column) but needs network. Offline: straight-line distance × road factor until
  spec 10 lands.
- **Nebraska Mesonet / Kansas Mesonet** have no machine-readable feed we could confirm. Use ASOS + RWIS + NDAWN via
  the sources above.

## 4. Recommendation

- **DashboardCore (Swift, Linux-tested):**
  - Parsers: ProbSevere GeoJSON, IEM RAOB JSON, IEM currents JSON, ASOS CSV, Open-Meteo levels JSON, the VWP text
    table, NDAWN CSV.
  - Calculations: parcel thermodynamics (SB/ML/MU CAPE, CIN, LCL, LFC), 0–1/0–3/0–6 km shear, SRH, Bunkers motion;
    sun/moon (port of suncalc.js), Galactic Center alt/az, sprite elevation/bearing; panel cache records (URL, fetched
    at, bytes).
- **Soundings panel:**
  - Observed: nearest of BIS/ABR/UNR/OAX/LBF/MPX/INL/DDC/TOP/DVN via IEM RAOB JSON.
  - Model "at your location": Open-Meteo `models=gfs_hrrr` (fallback `gfs_global`, 0–48 h), drawn as a Skew-T +
    hodograph in SwiftUI Canvas.
  - Engine-rendered SounderPy image optional, as a second opinion when the PC runs. SounderPy BUFKIT "latest" data is
    per station; its RAP analysis works at any point.
- **Storm motion / hodograph panel:** `PointInfo.radarStation` → fetch
  `tgftp…/DS.48vwp/SI.k{site}/sn.last` (7.5 KB) every 5 min while visible → parse the text table → hodograph + Bunkers
  right/left movers + "VWP 6 min old".
- **SPC panel:** keep Storm Radio's Products section. Add mesoanalysis GIFs for sector 13 (ND/SD/MN/NE north) or 14
  (NE/IA/KS) by GPS, layered: `topo` + `cnty` underlay + param overlay. Params: `sbcp`, `mlcp`, `srh1`, `shr6`,
  `stpc`, `scp`, `lr75`, `pmsl` etc. (names as in SPC's own menu; check each before shipping).
- **Satellite panel:** RealEarth `/api/image?products=G19-ABI-CONUS-BAND02` (day) / `BAND13` (night), `bounds` = 6°
  box centred on you, `width`/`height` = tile pixels. Animate by fetching the last 6–12 `times`.
- **LightningCast / ProbSevere panel:** a RealEarth image (`PLTG-abi-mrms-GOESEastRadC` + IR underlay) plus the
  ProbSevere polygons from MRMS JSON drawn natively (colour by `ProbSevere`, tap for probabilities). Hand the
  ProbSevere parser to spec 12 for ETAs.
- **WSSI panel (Winter mode):** MapServer `export` for layers 1–4 (Overall Day 1–3) and 24–27 (Blowing Snow), bbox
  around you. Tap opens WPC's page.
- **WoFS panel:** web-view tile (NSSL and VLAB links) with the required acknowledgement line. No scraping.
- **Models panel:** Open-Meteo meteogram (HRRR 18 h: T/Td, wind/gust, CAPE, precip). Link-outs to SPC HREF, Pivotal
  and COD. Engine PNGs later if spec 05 adds them.
- **Surface panel:** IEM currents for the nearest 3–5 ASOS/RWIS stations, plus a 12 h ASOS CSV time series. NDAWN when
  in ND/west MN. WPC surface analysis GIF.
- **Night & photo:**
  - Sprite finder: ProbSevere cells with high `FLASH_RATE` 100–300 mi away + darkness + moon + the GOES band-13
    line-of-sight check → bearing and elevation from the table above.
  - Moon/MW planner and structure-light planner: sun azimuth vs storm-motion vector (light on the storm's
    sun-facing side).
  - Rainbow hint: sun altitude < 42° with rain on the anti-sun side.
  - Lightning countdown: manual button, plus engine GLM when available.
  - Aurora: link to the owner's tools, and OVATION only on Wi-Fi.
- **Skip:** scraping Pivotal/COD/WoFS image stores; Blitzortung; on-device GRIB decoding; NOMADS from the app (keep
  NOMADS to the engine).

## 5. Decisions that change the plan

- **Soundings: draw in the app from Open-Meteo HRRR pressure levels.** That's the research pick the spec asked for:
  exact location, free, no PC needed. SounderPy images become an optional engine extra.
- **Hodograph from the radar VWP is parsed in Swift** from the product's text table (no Level III library needed); the
  latest file comes from tgftp, about 7.5 KB.
- **Warn-on-Forecast is a web-view tile, not an image panel.** No public image API was confirmed, and the NWS
  demonstration period ended September 2026.
- **Lightning safety countdown is manual-first.** No free real-time ground-strike feed exists for the app; GLM through
  the engine is optional.
- **ProbSevere's per-cell motion (`MOTION_EAST/SOUTH`) is a free source of radar storm tracks.** Shared with spec 12
  for storm-track ETAs.

## 6. Open questions for the owner

- Which of your aurora tools should the Night section link to (URLs or app names)?
- Do you want the engine (PC) to render regional HRRR/RRFS images and SounderPy soundings, or is the in-app
  meteogram + point sounding + link-outs enough?
- Region presets: Grand Forks and Omaha. Any others (a usual target area)? (Coordinates stay in local settings, not in
  the repo.)
