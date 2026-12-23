# 15 — Initiation timing (side project, PC)

**Goal:** on a chase day, compare when each model starts storms over the target, so the owner knows the likely window and
how much the models disagree.

**Owns:** `research/initiation-timing/`.

## Approach
- Models: HRRR, RRFS, NAM 3 km, and ensembles where free (HREF/REFS); Warn-on-Forecast when it covers the area.
- For a target box: time of first simulated reflectivity ≥ 40 dBZ and first updraft helicity above a threshold per run;
  how that time moved across recent runs (trend).
- Output: a simple timeline chart and a one-line summary ("Models start storms 21–23Z, trending later"), saved as an
  image and a small JSON the Dashboard (spec 11) can show via the engine feed.
- Run on demand for a target, or every hour on chase days.

## Done when
Runs for a target and day, produces the chart and JSON.

## Status
**Built** (2026-12-23) in `research/initiation-timing/`. `python run.py now --target "Norfolk, NE"` makes the timeline picture,
the JSON and the Dashboard feed; `watch` repeats it hourly; `day` replays a past day.

Changed from the approach above, following the research:
- NAM 3 km and HREF were retired on November 3, 2026. It uses HRRR, RRFS, the RRFS members and REFS. NAM was only used in the test.
- Only the newest four HRRR runs set the time, because RRFS has no past summers to test on.
- Added the -10 C storm definition and a cap check. Warn-on-Forecast has no public data, so it's a link.
- The summary says which way the runs moved, not that they're "trending".

Tested on 58 past days (20 tuning, 28 held back, 10 for RRFS). On the 28 held-back days (8 with storms) it beat the usual time of
day, and tied with just reading the newest HRRR. Numbers and limits are in the folder's README.

Not done: tried on Windows, on an iPad, or on a live chase day; rotation times checked against real storms.
