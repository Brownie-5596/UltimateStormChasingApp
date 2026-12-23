# Test plan, written before looking at any results

This page and the list of days (`cases.json`) were committed before any model or radar field for those days was
opened. The git history shows the order. Later changes are listed at the bottom with the reason.

## The question
At **15Z (10 AM Central Daylight Time)**, can the newest model runs say whether a storm will be over the target box by
04Z (11 PM CDT), and when the first one shows up? Is that better than guessing the usual time of day?

## Which days
- **Where:** a **100 x 100 km** box centered on one of nine public towns: Grand Forks ND, Minot ND, Huron SD, Norfolk NE,
  North Platte NE, Omaha NE, Marshall MN, Mason City IA, Salina KS. The same days are also scored with a 200 x 200 km box
  as a second look.
- **Three sets, split by date:**

| Set | Days drawn from | Used for | Cases |
|---|---|---|---|
| `tune` | May 1 to Aug 31, 2023 and 2024 | choosing settings | 20 (A 9, B 6, C 5) |
| `test` | May 1 to Aug 31, 2025; May 1 to Aug 11, 2026 | held back, run once | 28 (A 12, B 9, C 7) |
| `rrfs` | Aug 14 to Sep 30, 2026 | held back, run once; the only warm-season days with public RRFS runs | 10 (A 4, B 3, C 3) |

- **Groups come from the forecast that morning, not from what happened:** the Storm Prediction Center's Day 1 outlook at
  the town, issued between 04Z and 14Z. A = slight risk or higher, B = marginal, C = no severe risk. Groups B and C bring in
  busts and quiet days without anyone picking them by hand.
- A day whose first severe outlook at that spot came after 14Z is left out, because its morning group can't be told.
- **How a day is drawn:** every (day, town) pair gets a number from SHA-256 of `initiation-timing-v1|set|group|day|town`.
  Take them in that order. Skip a pair within 2 days of one already taken in the same set, and a town that already has its
  share of the set (cases divided by nine, rounded up).
- **A day is replaced by the next in the draw only if:** radar already shows a storm in the 100 km box at 14:30, 14:45 or
  15:00Z (nothing left to forecast, and you'd know it at 10 AM), or more than 10% of the radar files, or any of the four HRRR
  runs, are missing. Replacements are listed in `cases.json` with the reason. Whether a storm formed later is never a reason.

## What really happened ("truth")
- Radar: MRMS reflectivity at the -10 C level, every 15 minutes from 15:15Z to 04:00Z.
- **First storm:** the first time 35 dBZ or more covers at least 36 square km of touching pixels in the box (the area of 4
  model squares), and still does at the next look 15 minutes later. No such time = no storm that day.
- A storm that forms outside and moves in counts, for radar and models alike. The question is when storms are over the target.

## What the forecast may use
- Only files that had been uploaded by 15Z. The upload time stamped on each file is checked, and a late one isn't used.
- HRRR runs from 10, 11, 12 and 13Z. NAM 3 km nest from 12Z (retired in November 2026, so it is only a comparison). In the
  `rrfs` set also RRFS from 11 and 12Z, its five ensemble members from 12Z, and REFS chances from 12Z.
- Outlook group and the usual time of day from the `tune` set.

## Our forecast, and the settings that may be tuned (on `tune` only)
Each run gives a first storm time, or none. Then: storms are forecast if enough runs have one, at the middle (median) of
their times plus a fixed correction.
- What counts as a storm in a model: composite reflectivity of 40 dBZ, or 35 dBZ at the -10 C level (highest in the hour)
- Smallest size: 4 or 9 touching model squares
- Share of runs needed: 25%, 50% or 75%
- Correction: none, or the median tuning error rounded to 15 minutes
- Width of the window shown: runs' earliest to latest, widened by the smallest of 0, 0.5, 1, 1.5, 2 or 3 hours that holds at least
  70% of the first storms in `tune`

The combination with the lowest cost (below) on `tune` wins. Ties go to the first in the list. The time correction is only
kept if it lowers the cost when each tuning day is scored with a correction worked out from the other days.

## Scoring
- **Main score, "timing cost" per case, in hours:** the size of the time error, at most 4. A storm day forecast quiet, or a
  quiet day forecast stormy, costs 4. A quiet day forecast quiet costs 0. Lower is better.
- Also: storm or no storm (hits, misses, false alarms, correct quiet days); size and direction of the time error on days
  both had a storm; share of first storms inside the window shown.
- Uncertainty: cases are resampled 10,000 times for a 95% range of the difference in cost against each baseline. We only
  say "better" when that range leaves out zero.

## Compared with
1. **Usual time, every day:** a storm at the median first storm time in `tune`.
2. **Usual time by risk:** the same, but only for outlook groups where at least half the `tune` days had a storm; no storm otherwise.
3. **Newest HRRR alone** (13Z), 40 dBZ, 4 squares, no correction.
4. **NAM 3 km nest alone** (12Z), same rule.

The main comparison is our forecast against number 2 on the `test` set.

## Second looks (reported whatever they show, no conclusions from them alone)
- **Trend:** when the first storm time moved an hour or more from the oldest to the newest HRRR run, was the newest run
  usually wrong in the direction the trend was heading?
- **Cap check:** hour when the newest HRRR first has average CIN weaker than -25 J/kg and CAPE above 500 J/kg (lowest 90 mb)
  in the box, against the real first storm.
- The `rrfs` set: HRRR alone against HRRR plus RRFS. Ten cases is too few to prove anything.

## Order of work
1. Commit this page and the list of days.
2. Build and tune on `tune` only. Commit the settings.
3. Run `test` and `rrfs` once with those settings and report whatever comes out.
4. If a bug is found after that, fix it, run again, and say so below with both results.

## Changes after this was committed
1. **Two gaps in the rules filled in** (before any field was opened). A model storm must still be there at the next hourly
   output, like the radar rule; at a run's last hour that can't be checked, so it counts. When a run has 15-minute output,
   the start is narrowed down to 15 minutes; otherwise the middle of the hour before the first hourly hit is used.
2. **Replacements made** (from the 14:30 to 15:00Z radar and the HRRR file lists only): see `replaced` in `cases.json`.
3. **Bug found after the held-back sets were run, `rrfs` set only.** RRFS runs outside 00, 03, 06... Z have no hourly file, only
   the 15-minute one, so the 11Z run was counted as missing on all ten days. It's now read from the 15-minute file. Only
   "HRRR plus RRFS" changed: cost 1.44 before, 1.31 after (100 km box), 2.41 before, 2.38 after (200 km box).
4. **Not as planned:** the public archive of RRFS ensemble members starts on Sep 9, 2026, so seven of the ten `rrfs` days have
   no members. They count as missing there, never as quiet.
