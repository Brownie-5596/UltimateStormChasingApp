# Research — 07 Media tools (Windows PC)

> Spec: `docs/specs/07-media-tools.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Answers spec 02's "Must answer" items for media: finding flash frames in video, Insta360 `.insv` handling, importing
markers into Premiere Pro, exiftool geotagging of Sony `.ARW` with a GPX track. It also covers sprite frames, audio
events, mark sync and the chase-day case kit data.

## 1. Already exists

GitHub HTML pages return 403 to scripts through the proxy. READMEs were read via `raw.githubusercontent.com` (✅ 200)
and licenses come from the GitHub API or the LICENSE file.

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| **boltseeker** (Python, `pip install boltseeker`) | https://github.com/yaph/boltseeker (pushed 2026-07) | Consecutive-frame **absolute difference → threshold → dilation → blobs**. Flags a frame if a blob is ≥ min area *and* its mean luminance ≥ threshold. Ignores static lights (house and street lamps). Defaults: diff 25, min blob 500 px, luminance 80, padding 1 | MIT | **Best algorithm to copy** for the "skip static lights / headlights" requirement. Small and readable |
| **lightning-finder** (Python, PyAV, local web UI) | https://github.com/end1989/lightning-finder (pushed 2026-06) | Brightness spike vs a **short rolling baseline** finds every flash, including one-frame flashes, and groups flicker into one event. "Best Shots" subtracts a per-pixel baseline over the flash window and looks for a **thin vertical channel**, so it re-points each flash to the frame where the bolt is strongest. Exports CSV/JSON and lossless PNG at native resolution. Claims 74 real bolts out of 470 flashes on a 15-min 4K clip | MIT | Copy the **rolling-baseline spike detector** and the "rank by channel strength" idea for the top-10 list. It uses PyAV (bundled FFmpeg) |
| **ZapCapture** (Python GUI, OpenCV) | https://github.com/blablabliam/ZapCapture (31★, pushed 2024-10) | Python 3 port of Saulius Lukse's 2015 script (https://lukse.lt/uzrasai/2015-05-lightning-strikes-and-python/ ✅ 200). The author says it detected lightning, **red sprites and ELVES**. Has a dead-zone and timestamp naming | MIT | Proof that plain frame-differencing also catches sprites. GUI not needed |
| **video-lightning-detector (vld)** (Go + ffmpeg) | https://github.com/Krzysztofz01/video-lightning-detector (pushed 2026-12-02) | Per-frame perceived brightness, channel diffs and segmentation diffs between neighbours, auto or manual thresholds, CSV/JSON stats export | **AGPL-3.0** | Reference for features (auto-thresholding). Don't vendor the code (AGPL) |
| phoughton/lightning_detector | https://github.com/phoughton/lightning_detector | Simple threshold detector | MIT | Minor |
| UFOCapture / UFOAnalyzer (SonotaCo) | https://sonotaco.com/e_index.html ✅ 200 | Live-trigger capture software used by sprite/TLE and meteor observers | Proprietary, paid (unverified price) | Shows the field standard for sprites is *live triggered capture*. Our sprite finder works on recorded video instead |
| Lightroom Classic Map module | https://helpx.adobe.com/lightroom-classic/desktop/maps/maps-module.html (search result; helpx returns 403 to scripts) | **Load a GPX tracklog and Auto-Tag photos**, with a "Tracklog Time Offset" slider (hours:minutes) | Adobe | **Already covers geotagging inside Lightroom.** Our tool is still worth it for (a) **seconds-level** camera offset (Lightroom's offset is HH:mm), (b) writing to files/sidecars before import, (c) batch use without Lightroom. Community reports: the offset is lost when a new GPX is loaded, and Lightroom converts GPX times to the PC's time zone |
| editingtools.io Marker Converter | https://en.editingtools.io/marker/ ✅ 200 | Web tool: CSV/XML → "Adobe Premiere > Sequence with Markers (.xml)", imported with File → Import | Free tier, fair use, ≤ 1,200 entries | Confirms the **FCP7-XML-sequence-with-markers** route is how people get markers into Premiere |
| gyroflow / telemetry-parser | https://github.com/AdrianEddy/telemetry-parser · https://github.com/gyroflow/gyroflow | telemetry-parser reads embedded gyro/accel/GPS metadata from GoPro, Sony, **Insta360 (README lists X5)**, DJI and more. **PyPI `telemetry-parser` 0.4.0**. Gyroflow = stabilisation app | telemetry-parser: **MIT OR Apache-2.0**; Gyroflow: GPL-3.0 | Use telemetry-parser if we ever need Insta360 orientation per frame |
| Insta360 SDK (Camera + Media SDK) | https://onlinemanual.insta360.com/developer/en-us/resource/sdk ✅ fetched; apply at https://www.insta360.com/sdk/apply (403 to scripts) | Media SDK does stitching, stabilisation, colour. Windows, Ubuntu 22.04, iOS, Android. **X5 supported.** Apply online, approval by email "within three working days" | Proprietary, application + use agreement (terms not public; unverified) | Optional for raw `.insv` stitching. Exporting equirectangular MP4 from Insta360 Studio by hand is simpler |

## 2. Data sources

These are files and services the tools read. They are nationwide unless noted.

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ExifTool 13.68 (Dec 10 2026) | https://exiftool.org/ · geotag doc https://exiftool.org/geotag.html · sidecars https://exiftool.org/metafiles.html | CLI (Windows `exiftool(-k).exe`) | ~monthly releases | – | – | – | – | – | – | Perl Artistic / GPL (same as Perl) | No | – | ✅ | ✅ WebFetch OK (curl got connection resets through the proxy) |
| ExifTool file support | https://exiftool.org/#supported | – | – | – | – | – | – | – | – | – | – | – | – | ✅: **ARW = R/W** (EXIF/IPTC/XMP/ICC writable), **INSV = read only**, MOV/MP4 = R/W (XMP R/W/C), **XMP sidecar = R/W/C** |
| FFmpeg (Windows builds) | https://www.gyan.dev/ffmpeg/builds/ ✅ 200; docs https://ffmpeg.org/ffmpeg-filters.html ✅ | CLI | – | – | – | – | – | – | – | LGPL/GPL builds | No | – | ✅ | ✅ |
| FCP7 XML (xmeml) reference | https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/FinalCutPro_XML/Elements/Elements.html ✅ 200 | XML spec | Static | – | – | – | – | – | – | Apple doc | No | – | ✅ | ✅ |
| Premiere UXP marker API | https://developer.adobe.com/premiere-pro/uxp/ppro_reference/classes/markers (search result) | JS API | – | – | – | – | – | – | – | Adobe | No | – | ✅ | (unverified fetch) |
| NEXRAD Level II on AWS | **`https://unidata-nexrad-level2.s3.amazonaws.com/`** (list: `?list-type=2&prefix=YYYY/MM/DD/KXXX/`) | Level II archive files | ~5 min per volume | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA Open Data (public) | No | Unsigned S3 | file cache | ✅ 200 for 2025 and 2026 prefixes. **Old `noaa-nexrad-level2` bucket → 403 AccessDenied** |
| SPC storm reports CSV | `https://www.spc.noaa.gov/climo/reports/YYMMDD_rpts_filtered.csv` | CSV | Daily (12Z–12Z) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | file | ✅ 200 (250620 had ND tornadoes) |
| IEM LSR archive | `https://mesonet.agron.iastate.edu/cgi-bin/request/gis/lsr.py?wfo=FGF&sts=2025-06-20T00:00Z&ets=2025-06-21T12:00Z&fmt=csv` (also `state=`) | CSV/SHP/GeoJSON | Near-live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM free; please be gentle | No | none stated | file | ✅ 200 |
| IEM RAOB JSON | `https://mesonet.agron.iastate.edu/json/raob.py?ts=202506210000&station=KBIS` | JSON profile | 00Z/12Z | ✅ (BIS) | ✅ (ABR, UNR) | ✅ (OAX, LBF) | ✅ (MPX, INL) | ⚠️ none in IA (use OAX/DVN) | ✅ (DDC, TOP) | IEM free | No | – | file | ✅ 200 |
| SounderPy 3.3.0 | https://pypi.org/project/sounderpy/ | Python (obs + RAP/HRRR/ERA5 model soundings, plotting) | – | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **MIT** (by Kyle Gillett, UND) | No | – | ❌ (fetches data) | ✅ PyPI JSON |

