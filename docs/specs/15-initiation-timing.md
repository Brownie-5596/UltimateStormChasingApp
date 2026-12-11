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
_Not started._
