# Chase media tools (Windows PC)

Tools that save you from scrubbing through hours of footage by hand. Each one works by **dragging files onto
a `.bat` file** in this folder, by **double-clicking** it (a file chooser opens), or with **one command**.

| Double-click / drag onto | What it does | What you get |
|---|---|---|
| `Find Lightning Flashes.bat` | Finds sudden brightness jumps (lightning) in videos, skips passing-car lights | Timecode list (CSV + text), top 10 brightest, contact sheet, full-size stills, Premiere markers, direction of each flash in 360 video |
| `Find Sprites.bat` | Finds brief red flashes above distant storms in night video | Timecodes, full frames, zoomed crops, contact sheet, Premiere markers |
| `Find Audio Events.bat` | Finds thunder, hail hitting the truck, and loud moments | Timecode list, Premiere markers (as ranges) |
| `Sync Marks To Video.bat` | Turns each MARK from the app into a timecode in the right clip | Table of mark → clip + timecode, Premiere markers per clip |
| `Geotag Photos.bat` | Puts GPS from the chase track onto Sony a57 photos | XMP sidecars Lightroom reads on import (or GPS inside JPEGs) |
| `Build Case Kit.bat` | Downloads radar, soundings and storm reports for a chase day | One dated folder for GR2Analyst / SHARPpy / BUFKIT study |
| `Camera Clock Offset.bat` | Works out how far off a camera's clock is | The number to put in `settings.toml` |
| [`wrapped\Make Chase Wrapped.bat`](wrapped/README.md) | Turns a chase (or the season) into an Instagram post | Slides, caption, optional vertical video |
| [`hud\Make HUD Overlay.bat`](hud/README.md) | Speed, place, warnings and weather as a see-through video | An overlay for each clip, to stack in Premiere |

