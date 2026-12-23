# HUD overlay (Windows PC)

Makes a see-through video of your speed, heading, nearest town, warnings and weather, timed to one of your clips. Put it on the track
above the clip in Premiere.

![Sample overlay](../wrapped/sample/previews/hud.jpg)

*Sample data on a made-up picture, not a real chase.*

## Once, before the first time

Do the setup in the [media tools README](../README.md) (Python, ffmpeg, then double-click `setup.bat` in the `media` folder).

## Make an overlay

1. In the app, tap **Chase** (tab bar), open **Log & season**, tap the chase, scroll to **Export** near the bottom and tap
   **Prepare Export this chase**, then **Share Export this chase** or **Save to a folder…**. Get the `chase-....json` file onto the PC
   (iCloud Drive or email both work).
2. Select the `.json` file and one or more clips together, and drag them onto **`Make HUD Overlay.bat`** in this folder.
   (Or double-click it and choose the files.)
3. Next to each clip you get:
   - `<clip>_hud_preview.jpg`: the overlay on a frame from the middle of the clip. **Look at this first** and check the time.
   - `<clip>_hud.mov`: the overlay (ProRes 4444 with transparency), the same size, length and frame rate as the clip.
4. In Premiere, import `<clip>_hud.mov` and put it on the track above the clip, starting at the same point.

**If the edges look dark or the panel has a halo in Premiere:** right-click the overlay in the Project panel, choose
**Modify › Interpret Footage**, and under Alpha Channel make sure it isn't set to ignore alpha or to premultiplied (it's "straight").

The files are big, roughly 0.5 GB for each minute at 1080p and 30 frames a second, and several times that in 4K. Delete them when the edit is done.

## What it shows

- **Time and date** where you were chasing.
- **Nearest town**, like "3 mi N of Spiritwood Lake, ND". Hidden within 5 miles of where the chase started or ended.
- **Speed and heading** from the GPS. While you're stopped, the arrow keeps the last heading.
- **Warnings you were inside** at that moment, with when they end.
- **Temperature, dewpoint and pressure** from your last Kestrel reading in the app, with how long ago you took it. It goes away after 30 minutes,
  and never shows a reading before you took it. The app doesn't record the iPhone's own barometer, so pressure is from the Kestrel too.
- **"No GPS"** when the phone had no position for more than about a minute and a half, instead of old numbers.

It sits in one corner, so the radar overlay can have another. Your speed is on screen: use `--no-speed` for a video where you don't want that.

## If the time is wrong

The clip's start comes from the time saved in the file, the same way as `Sync Marks To Video.bat`. If a camera's clock is off, set its
`offset_seconds` in `settings.toml` (see "Camera clocks" in the media tools README), and it's right for every tool. For one clip, use
`--offset` or `--start` below. A clip that was edited or re-exported often has the wrong time.

## Extra choices

Open the `media` folder, type `cmd` in the address bar and press Enter. Then, for example:

```
set PYTHONPATH=.
.venv\Scripts\python -m hud C:\Chases\chase.json C:\Chases\clip.mp4 --corner top-right
```

| Add this | To |
|---|---|
| `--corner top-left` | move it (`bottom-left`, `bottom-right`, `top-left`, `top-right`) |
| `--preview` | make only the preview picture |
| `--offset -12` | shift the clip's start by seconds |
| `--start "2026-06-09 18:40:00"` | say exactly when the clip starts (your local time) |
| `--no-speed`, `--no-place` | leave out speed and heading, or the town |
| `--hide-ends 10` | hide the town within 10 miles of the start and end |
| `--png` | make numbered PNG pictures instead of a `.mov` |
| `--start ... --duration 60 --size 3840x2160 --fps 29.97` | make one without a clip |

For 360 video it makes a normal 1920 x 1080 overlay, to use on top of the reframed clip.
