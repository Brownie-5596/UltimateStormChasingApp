# 25 — Storm watch: turning storms, rotation trend and debris signatures (proof of concept)

**Goal:** tell the owner when a storm changes direction (especially a supercell turning right, toward the east or
southeast), when its rotation is tightening, and when radar may be seeing tornado debris. Afterward, map where debris
showed up so the damage finder (spec 16) can send him there. Runs on the PC or in the cloud, not on the iPad.

**Owns:** `research/storm-watch/`. Spec 16 reads its debris output file; don't edit `research/damage-finder/`.
Sources, URLs and formats are in `docs/research/11`, `12`, `14` and `16`. Don't research them again.

## 1. Turn detector
The radar's own storm tracks jump around when a storm splits or merges, or when the tracker relabels it. So don't trust
one track or one scan. Follow each storm several ways and compare:
- **ProbSevere objects** (every 2 minutes): polygon center and `MOTION_EAST/SOUTH`.
- **The rotation itself:** the center of the strongest low-level and mid-level MRMS azimuthal shear in the storm. In a
  supercell this matters more than the middle of the rain.
- **The radar's own storm attributes** (IEM `nexrad_attr.geojson`, the same data as its GRLevelX `l3attr.txt` placefile):
  TVS, mesocyclone, hail chances, size and motion for each cell. Also worth a "Radar storm cells" map layer in the app.
- **The reflectivity core:** weighted center of the strongest echo, and IEM `nexrad_attr` cells as a cross-check.

For each storm, smooth the positions, fit motion over the last 10–15 minutes and over the 30–40 minutes before that,
and compare:
- change in direction (degrees) and speed
- compared with neighboring storms and with the Bunkers right-mover motion from the nearest sounding or VWP
- **Call a turn only if** at least two methods agree, it holds for several scans, and there was no split, merge or ID
  change that explains it. Handle splits on purpose: report the left and right movers as two storms.
- Message with both numbers and a confidence: "Storm 20 mi SW of you turned right: was moving NE at 35, now E at 25."

Start near a 20° change held for about 10 minutes, then tune it on cases. Show the tradeoff between catching turns early
and false alarms instead of just picking a number.

## 2. Rotation trend ("tornado potential rising")
- Show **ProbTor** and its trend, low-level shear trend and, near a radar, rotational velocity from Level II.
- Test whether adding the turn, or a tightening couplet, gives useful extra lead time over ProbTor and the N W S
  warning. If it doesn't, say so and just show ProbTor.
- **Never call it a tornado warning.** Only the N W S issues those. Wording: "Rotation increasing". It must look and
  sound different from real warnings, never delay or replace one, and never say that a storm is safe.

## 3. Debris signature (TDS)
- From Level II dual-pol, lowest tilts: low correlation coefficient **together with** enough reflectivity and a
  rotation couplet at the same place. Starting points from published work: CC below 0.80, reflectivity at least 20 dBZ,
  azimuthal shear above 0.008 per second. Tune them.
- Low CC alone isn't debris. Reject hail, melting layer, the storm's inflow (dust, insects), chaff, wind farms, ground
  clutter, and gates with weak signal. Require neighboring gates, and check the next scan or tilt.
- Record the beam height for every detection. Far from the radar the beam is too high to see debris, and weak tornadoes
  may lift none, so **no signature never means no tornado**. Say that wherever results are shown.
- Velocity and dual-pol can come from slightly different sweeps, so match them in time and allow for storm movement.
- **Output:** a map file (GeoJSON) of debris points and paths with time, radar, beam height, CC, reflectivity, rotation
  and confidence, on top of the MRMS rotation track. Debris drifts downwind, so draw a search area, not an exact line.

## Verification (the main product)
- **At least 15 past Plains days:** tornadic supercells that turned right, straight movers, splits, squall lines, and
  big-hail days without tornadoes. Null cases matter as much as hits.
- Truth: N W S Damage Assessment Toolkit tracks, storm reports and warning times. Tune on some days and score on others.
- Report hits, misses, false alarms and lead time against the N W S warning for each part, with charts and the worst
  failures shown. Replay each case using only the data available at that minute, including normal delays.

## Later, only if the results are good
A live mode sends "turned right", "rotation increasing" and "possible debris signature" to the engine feed, and the app
draws them on the map, clearly labeled experimental. The live alerts stay off until the owner has seen the report.

## Done when
It runs on a past date and on today, writes the map file, and the report says plainly which of the three parts work.

## Status
Built and tested on 18 past days: `research/storm-watch/` (runs on a past date and on the last hour, writes map files).
See `REPORT.md` there. **No part passed the marks set beforehand.** Turns: 40% caught, and the new direction forecast
worse than the old one. Rotation: nothing added to ProbTor helped, so ProbTor alone is used. Debris: 8 of 11 likely
detections real, half of EF2+ tornadoes found; usable as a clue for the damage finder (spec 16).
Live alerts are not built and stay off. Changed from the spec: debris needs CC below 0.70 and 30 dBZ (0.80 and 20 gave
too many false ones). Not used: the Iowa State storm-attribute feed.
