# Research — 19 Later / parked

> Spec: `docs/specs/19-later.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Covers the three parked projects with external dependencies: **hail impact counter**, **GR2Analyst placefiles** and
the **SDR scanner + transcription**. The other parked ideas (OBD2, mesonet logging, dashcam etc.) were not researched;
start a research pass when the owner picks one.

## 1. Already exists

### Hail impact counter

| Name | Link | What it does | License | What to learn |
|---|---|---|---|---|
| Swiss automatic hail sensor network (Mobiliar Lab / MeteoSwiss), Kopp et al. 2023, *AMT* 16, 3487 | https://amt.copernicus.org/articles/16/3487/2023/ ✅ 200; https://www.mobiliarlab.unibe.ch/research/applied_research_on_hail_and_wind_gusts/the_swiss_hail_network/index_eng.html (via search) | 80 sensors, each a **50 cm Makrolon (polycarbonate) disc with piezoelectric elements** that records every impact's time and **kinetic energy**. Lab-calibrated by the maker, field-checked with dropped known masses. Compared with hailpads: same hail sizes. | paper CC BY 4.0 | **The design to copy:** piezo under a rigid plate, per-impact peak → energy via a drop calibration (E = m·g·h), energy → diameter. Our hood/roof version has to cope with vehicle vibration and rain. |
| Vaisala WXT530 "RAINCAP" | https://vaisala.com/en/vaisala-raincapr-technology (via search) | Commercial piezo precipitation sensor that tells hail from rain by the acoustic signature. Reports hail hits/cm², duration, intensity (60 cm² area) | commercial | Proves that hit counting + rain/hail separation by impulse shape works on a small sensor. |
| Acoustic precipitation-type ML (UVM thesis, "acoustic disdrometry") | https://scholarworks.uvm.edu/… (via search; not opened) | Low-cost microphone + ML to classify precipitation type | thesis | Feature ideas (spectral centroid, onset strength) for a microphone version (unverified). |
| CoCoRaHS hail pads | https://www.cocorahs.org/ ✅ | Foam hail pads read by volunteers | – | Cheap ground truth for calibrating stone size. |
| Open-source DIY hail counter | – | **None found** in two searches | – | We would be first. Keep it a weekend project. |

### GR2Analyst placefiles

| Name | Link | What it does | License | What to learn |
|---|---|---|---|---|
| GRLevelX placefile spec | https://www.grlevelx.com/manuals/gis/files_places.htm ✅ | The format (below) | – | Single source of truth. |
| IEM placefiles | https://mesonet.agron.iastate.edu/request/grx/ ✅ | LSRs, storm attributes (`l3attr.txt`), RWIS, ASOS, webcams, watches by county, TIME…MOT…LOC, road conditions, range-ring generator | IEM | Copy its layout. Its `l3attr.txt` header: `Refresh: 3`, `Threshold: 45`, `Title: …`, `IconFile:`, `Font:`, then `Object:` / `Icon:` / `Line:` / `END:` blocks. |
| SpotterNetwork positions placefile | https://www.spotternetwork.org/feeds/gr.txt ✅ | Live chaser positions | SN terms | Shows `Refresh: 1`, `Title:`, `IconFile: n, w, h, hotX, hotY, "url"`, `Object: lat,lon` … `Icon: 0,0,angle,file,icon,"hover\nlines"` … `End:`. |
| PlacefileNation | https://www.placefilenation.com/ ✅ | Directory of public placefiles | – | Where the owner finds more. |

### SDR scanner

| Name | Link | What it does | License | Notes |
|---|---|---|---|---|
| Trunk Recorder | https://github.com/TrunkRecorder/trunk-recorder (last commit 2026-12-06) | Records every call on P25/SmartNet trunked systems and conventional channels with one or more SDRs, call by call, with talkgroup metadata. Linux (works on Raspberry Pi 4/5 for small systems). | GPL-3.0 | Best fit for "record everything, transcribe, keyword-hit". |
| SDRTrunk | https://github.com/DSheirer/sdrtrunk (last commit 2026-12-10) | Java GUI decoder for P25 Phase 1/2, DMR etc.; Windows/Linux/Mac; streams to Broadcastify/OpenMHz/Rdio Scanner | GPL-3.0 | Easiest on the Windows PC. |
| OP25 (boatbod fork) | https://github.com/boatbod/op25 (last commit 2026-11-30) | P25 Phase 1/2 decoder, Linux; built-in web UI | GPL-3.0 | Lightweight Pi option for one system. |
| Rdio Scanner | https://github.com/chuot/rdio-scanner (last commit 2026-12-01) | Self-hosted web scanner UI. Ingests calls from Trunk Recorder / SDRTrunk / ProScan, plays them in any browser (the iPad's Safari works) | GPL-3.0 | **The iPad side for free:** open its web app over the hotspot / Tailscale. |
| faster-whisper | https://github.com/SYSTRAN/faster-whisper (last commit 2026-11-12) | Fast Whisper inference (CTranslate2) | MIT | Transcription on the PC (GPU) or a Pi 5 (small/base models only, slow). |
| whisper.cpp | https://github.com/ggml-org/whisper.cpp (last commit 2026-12-10) | C/C++ Whisper, runs on CPU / Apple Silicon / iOS | MIT | Could even run on the iPad (spec idea "SDR scanner on the iPad"), but battery heavy. |
| Uniden SDS100 / SDS200 | https://uniden.com/products/sds100 (via search) | Hardware digital scanners with GPS location-based scanning; P25 Phase II (unverified in search) | – | Street price ≈ $550–750 (search, 2026), at the top of the ~$700 budget. No transcription. |
| RTL-SDR Blog V4L / V4Lc | https://www.rtl-sdr.com/buy-rtl-sdr-dvb-t-dongles/ ✅ | Cheap SDR dongle | – | **$37.95** dongle only, **$47.95** with dipole kit (V4L, from the page). A P25 system usually needs 1 dongle for the control channel + 1–2 for voice, depending on the system's frequency spread. |
| Storm Radio's scanner mixer | (in this repo after spec 00) | Plays Broadcastify pages / Premium direct streams with talk-over ducking | own | Already covers listening to existing feeds. See the Broadcastify terms warning below. |

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| MRMS MESH (to compare hail counter) | `https://noaa-mrms-pds.s3.amazonaws.com/CONUS/MESH_00.50/YYYYMMDD/` and `MESH_Max_1440min_00.50/` | GRIB2.gz | 2 min / 30 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA Open Data | no | – | archive | ✅ 200 |
| GRLevelX placefile format | https://www.grlevelx.com/manuals/gis/files_places.htm | text spec | – | n/a | n/a | n/a | n/a | n/a | n/a | – | no | – | – | ✅ 200 |
| IEM placefiles | https://mesonet.agron.iastate.edu/request/grx/ | placefile text | 1–5 min | ✅ | ✅ | ✅ | ✅ | ✅ (+ IA DOT trucks, road cond) | ✅ | IEM | no | – | no | ✅ 200 |
| SpotterNetwork placefile | https://www.spotternetwork.org/feeds/gr.txt | placefile text | 1 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | SN terms (not read) | no | – | no | ✅ 200 |
| Radio systems (RadioReference DB) | https://www.radioreference.com/apps/db/?stid=38 (ND) | web | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | RadioReference terms (page 403 to scripts) | premium for downloads | – | – | ⚠️ 403 to scripts |
| ND SIRN (statewide P25) | https://wiki.radioreference.com/index.php/North_Dakota_Statewide_Interoperable_Radio_Network ; NDIT https://ndit.nd.gov/statewide-interoperable-radio-network-sirn | – | – | ✅ | – | – | – | – | – | – | – | – | – | via search (unverified fetch) |
| Broadcastify terms | https://www.broadcastify.com/terms/ | – | – | – | – | – | – | – | – | see notes: no apps, recording or transcription without a commercial license | – | – | – | ⚠️ 403 to curl, read via WebFetch |

