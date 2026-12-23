# 07 — Media tools (Windows PC)

**Goal:** stop watching hours of footage by hand. The owner shoots Insta360 X5 360° video, iPhone 16 Pro video, and Sony
a57 photos (no built-in GPS), and edits in Premiere Pro and Lightroom.

**Owns:** `tools/media/` except `tools/media/wrapped/` and `tools/media/hud/` (spec 13).

## Tools (Python + ffmpeg/exiftool, each a simple command and a drag-and-drop .bat on Windows)
1. **Lightning flash finder**
   - Scans a video (MP4/MOV; Insta360 exports, and raw .insv if workable) for sudden brightness jumps.
   - Output: a list of timecodes (CSV + a readable text list), the **top 10 brightest flashes**, a contact sheet of the
     best frames, and full-resolution stills of each flash.
   - For 360 video: which direction the flash was in (so reframing is quick).
   - **Premiere markers**: an import file Premiere can read (research the best format, e.g. an XML with markers).
   - Settings for sensitivity; skip headlights/flashes from passing cars where possible.
2. **Sprite frame finder**: night video pointed above distant storms; looks for brief red flashes above the cloud tops;
   outputs timecodes and frames.
3. **Audio events**: thunder, hail hitting the truck, loud moments → timecodes/markers.
4. **Mark sync**: takes the app's mark export (spec 06) and the video files' start times, and turns each mark into a
   timecode in the right clip. Handles camera clocks that are off (one known offset per camera).
5. **Geotag a57 photos**: match each .ARW's capture time to the GPX track from the chase log and write GPS into XMP
   sidecars (or the file) with exiftool, ready for Lightroom import. Camera clock offset setting.
6. **Chase-day case kit**: from a chase export, download the Level II radar data for the nearest radars over the chase
   window (ready for GR2Analyst), soundings and model soundings (SounderPy), SPC storm reports, LSRs and the track,
   into one dated folder. Over time this becomes a personal radar case library for studying.

## Done when
Each tool runs on Windows from a double-click or one command, with a README showing exactly how, and has tests on
small sample clips.

## Status
**Built** in `tools/media/` (wave 0). How to use each tool is in `tools/media/README.md`.
