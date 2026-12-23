# 27 — Core check: what's in that core?

**Goal:** the owner sometimes drives into a storm's core on purpose to see hail around 1 inch. Tap a storm and see what
radar thinks is inside, what could be hiding in it, and the reasons not to go. It informs; it never says "safe" or "go".

**Owns:** `App/Features/CoreCheck/`, `Packages/CoreCheckCore/`.
Uses: ProbSevere objects (the app already downloads them), spec 08 hazards, spec 10 routing and storm-side check,
spec 03 roads, spec 12 announcements.

## What the card shows
- **Hail:** estimated largest size (MESH) and trend over 15 minutes, chance of severe hail (ProbHail), and nearby
  **actual reports**. Always shown with its uncertainty: MESH is often off and tends to run high, so show "about 1 in,
  could be 2" and not one exact number.
- **Echo tops:** ProbSevere's `EchoTop_50` (height of the 50 dBZ echo) and its height above the freezing level from the
  nearest sounding, plus VIL. Trend: "core growing" or "core collapsing". A fast collapse can mean strong wind and
  hail reaching the ground. The `EchoTop_50` field is already in the data the app downloads; add ordinary echo tops as
  a map layer only if a light source exists.
- **Rotation:** ProbTor, low-level shear and trend, and any tornado warning.
- **Wind and rain:** ProbWind, rain rate, flooding and hydroplaning.
- **Way through:** direction and speed of the core, where the road meets it, minutes inside, road surface, and the
  nearest exit on each side.

## Verdict
Three levels, each with its reasons listed:
- **Stay out** if any is true: tornado warning on the storm, or rotation signs in or next to the path (a tornado can be
  hidden by rain and hail); estimated hail 1.75 in or more, or growing quickly toward it; route enters from the hook or
  inflow side; flash flood warning; destructive wind; only a dirt road or no exit; at night with rotation; data older
  than 5 minutes, or no signal.
- **High risk:** severe hail possible, or anything uncertain.
- **Lower risk, not safe:** small hail, no rotation signs, paved road, two ways out. Say that hail can grow quickly and
  crack glass even at 1 in.

Missing data raises the risk level and never lowers it. The owner can make the limits stricter, not looser than the
"Stay out" list. It never routes him into a core by itself, and never asks him to tap anything while moving.
If the storm becomes "Stay out" when he's near or inside, say it once out loud with the way out.

## Afterward
**Core sample log:** tap to log largest hail measured, time, place, photo and damage to the truck. Compare it with what
radar estimated, so over time he sees how far off MESH usually is in his area.

## Testing
Replay past storms, including tornadic and giant-hail ones. Every tornado-warned storm and every storm that produced hail
of 1.75 in or more within the next 15 minutes counts as a miss if the card said "Lower risk". Report those numbers.

## Status
Built. All Linux tests pass. The Mac build passed at 4ddeaf6; the small fixes after it haven't been built there yet. Never
tried on an iPad. Decisions: `docs/decisions/2E.md`.

**After an independent review** these were fixed: the storm's middle (NOAA's files cut it to whole degrees), other storms on
your road, fast hail growth, a danger staying silent after "no signal", the core message delaying a warning, the card jumping
to another storm, old positions, unknown speed read as parked, and ways out that led into the hook side or another storm.

**Replays of past storms.** 29 storm days in 2026, Plains and Midwest, a look about every 5 minutes: the 12 used to pick
the limits, 8 others, the reviewer's 6, and 3 nobody had used (June 13, June 19, August 27). "Before" is the code the review
looked at. Warnings are read from the original bulletins, every version of each.

Storms on Iowa and Nebraska roads, against the storm's real middle (`RoadReplayTests`):

| Before → after | 12 days | 8 days | Reviewer's 6 | 3 new |
|---|---|---|---|---|
| Drives that meet a core | 2,317 → 2,339 | 2,124 → 2,142 | 1,984 → 2,000 | 2,160 → 2,173 |
| Through the hook or in from the right, **not warned** | 728 → **1** | 734 → **1** | 701 → **0** | 158 → **0** |
| Direction to the storm over 45° off | 1,574 → 0 | 1,451 → 0 | 1,299 → 0 | 1,344 → 0 |
| Ways out on the card | 2,354 → 1,935 | 2,228 → 1,886 | 2,267 → 1,954 | 2,270 → 1,940 |
| of those, into the core or hook side | 419 → **0** | 442 → **0** | 433 → **0** | 361 → **0** |
| of those, into another storm | 29 → 0 | 19 → 0 | 22 → 0 | 26 → 0 |
| Spoken ways out through the core, of 400 | 39 → 0 | 29 → 0 | 53 → 0 | 52 → 0 |
| Storm number vanished, card went on with another | 269 → 762 of 1,008 | 161 → 351 of 513 | 116 → 301 of 407 | 48 → 125 of 167 |
| of those, over 3 miles from where it should be | 75 → 9 | 59 → 1 | 33 → 4 | 17 → 1 |

What the storm alone gives, with a perfect road in daylight (`ReplayTests`). A "miss" is "Lower risk":

| Before → after | 12 days | 8 days | Reviewer's 6 | 3 new |
|---|---|---|---|---|
| Looks at a storm (after) | 70,202 | 36,094 | 33,649 | 12,250 |
| Said Lower / High / Stay out (after) | 11,211 / 40,449 / 18,542 | 5,679 / 18,952 / 11,463 | 7,018 / 20,872 / 5,759 | 1,893 / 7,794 / 2,563 |
| Tornado-warned: misses (after) | 0 of 1,517 | 0 of 1,126 | 0 of 412 | 0 of 121 |
| the same from radar numbers alone | 18 → 7 | 21 → 14 | 19 → 6 | 6 → 4 |
| Hail report 1.75 in or more within 15 min: misses (after) | 0 of 656 | 0 of 421 | 0 of 171 | 0 of 63 |
| Tornado report within 15 min: misses | 0 → 0 of 267 | 0 → 0 of 166 | 2 → 0 of 79 | 0 → 0 of 5 |
| Radar only, tornado warning comes within 15 min: misses | 10 → 3 of 388 | 4 → 5 of 270 | 10 → 3 of 115 | 0 → 0 of 39 |
| Hail estimate reaches 1.75 in within 15 min: only "High risk" | 142 → 107 of 726 | 64 → 51 of 434 | 59 → 53 of 270 | 48 → 35 of 126 |

What these numbers don't show:
- Tornado-warned storms can't be missed while warnings load, because the warning itself means "Stay out". That's why missing
  warnings mean "Stay out" too.
- A tornado warning can still come minutes after "Lower risk": 11 of 812 looks. No limit catches all of them.
- Only reported hail counts. Hail in empty country isn't in the reports, so real misses can exist.
- The ways out were checked at 45 mph with every road open. Slower, or with a closed road, they can be worse.
- Neighboring looks at the same storm aren't independent, and days before 2026 don't have the core height data.

Not done: nothing checks for flooded roads yet, so "Lower risk" can't appear (not checked is never clear). There's no light
live rain-rate source, so rain is a rough guess from the strongest echo and isn't part of the verdict; flash flood warnings are.