Notes:
- **Insta360 X5 files** (manual, fetched ✅): in 360 mode the camera writes **one** `VID_YYYYMMDD_HHMMSS_00_NNN.insv`
  "containing data from both lenses", plus an `LRV_…_01/11_…` low-res proxy. Single-lens mode writes MP4
  (`_00_` rear / `_10_` selfie lens). The **file name carries local camera start time to the second**. A Mapillary
  forum post says an X5 `.insv` holds "two separate 180° video streams". → run `ffprobe` on a sample and pick
  streams by index; don't hardcode `0:1` (unverified layout).
- **ExifTool + INSV:** read-only. `-ee` extracts timed GPS/gyro, and big files need `-api largefilesupport=1`
  (ExifTool forum threads via search). It **can't write** timed GPS into INSV.

## 3. Gaps and blockers

- **Premiere has no "import markers from CSV".** Adobe community threads confirm it's export-only, with an open
  feature request. What works:
  1. **FCP7 XML (xmeml) → File ▸ Import** creates a sequence. Sequence `<marker>` elements (children `name`, `in`,
     `out`, optional `comment`, `color`; allowed in `sequence`, `clip`, `clipitem` per Apple's DTD) are honoured.
     Community posts disagree for older versions, and editingtools' converter relies on this route. → **Generate an
     xmeml v4 file with one sequence containing the clip on V1 + sequence markers (and the same markers on the
     clipitem).** Must be tested on the owner's Premiere (§6).
  2. **UXP plugin** (Premiere 25.0+ `Markers.getMarkers()` / `createAddMarkerAction`; `Marker` class since 25.6)
     can add markers from a CSV directly to the active sequence or clip. More work, but the most reliable. Keep as
     plan B. CEP/ExtendScript still exists, but Adobe is moving to UXP (end-of-support date unverified).
  3. EDL import does **not** bring markers (community reports).
- **Raw `.insv`**: no open-source stitcher handles X5 well (PTGui/Hugin threads report failures). For flash
  detection we don't need stitching. Run the detector on **each fisheye stream** (or the LRV proxy for speed, then
  grab full-res frames from the master). Direction from a fisheye: the lens (front/back) plus the angle of the flash
  centroid from the image centre gives a rough azimuth relative to the camera body. Exact world direction needs the
  camera heading: either the truck's GPS course from the chase log (camera usually faces forward) or gyro via
  telemetry-parser. Simplest robust path: the owner exports an **equirectangular MP4** from Insta360 Studio, where
  x-position maps linearly to yaw (`yaw = x/width·360° − 180°`) relative to the reframe's front.
