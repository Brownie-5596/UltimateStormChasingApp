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
Built and tested on Linux; not yet compiled for the iPad and never tried on one. Decisions: `docs/decisions/2E.md`.

**Replay of past storms** (20 storm days, April to September 2026, Plains and Midwest, a look about every 5 minutes, 3
minutes after each radar scan; `ReplayTests`). The road was assumed perfect and it was assumed to be daytime, so only
the storm itself decided. A "miss" is a "Lower risk" on a tornado-warned storm, or on one with a hail report of 1.75 in
or more in the next 15 minutes. The limits were chosen on the first 12 days; the other 8 weren't looked at before.

| | 12 days used to choose | 8 days not used |
|---|---|---|
| Looks at a storm | 71,133 | 36,453 |
| Said Lower / High / Stay out | 16,957 / 37,901 / 16,275 | 8,542 / 17,578 / 10,333 |
| Tornado-warned: **misses** | **0** of 1,719 | **0** of 1,282 |
| Hail 1.75 in or more within 15 min: **misses** | **0** of 644 (34 High, 610 Stay out) | **0** of 420 (17 High, 403 Stay out) |
| Tornado reported within 15 min: Lower | 0 of 265 (1 High) | 0 of 166 (1 High) |
| Lower, then a hail report of 1 in to under 1.75 in | 1 | 1 |

What these numbers don't show:
- Tornado-warned storms can't be missed while warnings load, because the warning itself means "Stay out". From radar
  numbers alone, 33 of 1,719 and 23 of 1,282 would have been "Lower risk". That's why missing warnings mean "Stay out".
- Only reported hail counts. Hail in empty country with nobody there isn't in the reports, so real misses can exist.
- Neighboring looks at the same storm aren't independent, and days before 2026 don't have the core height data.

State road closures and winter reports are used. Not done: nothing checks for flooded roads yet, so "Lower risk" can't
appear (not checked is never clear). There's no light live rain-rate source, so rain is a rough guess from the strongest echo and isn't part of
the verdict; flash flood warnings are.
