# Research — 15 Initiation timing (side project, PC)

> Spec: `docs/specs/15-initiation-timing.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| **SPC HREF Ensemble Viewer** | https://www.spc.noaa.gov/exper/href/ (✅ 200 on 2026-12-11) | Shows HREF probabilities and paintballs for reflectivity, UH and more. Since HREF retired on 3 Nov 2026 (see §2), its contents may now be REFS-based or frozen (unverified). | Public NWS web | The closest thing to "when do the models start storms". It is a picture, not a timing number. |
| **SPC Mesoscale Analysis** | https://www.spc.noaa.gov/exper/mesoanalysis/ (✅ 200); e.g. MLCAPE/MLCIN image `.../s13/mlcp/mlcp.gif` (northern Plains sector 13 ✅, central Plains 14 ✅) | Hourly RAP-based analysis of CIN, LFC, LCL, convergence and more. **Images only**; I found no public grid download. | Public | For analyses use the same raw RAP grids (`s3://noaa-rap-pds/`, ✅ listed). |
| **Warn-on-Forecast System (Cb-WoFS)** | Viewer https://cbwofs.nssl.noaa.gov/ (✅ 200); project https://wof.nssl.noaa.gov/ (✅ 200); Martin et al. 2024, BAMS 105:E1962, doi:10.1175/BAMS-D-23-0296.1 | Rapid-update (every 15–30 min) convection-allowing ensemble on a relocatable regional domain chosen for the day's severe threat (exact 2026 domain rules unverified). | Viewer is public. **No data download, API or terms are posted on the site.** | Treat it as an image link in the Dashboard. Don't parse it. Skinner et al. 2025, WAF 40:1839, doi:10.1175/WAF-D-24-0238.1, compares WoFS vs HRRR thunderstorm forecasts and is useful for weighting. |
| **Pivotal Weather / COD / Tropical Tidbits / WeatherBell timelines** | (not fetched; commercial or ad-supported) | Model maps; some have "ensemble timing" style plots. | Proprietary | Look and feel only. Nothing gives a "first ≥40 dBZ in my box per run" trend line. This is our niche. |
| **CI-forecast literature** | Kain et al. 2013, BAMS 94:1213, doi:10.1175/BAMS-D-11-00264.1; Burghardt et al. 2014, WAF 29:403, doi:10.1175/WAF-D-13-00089.1; Duda & Gallus 2013, WAF 28:994, doi:10.1175/WAF-D-13-00005.1; Trier et al. 2015, MWR 143:3726, doi:10.1175/MWR-D-15-0133.1; Trier et al. 2019, WAF 34:1633, doi:10.1175/WAF-D-19-0087.1; Roberts et al. 2020, WAF 35:2293, doi:10.1175/WAF-D-20-0069.1 | Kain et al. 2013 define model CI as the first ≥35 dBZ at −10 °C in a CAM and build probabilistic CI forecasts from it. They are the direct template for this spec. Burghardt et al. 2014 use an object-based approach to High Plains CI in a WRF ensemble and look at timing and location errors. Duda & Gallus 2013 find CI skill better under strong large-scale forcing. Trier 2015/2019 show how small low-level thermodynamic differences shift CI timing. Roberts 2020 assess what an "ensemble of opportunity" (HREF-like) adds. | – | Use Kain's definition. Expect timing errors of order 1–2 h under weak forcing. Present the **spread** of times, not a single time. |
| **Why CI timing is hard** | Crook 1996, MWR 124:1767, doi:10.1175/1520-0493(1996)124<1767:SOMCFB>2.0.CO;2; Weckwerth & Parsons 2006, MWR 134:5, doi:10.1175/MWR3067.1; Ziegler & Rasmussen 1998, WAF 13:1106, doi:10.1175/1520-0434(1998)013<1106:TIOMCA>2.0.CO;2; Lock & Houston 2014, MWR 142:240, doi:10.1175/MWR-D-13-00082.1; Houston & Niyogi 2007 (not DOI-checked) | Crook showed that ~1 K boundary-layer temperature or ~1 g/kg moisture changes decide whether convection initiates. Lock & Houston find CIN and LFC-related parameters discriminate initiation better than CAPE. | – | Justifies adding a "**cap check**" next to the reflectivity timing: when MLCIN in the box drops below ~25 J/kg and parcels reach the LFC, per run. These thresholds are common forecaster heuristics, not from one paper (unverified as a standard). |
| **HRRR and RRFS references** | Dowell et al. 2022, WAF 37:1371, doi:10.1175/WAF-D-21-0151.1; James et al. 2022, WAF 37:1397, doi:10.1175/WAF-D-21-0130.1; Grim et al. 2024, WAF 39:121, doi:10.1175/WAF-D-23-0112.1 (RRFS vs HRRR convective systems) | Model descriptions and verification. | – | Cite these in the report. Grim et al. compare RRFS prototype and HRRR convective timing and coverage. |

