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
Not started.