Results go in a new folder **next to the file you dropped** (for example `clip_flashes\`), and that folder opens
when the tool finishes.

---

## Setup (once)

### Step 1: install Python

1. Press the Windows key, type **cmd**, press Enter. A black Command Prompt window opens.
2. Type this and press Enter:
   ```
   winget install -e --id Python.Python.3.12
   ```
   (Or download Python 3.11 or newer from python.org and tick **"Add python.exe to PATH"** in the installer.)
3. Close the Command Prompt window.

### Step 2: get this folder onto the PC

Either clone the repository with GitHub Desktop, or on GitHub click **Code → Download ZIP**, unzip it, and
open the `tools\media` folder. Put it somewhere simple, like `C:\ChaseTools\media`.

### Step 3: install ffmpeg and exiftool

Open a new Command Prompt and type these two lines (press Enter after each):
```
winget install -e --id Gyan.FFmpeg
winget install -e --id OliverBetz.ExifTool
```
Close the window afterwards (new programs only show up in new windows).

*No winget, or it fails?* Do it by hand instead:
- **ffmpeg**: download a "release essentials" build from gyan.dev/ffmpeg/builds, unzip it, and copy
  `ffmpeg.exe` and `ffprobe.exe` from its `bin` folder into a new folder `tools\media\bin\`.
- **exiftool**: download the Windows executable from exiftool.org, unzip it, put `exiftool(-k).exe` **and** the
  `exiftool_files` folder into `tools\media\bin\`, then rename `exiftool(-k).exe` to `exiftool.exe`.

### Step 4: run setup

Double-click **`setup.bat`** in this folder. It makes a private Python environment (`.venv`), installs the
Python packages, creates your `settings.toml`, and checks that ffmpeg and exiftool are found. If something is
missing it says what, and can install it with winget for you. Run it again any time; it's safe.

When it says **"All set."** you're ready.

---

## Using the tools

### Lightning flash finder

Drag one or more videos (MP4/MOV, Insta360 exports, raw `.insv`) or a whole folder onto
**`Find Lightning Flashes.bat`**.

In `<clip>_flashes\` you get:
- `flashes.txt`: the **top 10 brightest** flashes and every flash in order, as `HH:MM:SS:FF` timecodes.
- `flashes.csv`: the same for Excel, with brightness, how long it lasted, where in the frame, direction (360),
  and anything that was skipped as car lights and why.
- `contact_sheet.jpg`: the best frames on one sheet.
- `stills\`: full-resolution stills of each flash (brightest first, 40 by default).
- `<clip>_flash_markers.xml`: Premiere markers (see "Premiere markers" below).

**360 video (Insta360 X5):** for equirectangular exports (2:1 frames) each flash gets a direction relative to the
camera's front: `front`, `front-right`, `right`, ... plus degrees (0 = front, +90 = right, −90 = left, 180 = back).
In Insta360 Studio or the Premiere reframe effect, point the view that way. If you exported with direction lock or
"FlowState", "front" is the direction the shot was locked to. For raw `.insv` files the tool tells you which
lens (left or right half of the dual-fisheye image) saw the flash. Exports are better: faster to scan, and give a
real direction.

**Headlights:** a flash that fades in slowly, stays bright longer than 1.5 s, or only lights a small patch low in
the frame is listed as "likely car" and left out of the top 10 and the markers. Change this in `settings.toml`
(`max_flash_seconds`, `keep_cars`).

**Sensitivity:** `low`, `normal` (default) or `high` in `settings.toml`, or for one run:
`chasemedia.bat flashes clip.mp4 --sensitivity high`. High finds fainter, distant flashes, but also more false ones
(the brightness wobbles from compression or auto-exposure).

### Sprite frame finder

Drag night videos (camera pointed above distant storms) onto **`Find Sprites.bat`**. Sprites last one or two
frames, so check every candidate frame by frame. Results in `<clip>_sprites\`: `sprites.txt`, `sprites.csv`,
`stills\` (full frames), `crops\` (zoomed on the red spot), `contact_sheet.jpg`, Premiere markers.

It looks for small patches that suddenly turn **redder** (red rises more than green). Lightning lights things up
white, so it doesn't count. Red lights that stay on too long or keep blinking in the same spot (towers, tail lights)
are listed as skipped. Bright parts of the frame (not night sky) are ignored. If the storm itself fills the lower
part of the frame, set `top_fraction = 0.6` in `settings.toml` to search only the top 60%.

### Audio events

Drag videos or sound recordings (WAV, M4A, MP3...) onto **`Find Audio Events.bat`**. You get `audio_events.txt`
/ `.csv` and Premiere markers that span each event:
- **Thunder**: a low rumble well above the background. Long rumbles are marked "thunder (or wind)", since strong
  wind on the microphone looks similar.
- **Hail**: lots of sharp hits a second (hail on the roof or windshield) for at least 2 seconds.
- **Loud**: anything else much louder than the last 30 seconds (shouting, horn, a close strike).

Thresholds are in the `[audio]` section of `settings.toml`.

### Mark sync

When you press MARK in the app, it saves the time (and place). After the chase, export the marks from the Chase
tab, then drag **the mark export and the video clips (or the folder of clips) onto `Sync Marks To Video.bat` at the
same time**.

In `marks_synced\` (next to the mark export) you get:
- `marks_synced.txt` / `.csv`: each mark with the clip it's in and the timecode in that clip. If two cameras were
  rolling, the mark shows up once per clip. Marks with no footage are listed too.
- `clips.csv`: each clip's start and end time, and how the start time was found. **Check these look right.**
- `premiere\<clip>_marks.xml`: Premiere markers for each clip that has marks.

Each camera's clock is handled by its section in `settings.toml`:
- iPhone clips record their start time with the time zone, so they just work.
- Insta360 and other cameras: if every mark lands a few seconds early or late in that camera's clips, set its
  `offset_seconds` (see "Camera clocks" below).
- If a camera stores local time instead of UTC (marks off by exactly 5 or 6 hours), set its `clock = "local"`.

If a clip's start time can't be trusted (some exports reset it), give start times by hand in a CSV with columns
`file,start` (for example `VID_0001.mp4,2025-05-20 18:22:11`) and run
`chasemedia.bat marksync marks.json D:\Chase\clips --starts starts.csv`.

### Geotag photos (Sony a57)

Drag **the photos (or their folder) and the `.gpx` track from the app's chase export onto `Geotag Photos.bat`
together.**

- Raw `.ARW` files get an **XMP sidecar** next to them (`DSC01234.ARW` → `DSC01234.xmp`) with the GPS position.
  Lightroom reads it when you import. Already imported? Select the photos in Lightroom, then
  **Metadata → Read Metadata from Files**.
- JPEGs get the GPS written inside the file (exiftool keeps a `_original` backup; turn off with
  `keep_backups = false`).
- Photos that already have GPS are left alone (add `--overwrite` to redo them).
- Photos taken more than 30 minutes from any track point, or 5 minutes before/after the track, are left alone.
- `geotag_report.csv` in the photo folder lists every photo, the time used and where it was placed.

The a57 has no GPS and its clock drifts. Set its offset once (see below), and if you change the camera's clock for
daylight saving, remember its `clock = "local"` time is read in your `timezone`. Try a run first with
`chasemedia.bat geotag D:\Photos\0520 D:\Chase\0520.gpx --dry-run`.

### Chase-day case kit

Drag the **chase export** (folder or `.gpx`) onto **`Build Case Kit.bat`**. It finds the time window (padded by an
hour each side) and the area, then downloads into `Documents\Chase Case Library\<date>_<radars>\`:

| Folder | What | Open with |
|---|---|---|
| `radar\KOAX\` ... | Level II radar volumes from the 2 nearest radars (within 230 km), every volume over the window | GR2Analyst: File → Open Files, or set it as an archive folder |
| `soundings\observed\` | Weather balloon soundings near the track (12Z, 00Z, and 18Z/06Z specials when they exist) | `.txt` in SHARPpy (or SounderPy), `.csv` in Excel |
| `soundings\model\` | BUFKIT model soundings (RAP and HRRR) for the closest sites, from the 12Z run and the last run before the chase | BUFKIT or SHARPpy |
| `reports\` | SPC storm reports for the day, NWS local storm reports, and the ones within 80 km of your track | Excel / any GIS |
| `track\` | A copy of your chase export | |

Radar is the big part: about **10–15 MB per volume**, so a 6-hour chase with 2 radars is roughly 1–2 GB. See the
size first with `chasemedia.bat casekit D:\Chase\0520 --dry-run`. Skip radar with `--no-radar`; choose how many
radars with `--radars 3`. Running it again skips files already downloaded.

No track? Use a spot and times: `chasemedia.bat casekit --near 41.26,-96.01 --date 2025-05-20 --start 14:00 --end 21:00`.

All sources are free and need no key: NOAA NEXRAD Level II on AWS (the `unidata-nexrad-level2` bucket), the Iowa
Environmental Mesonet (soundings, local storm reports, station lists), the Iowa State BUFKIT archive, and SPC.

---

## Premiere markers

Premiere can't import a list of markers, but it imports **Final Cut Pro XML**, and these tools write that.

1. In Premiere: **File → Import**, pick the `..._markers.xml` file.
2. Premiere adds a sequence named after the clip, with the clip on it. Open the sequence: the markers are on the
   timeline ruler (and on the clip). The **Markers** panel (Window → Markers) lists them with their comments.
3. The clip in the project panel links to your original file, so you can copy the markers' times or cut straight
   from that sequence.

Timecodes in the text files count from the start of the clip (`HH:MM:SS:FF`). iPhone clips also carry a
time-of-day timecode; it's shown as `camera_timecode` in the CSVs, which is what Premiere's source monitor shows
for those clips.

## Camera clocks

Each camera has a section in `settings.toml` with `offset_seconds`: how many seconds to **add** to the camera's
clock to get the true time. A camera 30 seconds fast is `-30`; one 2 minutes slow is `120`.

Easiest way to measure it: at the start of a chase, **film or photograph your phone's clock** (with seconds
showing) with each camera. Then double-click **`Camera Clock Offset.bat`**, type the time the camera recorded (or
drag that photo into the window) and the time on the phone's screen. It prints the offset to paste into
`settings.toml`.

## Settings

`settings.toml` (made by setup from `settings.example.toml`) holds your time zone, camera clocks, and each tool's
options, with a note on each. Anything you leave out uses the default, and a mistake in the file only resets that
one setting to its default (with a warning), so the tools keep working.

## Command line

Every tool also runs as one command from a Command Prompt in this folder:
```
chasemedia.bat flashes "D:\Chase\2025-05-20\VID_0001.mp4"
chasemedia.bat sprites D:\Chase\night --sensitivity high
chasemedia.bat audio clip.mp4 --out D:\Results
chasemedia.bat marksync D:\Chase\0520\marks.json D:\Chase\0520\clips
chasemedia.bat geotag D:\Photos\0520 D:\Chase\0520\track.gpx --offset -30
chasemedia.bat casekit D:\Chase\0520 --dry-run
chasemedia.bat check
chasemedia.bat flashes --help
```

## What the tools read from the app's chase export

Drop the chase's `.json` file, its `.gpx`, or the whole export folder. The app puts the same chase in several files, so the tools
read just one of them (the `.json` if it's there). Use one chase at a time: files from two different chases, or a season file, stop
with a message saying so.

Files from somewhere else work too, and are added together:
- **GPX**: track points (`trkpt`) are the track; waypoints (`wpt`) are marks (name/desc become the note,
  `type` the label).
- **JSON**: `{"marks": [...], "track": [...]}` or just a list of marks. Each mark needs a time and may have
  `lat`, `lon`, `heading`, `label`, `note`. Times are ISO 8601 (`2025-05-20T23:22:11Z` or with an offset);
  times without a zone are read in your `timezone`.
- **CSV**: a header row with a `time` column and any of `lat, lon, heading, label, note`. A CSV whose name contains
  "track" or "gps" is read as track points.
- **A folder**: any of the above inside it.

Several spellings work for each field (`timestamp`, `latitude`, `lng`, `notes`, ...).

## Tests

The tests make their own short sample clips (a few seconds of generated video and sound with known flashes,
a sprite, headlights, thunder, hail) and check the tools find them. From this folder:
```
.venv\Scripts\python -m pytest
```
Tests that need exiftool are skipped if it isn't installed. The case-kit tests use a fake internet connection;
set `CHASEMEDIA_NETWORK_TESTS=1` to also check the real radar archive.

## Troubleshooting

- **"Could not find ffmpeg / exiftool"**: run `setup.bat` again; it tells you what's missing. After installing
  something with winget, close and reopen the window.
- **Scanning is slow**: long 5.7K/8K 360 files take a while to decode. Scanning an Insta360 *export* is faster
  than the raw `.insv`. You can try `hwaccel = "auto"` in `settings.toml` to use the graphics card.
- **Too many / too few flashes**: change `sensitivity`. Very distant flashes that barely change the picture are
  hard to separate from compression flicker.
- **Marks are all off by the same amount**: that camera's clock offset; see "Camera clocks".
- **Marks are off by 5 or 6 hours**: that camera's `clock` should be `"local"` (or `"utc"`).
- **A drag-and-drop does nothing**: paths with `&` or `%` in them confuse Windows batch files; rename the folder or
  use the command line.