### Placefile format essentials (from the GRLevelX page + live examples)

- **Coordinates are `lat, lon`.** `;` starts a comment. Statements are `Name: args` (colon form) in practice.
- `Title: text`, `Refresh: minutes` or `RefreshSeconds: s`, `Threshold: nm` (hide beyond this zoom range; 999 = always),
  `Color: r g b`.
- `Font: n, pixels, flags, "face"` (flags 1 bold, 2 italic); `Text: lat, lon, fontNumber, "string"[, "hover"]`.
- `IconFile: n, w, h, hotX, hotY, "file-or-url"` (PNG/JPG; black = transparent if there's no alpha);
  `Icon: lat, lon, angle, fileNumber, iconNumber[, "hover"]`.
- `Object: lat, lon` … `End:` groups items positioned in pixel offsets from that point.
- `Line: width, flags[, "hover"]` then `lat, lon` rows, then `End:` (up to 10,000 points).
- `Polygon:` rows `lat, lon[, r, g, b, a]`, then `End:` (repeat the first point to close a ring).
- `Triangles:` and `Image:` blocks exist too.
- When loaded from a URL, GR2Analyst appends `?lat=…&lon=…&version=…` (the radar site's location), so a server can
  return only nearby items.

## 3. Gaps and blockers

- **Hail counter on a moving truck:** engine, road and wind vibration and rain all hit the same sensor. Mitigations:
  - mount the piezo under a small rigid polycarbonate or aluminium plate on a foam isolator (magnet base on the roof);
  - band-pass (hail impulses are short, ~1–5 kHz; rain is weaker); keep a "parked" vs "driving" threshold from GPS
    speed;
  - log raw peaks and classify later.

  Calibration: drop steel balls / ice spheres of known mass from known heights (E = m·g·h) and fit peak voltage → energy.
  Energy → diameter uses a hail terminal-velocity law (e.g. Heymsfield-type v ∝ D^0.8; exact coefficients to pick from
  the literature, unverified here). The ESP32's ADC is fine for counting. For energy, a Pi + USB audio interface /
  ADS1115 is easier. A microphone inside the cab is simpler but can't measure energy, only onset and duration.
- **Placefiles while chasing:** The owner uses the iPad, and GR2Analyst is Windows-only. Placefiles only help at home or
  for a nowcaster partner. The engine already runs on the PC, so serving placefiles costs almost nothing:
  - plain text over HTTP from the engine (e.g. `http://localhost:port/placefiles/bridges.txt`, or a public static file
    from the data factory for static layers);
  - limit to items within ~150 mi of the `lat`/`lon` query parameters.

  RadarScope / RadarOmega on the iPad can't load GR placefiles (RadarOmega supports some placefiles, unverified).
- **SDR: encryption.** North Dakota's SIRN is P25 Phase II with AES-256, and its standard requires law-enforcement
  radios to be encrypted (NDIT SIRN encryption standards, via search). Minnesota's BCA has an encryption FAQ for law
  enforcement (via search). **Expect sheriff/police dispatch in ND (and parts of MN) to be unlistenable on any
  scanner.** Fire/EMS, highway/DOT and some county channels may stay clear. Check RadioReference per county before
  buying.
- **SDR: P25 Phase II** needs TDMA-capable decoding: SDRTrunk, OP25 (boatbod), Trunk Recorder and the Uniden SDS series
  handle it. Cheap analog scanners don't.
- **GPS switching:** Trunk Recorder and SDRTrunk are configured per system, not by location. A small "pick the system
  for my county" script on the Pi/PC driven by GPS (from the engine's chase position) is custom work. The Uniden
  SDS100/200 do this built in.
- **Getting audio to the iPad:** iOS can't host the SDR (no USB SDR drivers in a sideloaded app). Run the SDR on a
  Raspberry Pi 5 in the truck or on the PC, and listen through Rdio Scanner's web app in Safari, or stream into the app.
  Over a phone hotspot both devices can join the same Wi-Fi; Tailscale works if the PC is at home.
- **Broadcastify terms (important):** the current terms say an account "grants a personal, individual right to listen
  to and view content through Broadcastify's own websites and applications". Commercial licensing via bcfy.io is
  required for:
  - "Any programmatic or automated access to Broadcastify feeds, live audio, recorded calls, archives, or metadata";
  - "stream rippers, recorders, ffmpeg or comparable tooling";
  - "Any redistribution, relay, rebroadcast, re-streaming, or embedding";
  - transcription/speech-to-text in model training.

  "A Premium subscription does not grant these rights." **So Whisper transcription of Broadcastify feeds is out, and
  the SDR is the legitimate route.** This also bears on Storm Radio's existing Premium direct-stream player and
  state-page harvesting: flag it, don't change Storm Radio.
- **Update 2026-12-11: the owner reports that Broadcastify told him his use is OK.** So Storm Radio's mixer stays as it is.
  Keep that reply (email or ticket) somewhere safe. Transcribing Broadcastify audio is fine only if what they OK'd covers
  transcription; otherwise use our own SDR audio for that part.

## 4. Recommendation

- **Hail counter (when started):**
  - Hardware: Raspberry Pi Zero 2 W or ESP32-S3 + 35–50 mm piezo disc bonded under a ~20 cm polycarbonate plate,
    foam-isolated, magnet-mounted. Log at ≥ 20 kHz (Pi + USB audio) or count peaks on the ESP32.
  - Output: a CSV of impacts (UTC ms, peak, energy estimate). Join it to the chase log GPS track by time (spec 06
    `ExportKit`).
  - Calibration: drop tests, then CoCoRaHS-style hail pads / measured stones.
  - Comparison: MRMS `MESH_00.50` on AWS.
  - Write it as `research/hail-counter/` (Python) first.
- **Placefiles:** a tiny Python module in the engine (`engine/placefiles/`) that turns our GeoJSON layers (bridges,
  shelters, road surface, local reports, gas) into placefiles. Use `Title`, `Refresh`, `Threshold`, `Color`,
  `IconFile`/`Icon` with hover text, and `Line`/`Polygon` for roads and areas. Honour `lat`/`lon` query parameters. Write
  golden-file tests against IEM / SpotterNetwork examples. No app work.
- **SDR scanner (budget ≤ $700):**
  - **Option A (recommended start, ≈ $200):** Raspberry Pi 5 (8 GB) + 2–3 RTL-SDR Blog V4L ($38 each) + an
    800 MHz/VHF antenna. Run Trunk Recorder for the county's system (or SDRTrunk on the PC), with Rdio Scanner as
    the iPad web player. Run faster-whisper on the PC (GPU) or whisper.cpp on the Pi with a small model. Keyword hits
    go to the engine feed → Feed › Local.
  - **Option B (≈ $550–750):** Uniden SDS100/SDS200 for GPS-switched listening with no programming. No transcription
    unless its audio is fed into a PC.
  - Before buying, check on RadioReference which ND/NE/SD/MN/IA/KS talkgroups along the usual chase areas are **not**
    encrypted.
- **Skip:** trying to run an SDR inside the iOS app. Transcribe Broadcastify audio only if Broadcastify's OK to the owner
  covers transcription (see the update in section 3).

## 5. Decisions that change the plan

- **Broadcastify:** the published terms forbid automated access, recording and relaying without a commercial license,
  even with Premium. **The owner reports Broadcastify OK'd his use (2026-12-11)**, so the existing mixer stays. Whisper
  transcription of Broadcastify feeds needs that OK to cover transcription; otherwise use our own SDR audio.
- **SDR value is limited in North Dakota**: law-enforcement traffic on SIRN is AES-encrypted. Set expectations before
  spending the ~$700 budget.
- **The iPad side of the SDR scanner = Rdio Scanner's web UI** (or a stream into the app), not SDR hardware on the iPad.

## 6. Open questions for the owner

- Which counties/systems would you actually listen to, and are they clear (unencrypted) on RadioReference?
- Hail counter: hood or roof, and is drilling or a magnet mount OK on the Titan?
- Do you (or a nowcaster friend) actually run GR2Analyst at home during chases? If not, placefiles can stay parked.
