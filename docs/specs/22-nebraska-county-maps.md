# 22 — Nebraska road surfaces from NDOT county maps

**Goal:** fill in Nebraska's road surfaces from the Nebraska DOT's county maps, so fewer Nebraska roads show as
"unknown". Spec 03 found no public Nebraska surface layer, so Nebraska relies on OpenStreetMap alone.

**Owns:** `data/pipelines/roads/` (a new Nebraska county-map source and its tests). Touch `data/factory/` only if a
shared helper is needed (list it under "Shared files touched"). No app changes are expected. If the road card needs a
new source name, make the smallest change in `Packages/RoadsCore` and list it.

## The source
- NDOT publishes a general highway map for each of Nebraska's 93 counties, free to download:
  https://dot.nebraska.gov/travel/map-library/county/ (for example, Sarpy County is
  https://dot.nebraska.gov/media/cdkpc2fp/cntysarp.pdf).
- Their legend separates road surfaces: **Primitive Road**, **Unimproved Road**, **Gravel or Crushed Rock**,
  **Asphalt / Bituminous Surface** and **Concrete / Brick Surface**. The Sarpy map says corporate limits and state
  highways are as of 2022; the sheet carries 2023.
- The maps say they are for information only and don't decide which roads are public. Label the data that way.
- Cloud sessions can't reach dot.nebraska.gov (the proxy blocks it), but GitHub Actions runners can. Do the
  downloading and testing in the **Data layers** workflow.

## Steps
1. **Proof first, on three counties:** one with lots of gravel and sandhills roads (for example Custer or Cherry), one
   near Omaha (Sarpy) and one in between. Find out whether the PDFs are **vector** (road lines as paths with their own
   colors, widths and dash patterns) or scanned pictures.
   - If vector: read the paths (PyMuPDF `get_drawings()` works), sort them into the five legend classes by their
     style, and check the result against the legend itself.
   - If they're pictures: stop and report. Tracing scanned maps isn't worth it.
2. **Put the lines on the real map.** Line each sheet up with real coordinates: use the latitude and longitude ticks
   on the sheet, or match road intersections to OpenStreetMap or TIGER. Report the typical error in meters; it
   should be well under the spacing between parallel roads.
3. **Feed the existing matching step** (`conflate.py`, which already takes DOT lines with one value each) as a new
   Nebraska source: "NDOT county map (year)".
   - Class mapping: Gravel or Crushed Rock → gravel; Asphalt and Concrete → paved; Unimproved Road and Primitive Road
     → the closest existing classes (dirt, minimum maintenance or 4WD trail). Check NDOT's definitions before you
     choose, and write the choice in the Status section.
   - Priority: the owner's own fixes first, then whichever of the county map and OpenStreetMap is more specific. Where
     they disagree (paved versus gravel), use the county map and lower the confidence.
4. **All 93 counties** in the Nebraska build, downloaded once and kept between monthly runs. Skip a county whose
   download fails, and say which.
5. **Measure** before and after: the share of Nebraska's rural road miles with a known surface, and how often the
   county map and OpenStreetMap agree where both have a value. Put both numbers in the pull request.
6. Publish to the `layers-roads` release through the workflow as usual. The OpenStreetMap download server refused
   repeated downloads on December 12, so don't start more than one full run per day.

## Test steps
Write them per `docs/TEST_STEPS.md`: download the new Nebraska roads file in the app, then look at a few rural roads
that were gray before and check their card says the surface and "NDOT county map".

## Status
**Stopped after the proof (December 13, 2026): the county maps are pictures, not vector.** Following step 1, nothing
was added to the roads pipeline, and Nebraska still relies on OpenStreetMap alone.

What the proof found (run in the Data layers workflow on branch `feat/22-ne-county-maps`, which can reach
dot.nebraska.gov most of the time; one of three runs couldn't connect at all):
- **The list:** the county page loads its list from `https://dot.nebraska.gov/api/Media/GetFilteredMediaGrid?id=9195`
  (JSON with `fileName` and `fileUrl`). It holds **108 sheets for the 93 counties**: big counties are split
  (Cherry in four; Sheridan and Sioux in three; Brown, Custer, Dawes, Garden, Holt, Lincoln, Morrill and Rock in two).
- **Sheets checked:** Sarpy (2023 sheet, corporate limits and state highways as of 2022), Custer North and South (2020 /
  2021) and Hall (2019 / 2019). Each is one 36 × 24 or 40 × 24 inch page made with Acrobat Distiller from a Windows
  print driver.
- **The map itself is a picture.** Everything inside the map frame (roads, section numbers, road names, towns, rivers)
  is about 200 image strips per sheet, at 300 dpi (Sarpy, Custer) or 150 dpi (Hall). Only the legend, the frame and
  the margin text (about 300 words) are vector. A 4-inch square from the middle of Custer South holds just 3 vector
  shapes, the gray background and two frame lines. There's no built-in geo-registration (not a GeoPDF).
- **They aren't scans**, though: the pictures are clean and computer-drawn, with flat colors (gravel is a gray
  double line, asphalt a black-and-white dashed line, state highways red-and-white).

Why stop: reading road classes from these pictures means doing the raster work the spec ruled out, not reading
paths. Each sheet would need lining up from its tick marks, then sampling the colors and dash patterns under every
road, at 150 to 300 dpi where a road line is only 3 to 6 pixels wide.

If this is picked up again, here's the cheapest way: don't trace the lines. Line each sheet up with the four corner
ticks and the one-mile section grid. Then sample the picture along the OpenStreetMap roads the pipeline already has,
and sort what's under them by color and dash pattern using the legend swatches (which are vector, so their exact
colors can be read). That's a new, bigger piece of work, so it should be a spec of its own. NDOT's own GIS
(https://ndotdata.nebraska.gov/) is worth checking first: if it publishes the county-road surface layer these maps
are drawn from, that would be far better than either.
