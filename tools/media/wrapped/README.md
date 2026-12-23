# Chase Wrapped (Windows PC)

Turns one chase into an Instagram post: a set of slides to swipe through, a caption with hashtags and, if you want, a
vertical video. At the end of the year it does the same for the whole season.

![Sample slides](sample/previews/carousel.jpg)

*Everything in this picture is sample data, not a real chase.*

## Once, before the first time

Do the setup in the [media tools README](../README.md) (Python, ffmpeg, then double-click `setup.bat` in the `media`
folder). If you've already used those tools, there's nothing to do.

## Make a post

1. In the app, tap **Chase** (tab bar), open **Log & season**, tap the chase, scroll to **Export** near the bottom and tap
   **Prepare Export this chase**, then **Share Export this chase** or **Save to a folder…**. Get the `chase-....json` file onto the PC
   (iCloud Drive or email both work).
2. Put the photos you want in one folder. They show up in the order they were taken.
3. Select the `.json` file and the photo folder together, and drag them onto **`Make Chase Wrapped.bat`** in this folder.
   (Or double-click it and choose the files.)
4. A folder ending in `_wrapped` opens. In it:
   - `01_cover.jpg`, `02_route.jpg` and so on: the slides, in order, 1080 x 1350.
   - `caption.txt`: the caption. Read it and change what you like before posting.
   - `slides.json`: a description of each slide, handy for Instagram's "alt text".

**With a video too:** drag the same files onto **`Make Chase Wrapped With Video.bat`**. You also get `vertical.mp4`
(1080 x 1920, for Reels and Stories; it has no music, so add that in Instagram). Drag one of your own videos along and it asks whether
to put it at the start or the end. Drag two and the first goes before the slides, the second after.

**Season Wrapped:** in **Log & season**, tap **Season** at the top, then use **Export the season**. Drag `chase-season-<year>.json` onto the same file. Dragging several chase
files together also works.

## The slides

| Slide | What's on it |
|---|---|
| Cover | Your oldest photo (or the map), the title and three big numbers |
| The drive | Your route and the warnings you were in |
| The intercept | A closer map: the storm's track, surveyed tornado path, storm reports, your marks |
| Numbers | Miles, hours, warnings, largest hail, closest approach to a tornado, top gust |
| Timeline | First echo, warnings, reports, your marks, the NWS survey result |
| Photos | One each, up to Instagram's limit of 20 slides in all |

A slide is left out when there's nothing to put on it.

- **NWS surveys take days.** Make the recap again a week later and the EF rating and path are added.
- **First echo** comes from your decision journal: write an entry with the words "first echo" when you see it. Or give the time
  yourself with `--first-echo 16:48`.
- **Closest approach** is how far the truck was from the tornado *at the same moment*. With a survey, the tornado is assumed
  to move along the surveyed path at a steady speed, so it's an estimate. Without one, it's the distance to the reported position.
- **Time inside warnings** counts overlapping warnings once, so it can be less than the total the app shows.

## What stays private

- The first and last 5 miles of every drive are left off the maps, so nobody can see where home is. The app's export file itself
  still has the whole route in it: **don't post or share the export file.**
- The notes you typed on your marks are not shown unless you ask with `--notes`.
- Read every slide before posting. Titles, targets and photo captions are shown as you wrote them.
- When you're online, it asks the National Weather Service and Iowa State University for warnings, reports and surveys in a large
  rectangle around the chase, and the USGS for map pictures of the area. No name or exact position is sent. `--offline` sends nothing.

## Extra choices

Open the `media` folder, type `cmd` in the address bar and press Enter. Then, for example:

```
set PYTHONPATH=.
.venv\Scripts\python -m wrapped C:\Chases\chase-2026-06-09-pingree.json C:\Chases\photos --video --first-echo 16:48
```

| Add this | To |
|---|---|
| `--cover photo.jpg` | choose the cover photo |
| `--whole-photos` | show whole photos with a blurred border instead of cropping |
| `--size 1080x1440` | make the slightly taller 3:4 slides |
| `--intro a.mp4`, `--outro b.mp4` | put your own video first or last |
| `--map topo`, `relief`, `plain` | change the map background |
| `--hide-ends 10` | hide 10 miles around the start and end instead of 5 |
| `--notes` | show your mark notes |
| `--tag ndwx` | put your own hashtag first (Instagram allows 5) |
| `--offline` | download nothing |

## If something goes wrong

- **"No chase export among those files"**: drag the `.json` file, not only the photos.
- **iPhone photos (HEIC) are skipped**: the first run installs what they need, so it has to be online once.
- **Raw photos are skipped**: export them as JPG first.
- **Plain gray maps**: the USGS map server didn't answer. Try again later. Maps it already downloaded are kept.

## Try it with the sample

`sample\chase` and `sample\photos` hold a made-up chase and made-up pictures. Drag both onto the `.bat` file. Every slide says
"SAMPLE DATA". The sample files were written by the app's own export code (`sample/make_sample`).

Sources: National Weather Service (warnings, reports, Damage Assessment Toolkit), Iowa Environmental Mesonet, USGS The National Map,
U.S. Census Bureau (borders, towns). Font: Barlow Condensed (`fonts/OFL.txt`).