- **Passing-car headlights**: headlights are low in the frame, persistent for many frames and move. Lightning is a
  global or upper-frame jump for 1–10 frames. Use boltseeker's blob test plus an **upper-region mask** (default: top
  70 % of frame) and a max-duration filter (> ~0.7 s of continuous brightness rise = not lightning).
- **Camera clocks**: the Sony a57 has no GPS and no time-zone tag (DateTimeOriginal is local, no offset; Exif
  `OffsetTime` didn't exist in 2012-era Sony EXIF, unverified). iPhone MOV has `com.apple.quicktime.creationdate`
  with a zone offset and a UTC `CreateDate` (well known; verify with exiftool). Insta360 file names are local camera
  time. MP4 `creation_time` from many cameras is local time mislabelled as UTC (unverified for X5). → One offset per
  camera (seconds), plus time zone.
- **Python versions**: RULES says 3.11+. Current wheels: **PyAV 19 needs Python ≥ 3.12**, **librosa 1.0.1 needs
  ≥ 3.12**, Pillow 13 needs ≥ 3.11, OpenCV `opencv-python` 5.1.0.95 (≥ 3.6). → Either target **Python 3.12** for
  tools/media, or pin `av<17` / `librosa<1.0` (exact last 3.11-compatible versions unverified).
- **ExifTool + RAW in place**: writing into ARW is supported, but sidecars are safer and are what Lightroom reads for
  proprietary RAW. Known pitfalls (ExifTool forum via search): `-o %d%f.xmp` **refuses to overwrite an existing
  sidecar**. Lightroom may ignore a sidecar if its timestamp isn't newer than the RAW. For photos already in the
  catalogue, the owner must run **Metadata ▸ Read Metadata from Files**, which overwrites catalogue edits for those
  fields.
- **Sprites**: they're dim, red, last 1–2 frames at 30 fps, and appear **above** distant storm tops, often with no
  bright parent flash visible in frame. Plain global brightness misses them. Use a red-channel difference image
  limited to the sky region above a user-set horizon line, with a small-blob threshold. Expect false positives from
  aircraft and satellites (persistent, moving) → reject blobs that last > 3 frames.

## 4. Recommendation

Layout: `tools/media/<tool>/` with a shared `tools/media/common/` (video IO, time sync, chase-export reader). Each tool
gets a `cli.py`, a `.bat` drag-and-drop wrapper, a README and tests on tiny synthetic clips (generate with
ffmpeg/numpy in the tests, so no big binaries are committed).

1. **Lightning flash finder** (`flashfind`)
   - Decode with **PyAV** (or `ffmpeg -f rawvideo` pipe) at reduced size (e.g. 480 px wide, gray + R channel) for the
     scan. Grab full-res stills afterwards by frame-accurate seek (`ffmpeg -ss <t> -i in -frames:v 1` with
     `-copyts`, or PyAV seek and decode).
   - Signals per frame: mean luma of upper region, and blob-diff score (boltseeker method). Event = luma rise above
     rolling median (window ~2 s) by k·MAD (sensitivity knob) **and** a passing blob. Group frames within 0.5 s into
     one flash. Rank by peak luma rise and a "channel score" (thin bright vertical structure; lightning-finder idea).
   - Outputs: `flashes.csv` (`index, start_tc, peak_tc, end_tc, peak_frame, score, azimuth_deg?`), `flashes.txt`,
     `top10/` full-res PNG/JPEG, `contact_sheet.jpg` (Pillow grid), and **`flashes_premiere.xml`** (xmeml v4).
   - Timecodes in the clip's own frame timebase. Use `ffprobe` `r_frame_rate` and `time_base`, and handle VFR iPhone
     clips by using PTS, not frame index.
   - 360: accept the equirect MP4 (azimuth from x) or raw `.insv` (per-stream scan, lens + angle → rough azimuth).
2. **Sprite finder** (`spritefind`): same decoder. Horizon line from a CLI arg or auto (lowest 30 % masked). Red
   minus green difference vs a 1 s rolling median, blobs 20–5000 px, duration ≤ 3 frames. Outputs like above.
3. **Audio events** (`audioevents`): `ffmpeg -af ebur128=metadata=1` or `astats` → short-term loudness. Thunder =
   loudness jump > N LU over a 5 s baseline lasting > 1 s. Hail on the truck = high-frequency (> 2 kHz) band energy
   bursts with many transients/s (bandpass + onset count). Same CSV + xmeml outputs. Keep librosa optional.
4. **Mark sync** (`marksync`): input = chase JSON (marks in UTC) + video folder + `cameras.toml`
   (`{ name, match glob, clock_offset_s, tz }`). Per clip start time comes from: iPhone →
   `QuickTime:CreationDate` (has zone); Insta360 → file-name timestamp + tz; others → `creation_time` treated as
   camera-local. Duration comes from ffprobe. Output: per clip CSV + xmeml markers + a "marks not in any clip" list.
   **Add an in-app "clock slate"** (spec 06): a screen showing a big UTC clock + QR code of the epoch ms. Film it with
   each camera once per chase, and `marksync --calibrate clip.mp4` decodes the QR with OpenCV `QRCodeDetector` to set
   the offset to ±1 frame.
5. **Geotag a57 photos** (`geotag`): read `DateTimeOriginal` from all `.ARW` with `exiftool -json -n` and apply
   `offset_s` + tz. Interpolate in Python from the chase GPX (gpxpy 1.6.2, Apache-2.0), max gap 1800 s like ExifTool's
   default. Then write **XMP sidecars** with one ExifTool call using an args file per photo:
   `exiftool -@ args.txt` with lines like
   `-XMP-exif:GPSLatitude=…` `-XMP-exif:GPSLongitude=…` `-XMP-exif:GPSAltitude=…` `-overwrite_original` and the
   target `photo.xmp`. If no sidecar exists, create one with `exiftool -tagsfromfile photo.ARW -XMP-exif:all photo.xmp`
   first or write the tags straight to a new `.xmp`. This avoids the `-o`/`-geotag` sidecar quirks.
   - Alternative one-liner documented in the README for power use:
     `exiftool -geotag chase.gpx "-geotime<${DateTimeOriginal}-05:00" -geosync=+12 -ext arw -o %d%f.xmp DIR`
     (creates new sidecars only).
   - Option `--in-file` writes GPS into the ARW itself (`-overwrite_original`, keep a backup).
   - README: "In Lightroom, import after geotagging. For already-imported photos select them → Metadata ▸ Read
     Metadata from Files."
6. **Chase-day case kit** (`casekit`): from the chase JSON, take the time window ± 1 h and the radars within ~230 km
   of the track. Download Level II from **`unidata-nexrad-level2`** with boto3 (`Config(signature_version=UNSIGNED)`)
   or plain HTTPS listing; don't rely on `nexradaws` until it's confirmed to use the new bucket. Also: SPC reports CSV,
   IEM LSR CSV by WFO/state, IEM RAOB JSON (nearest 00Z/12Z), SounderPy model soundings (RAP/HRRR) at marks or the
   target, the track GPX, and a `README.txt` index. Folder `YYYY-MM-DD_<target>/` ready for GR2Analyst (Level II files
   can be opened directly; GR2Analyst is paid software the owner owns, unverified).
- **Libraries:** `av`, `opencv-python`, `numpy`, `Pillow`, `gpxpy`, `pyexiftool` 0.5.6 (or plain subprocess),
  `boto3`, `sounderpy`, `pytest`. Ship `ffmpeg.exe` and `exiftool.exe` paths in a `config.toml`, not in git.
- **Skip:** Insta360 Media SDK (needs approval; Studio export is enough), vld (AGPL), EDL markers.

## 5. Decisions that change the plan

- **Spec 07, tool 1 (Premiere markers):** the import file is an **FCP7 XML (xmeml) sequence with markers, opened via
  File ▸ Import**, not a marker CSV, because Premiere can't import CSV markers. Plan B is a small UXP panel. The first
  build must include a test file the owner opens in his Premiere version.
- **Spec 07, tool 1 (360):** detect on **Insta360 Studio equirect exports** by default; raw `.insv` is best-effort
  (per-lens scan, rough direction) with no stitching.
- **Spec 07, tool 4 (mark sync):** add a **clock-slate screen to the Chase tab** (spec 06) so camera offsets are
  measured, not guessed.
- **Spec 07, tool 6 (case kit):** use the **`unidata-nexrad-level2`** S3 bucket; `noaa-nexrad-level2` now returns
  AccessDenied.
- **RULES (Python 3.11+):** current PyAV and librosa need Python 3.12. Use **3.12 for `tools/media/`** or pin older
  wheels.
- **Spec 07, tool 5:** Lightroom Classic's Map module already auto-tags from GPX (minute-level offset). Our tool is
  still useful but lower priority. Build it after the flash finder and mark sync.

## 6. Open questions for the owner

- Which **Premiere Pro version** do you run (Help ▸ About)? Please open the test XML the build session produces and
  confirm the markers show up.
- For 360 clips, will you **export equirect MP4 from Insta360 Studio** first (recommended), or do you want raw `.insv`
  scanned directly?
- Do you shoot **AVCHD (.MTS) or MP4** video on the a57, and should a57 video be included in mark sync?
- Geotag into **XMP sidecars (recommended)** or write straight into the `.ARW` files?
- Do you already own **GR2Analyst** (for the case kit folders)?