Nothing makes our version unnecessary. No free tool gives "first storm time in this box, per run, with trend across runs" as a number or a feed item.

## 2. Data sources

**Major change confirmed:** RRFS v1 and REFS v1 became operational on **3 Nov 2026** and **retired NAM (including the 3 km NAM nest), HREF, SREF and HiresW** (SCN 26-48 updated 15 Oct 2026, https://www.weather.gov/media/notification/pdf_2026/scn26-048_Updated_RRFS_and_REFS_Implementation.aaf.pdf ✅ 200). Evidence on 2026-12-11: NOMADS `/com/href/prod/` and `/com/nam/prod/` return 404; `/com/rrfs/prod/` and `/com/refs/prod/` return 200; the `noaa-nam-pds` bucket's last `nam.` folder is `nam.20261103`. **HRRR is not retired**: the SCN lists only NAM, HREF, SREF and HiresW, `/com/hrrr/prod/` is live, and REFS uses two HRRR members (current and 6-h-old cycles).

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| HRRR (AWS) | `s3://noaa-hrrr-bdp-pds/hrrr.YYYYMMDD/conus/hrrr.tHHz.wrfsfcfFF.grib2` (+ `.idx`); 15-min `wrfsubhfFF` | GRIB2 + idx | hourly; f18 every hour, f48 at 00/06/12/18Z | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD "open to the public and can be used as desired" | No | None | – | ✅ listed; archive from 2014-07-30 |
| HRRR (NOMADS) | https://nomads.ncep.noaa.gov/pub/data/nccf/com/hrrr/prod/ ; grib filter https://nomads.ncep.noaa.gov/gribfilter.php?ds=hrrr_2d | GRIB2 / filtered subset | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public | No | NOMADS throttles heavy users (commonly cited ~120 hits/min; unverified) | – | ✅ 200 |
| **RRFS v1 deterministic** (AWS) | `s3://noaa-rrfs-ops-pds/rrfs.YYYYMMDD/HH/rrfs.tHHz.2dfld.3km.fFFF.conus.grib2` (+ `.idx`); sub-hourly `...2dfld.3km.subh.fFFF.conus.grib2`; pressure levels `prslev` | GRIB2 + idx | hourly; f18 hourly, f84 at 00/06/12/18Z | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | None | – | ✅ listed; bucket from 2026-08-12 (parallel) |
| RRFS v1 (NOMADS) | https://nomads.ncep.noaa.gov/pub/data/nccf/com/rrfs/prod/ ; filter https://nomads.ncep.noaa.gov/gribfilter.php?ds=rrfs_conus | GRIB2 | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public | No | as above | – | ✅ 200 |
| RRFS ensemble members | `s3://noaa-rrfs-ops-pds/rrfsens.YYYYMMDD/HH/m00#/rrfs.tHHz.m00#.2dfldnomads.3km.fFFF.conus.grib2` | GRIB2 | 00/06/12/18Z to 60 h, 5 members | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | – | – | ✅ prefix listed |
| **REFS v1** (replaces HREF) | `s3://noaa-rrfs-ops-pds/refs.YYYYMMDD/HH/ensprod/refs.tHHz.{prob,pmmn,lpmm,avrg,sprd,eas,...}.fFF.conus.grib2` | GRIB2 | 00/06/12/18Z to 60 h | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | – | – | ✅ listed |
| NAM 3 km nest (**archive only**) | `s3://noaa-nam-pds/nam.YYYYMMDD/nam.tHHz.conusnest.hiresfFF.tm00.grib2` | GRIB2 + idx | ended 2026-11-03 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | – | – | ✅ (2021-09-16 → 2026-11-03) |
| RRFS retrospectives | `s3://noaa-rrfs-pds/retro_output_final/{spring,summer,winter}/` | GRIB2 | fixed | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | – | – | ✅ listed (the old prototype feed stopped 2026-08-12) |
| RAP (for cap/CIN analyses like SPC mesoanalysis) | `s3://noaa-rap-pds/rap.YYYYMMDD/rap.tHHz.awp130pgrbfFF.grib2` | GRIB2 + idx | hourly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | – | – | ✅ |
| WoFS | https://cbwofs.nssl.noaa.gov/ | Web images | 15–30 min (unverified) | ⚠️ only when the daily domain covers the target | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | Not stated | No | – | – | ✅ 200, no data access |
| MRMS (observed CI for verification) | `s3://noaa-mrms-pds/CONUS/Reflectivity_-10C_00.50/` | GRIB2.gz | 2 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NODD open | No | – | – | ✅ |

### Fields to pull (confirmed in the `.idx` files of 2026-12-10 18Z f03)
- **HRRR `wrfsfc`**: `REFC:entire atmosphere`, `REFD:1000 m above ground`, **`REFD:263 K level`** (−10 °C; the Kain CI definition), `REFD:263 K level:2-3 hour max`, `MXUPHL:5000-2000 m above ground` (hourly max), `MXUPHL:3000-0` and `2000-0`, `MAXUVV:100-1000 mb`, `LTNG:entire atmosphere`, `RETOP`, `CAPE/CIN:surface`, `CAPE/CIN:90-0 mb` (ML-ish), `CAPE/CIN:180-0 mb`, `CAPE/CIN:255-0 mb` (MU), `HGT:level of free convection`, `PLPL:255-0 mb` (most-unstable parcel lifted level), `HGT:cloud base`.
- **HRRR `wrfsubh`**: `REFC` and `UPHL:5000-2000 m` every 15 min, for finer timing.
- **RRFS `2dfld`**: `REFC`, `REFD:263 K level`, `REFD:1000 m`, `MXUPHL:5000-2000` and `3000-0`, `MAXUVV`, `LTNG`, `CAPE/CIN` (surface, 90-0, 180-0, 255-0 mb). I saw no `HGT:level of free convection` record in RRFS 2dfld (only LFC-referenced `UESH/VESH`). Compute LFC from `prslev` if needed.
- Byte-range access: read the `.idx`, then make an HTTP `Range:` request for only the needed records. **Herbie** does this automatically.

### Library
- **Herbie** (`herbie-data` 2026.11.0, MIT): has templates `hrrr`, `rrfs` (points at `noaa-rrfs-ops-pds` and `nomads .../rrfs/prod`, with `product="2dfld"/"subh"/"prslev"` and `member=` for ensemble), `refs`, `nam`, and `href` (HREF now dead). Example: `Herbie("2026-12-10 18:00", model="rrfs", product="2dfld", fxx=3).xarray(r":REFD:263 K level:")`. Docs https://herbie.readthedocs.io/ ✅ 200.
- `cfgrib` 0.9.15.1 / `eccodes`, `xarray` 2026.12.0, `metpy` 1.7.1 (BSD-3) for derived parcels and LFC if needed.

## 3. Gaps and blockers
- **HREF and NAM 3 km are gone (3 Nov 2026).** *Workaround:* use REFS and the RRFS members, plus HRRR. NAM nest stays usable only for backtests before Nov 2026.
- **No REFS/RRFS history before 12 Aug 2026**, so backtests on 2021–2025 chase days can only use HRRR (2014+) and the NAM nest (2021-09 → 2026-11). RRFS retro runs exist but only for fixed retrospective periods (contents unverified).
- **WoFS has no public data.** *Workaround:* link the viewer from the Dashboard; don't compute timing from it.
- **Ensemble timing from REFS products**: REFS `prob` files give neighborhood probabilities. Per-member "first time ≥40 dBZ" needs the member files (`rrfsens/m00#`), which are big (full 3 km 2D grids). Byte-range only `REFC`/`REFD:263 K`. That is ~1–3 MB per field per hour per member, ~5 members × 60 h on 4 cycles per day: fine on the PC.
- **Spurious early convection**: CAMs often pop isolated cells from noise. Require a minimum object size (e.g. ≥4 contiguous 3 km pixels ≥40 dBZ) and persistence (≥2 consecutive outputs) before declaring CI (Burghardt et al. 2014 used object criteria). These exact numbers are a starting guess, unverified.
- The iPad does nothing heavy: the engine produces a PNG and JSON, and the Dashboard shows them (spec 11), over hotspot Wi-Fi.

## 4. Recommendation
- **Models per run** (target box, e.g. 100 × 100 km around the chosen target):
  - HRRR every hour (f00–f18, plus f48 at synoptic cycles). Read `wrfsubh` 15-min `REFC` for timing.
  - RRFS deterministic every hour (f00–f18 / f84). Read `2dfld.subh` if available for the hour.
  - RRFS ensemble members m001–m005 plus REFS `prob` at 00/06/12/18Z.
  - NAM nest: only in backtests before 2026-11-03.
- **CI metrics per run** (two definitions, both reported):
  1. **Spec metric**: first valid time with `REFC ≥ 40 dBZ` over a ≥4-pixel object inside the box.
  2. **Kain et al. 2013 metric**: first `REFD:263 K level ≥ 35 dBZ`. This matches the MRMS `Reflectivity_-10C` truth used in spec 14.
  3. First `MXUPHL 2–5 km ≥ 75 m²/s²` (a common CAM supercell proxy; tune) inside the box.
  4. **Cap check**: time when box-mean `CIN:90-0 mb` (ML-ish) rises above −25 J/kg and `CAPE:90-0 mb > 500 J/kg`. Show it as a shaded "cap breaking" bar under the timeline.
- **Trend**: store per-run results in a small SQLite or JSON history keyed by run time. Summary line: "Models start storms 21–23Z, HRRR trending later by ~1 h over the last 4 runs".
- **Outputs**: a `matplotlib` timeline PNG (runs on the y axis, valid time on the x axis, markers for each metric) plus `initiation_timing.json` (schema: target, generated_at, per-model list of {run, ci_time_40dbz, ci_time_kain, uh_time, cap_break_time}, summary string). The engine publishes both for spec 11.
- **Verification** (optional, links to spec 14): compare against MRMS first ≥35 dBZ at −10 °C in the same box.
- **Access**: Herbie with `priority=["aws","nomads"]`. Use AWS by default (no throttling, NODD open). Use NOMADS only if AWS lags.
- **Skip**: HREF and NAM (retired), WoFS data (none public), the NOMADS grib filter (Herbie byte-ranges are enough).

## 5. Decisions that change the plan
- **The spec's model list is out of date.** NAM 3 km and HREF were retired on 3 Nov 2026 by RRFS v1 and REFS v1. Replace "NAM 3 km, HREF/REFS" with "**RRFS deterministic, RRFS members, REFS (which includes 2 HRRR members), HRRR**". HRRR is still operational.
- **Add the −10 °C reflectivity (≥35 dBZ) CI definition** next to REFC ≥40 dBZ, so model timing can be checked against the spec 14 detector and MRMS.
- **WoFS is view-only**: show it as a link or image in the Dashboard. Don't include it in the computed timeline.
- **Backtests before Aug 2026 can only use HRRR and the NAM nest.**

## 6. Open questions for the owner
- What target box size does he want by default (50, 100 or 150 km), and should the box follow his GPS or a target he sets on the map?
- Which UH threshold reads as "real storm" to him? Start at 75 m²/s² for 2–5 km and let him tune it in settings.
