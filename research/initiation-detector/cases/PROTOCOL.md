# Test plan, written before looking at any results

This page was committed before any satellite or radar data for these days was downloaded. The git history shows the
order. If anything below was changed later, the change and the reason are listed at the bottom.

## Which days
- **Where:** a 300 x 300 km box around one of four public towns: Grand Forks ND, Huron SD, Kearney NE, Omaha NE.
- **When:** May 1 to August 31. Days from **2023** are for building and tuning only. Days from **2024 to 2026** are
  for testing only.
- **Three groups, by the forecast that morning, not by what happened.** The Storm Prediction Center's categorical
  Day 1 outlook at the middle of the box:
  - A: slight risk or higher
  - B: marginal risk
  - C: no severe risk (general thunder or nothing)
- Groups B and C bring in busts and days with no storms without anyone picking them by hand.
- A day is left out if its outlook at that spot first appears in an issuance after 17Z, because that forecast could
  already have seen the storms.
- **How a day is drawn:** every (day, town) pair gets a number from SHA-256 of `initiation-detector-v1|set|group|day|town`.
  Take them in order of that number. Skip a pair within 2 days of one already taken in any set, or when that town already has
  its share of the set (a quarter, rounded up, plus one).
- **How many:** tuning 6 (A3, B2, C1). Daytime test 14 (A6, B4, C4). Night test 3 (from groups A and B).
- A day is replaced by the next in the draw only if more than 10% of its satellite scans or radar files are missing.
  Every replacement is listed in `cases.json`.

## Hours (UTC)
- Day: pings count from 17:00 to 24:00. Satellite is read from 16:30 for history, radar and lightning from 16:30 to 01:00.
- Night: pings count from 02:00 to 07:00 the following night. Satellite from 01:30, radar and lightning 01:30 to 08:00.

## What counts as a storm starting ("event")
- Radar: MRMS reflectivity at the -10 C level reaches **35 dBZ** (Kain et al. 2013) over at least 4 touching pixels
  (about 4 square km), and is still there within 10 km in the next file. No 35 dBZ within 20 km in the 30 minutes before,
  so a moving or splitting storm isn't counted again.
- "35 dBZ" always means at least 4 touching pixels, and for events, still there in the next file. [Change 1]
- Radar files are read every 4 minutes, so a start can be up to 4 minutes earlier than recorded.
- Lightning (second check): a GLM flash with no other flash within 20 km in the 30 minutes before, and at least one more flash
  within 20 km in the 10 minutes after.
- Only events inside the box count. They are counted over the hours that pings count, from 30 minutes in.

## What counts as a ping
- One per tower. None when 35 dBZ was already within 20 km in the last 30 minutes, using only radar files that had been
  published by then. None within 20 km and 30 minutes of an earlier ping.
- **The ping's time is when the data could have been in hand**, not when the scan started: the satellite file's own
  creation time plus 60 seconds. Radar counts as in hand 100 seconds after its valid time.

## Scoring
- **Hit:** an event starts within 20 km of the tower, 0 to 60 minutes after the ping. The tower's place at the event's
  time comes from following it on satellite, or from carrying its last motion forward once it's lost. (Only the scoring
  looks ahead like this. The detector never does.)
- **Lead time** = radar valid time of the event minus the ping's time. Radar's own delay isn't added, which makes our lead
  times look slightly worse, not better.
- **False alarm:** a ping with no event in those 60 minutes. A ping for an event that began in the 30 minutes before it is
  **late**: reported separately, and its event is a miss.
- **Miss:** an event with no ping in the 60 minutes before it.
- The same is done against first lightning.
- Reported: number of cases, events, pings, hits, misses, false alarms, late pings, share of events caught (POD), share of
  pings that were false (FAR), CSI, median lead, and a range from resampling whole days.

## Compared with
1. A plain rule: ping any tower the first time its top is colder than -20 C.
2. The NSSL lightning probability (MRMS, next 30 minutes) first reaching 25%, and 50%, with the same no-repeat rules.
   This is **not** LightningCast.
3. Chance: the same number of pings at the same times, put on random other towers in the box.

LightningCast itself has no public archive, and the version you can run yourself needs a registered login, so it isn't
compared here.

## Order of work
1. Commit this page and the list of days.
2. Build and tune on the 6 tuning days only. Commit the settings.
3. Run the test days once with those settings and report whatever comes out.
4. If a bug is found after that, fix it, run again, and say so below with both results.

## Changes after this was committed
1. **What "no 35 dBZ in the 30 minutes before" means** (made on the first tuning day, before any test day was opened).
   As first written, a single 35 dBZ pixel minutes before a storm filled out made that storm "not new", so a day with three
   obvious new storms had none. Now only echoes that meet the size rule (and, for events, are still there in the next file)
   count as an earlier storm. In the same way, a lone flash doesn't hide the real first lightning after it.
2. **One more line for the NSSL lightning probability** (made on the tuning days, before any test day was opened). It
   mostly reacts to storms radar already has, so our "no ping near an existing storm" rule removes nearly all of its pings.
   To be fair to it, a second version without that rule is reported too. That matters most in the lightning comparison.
3. **How the threshold was picked** (this page didn't say). Leaving one tuning day out at a time, take the best CSI counting
   only storms caught at least 10 minutes ahead, averaged with the neighbouring thresholds. About ten versions of the score
   were tried on the tuning days before settling.
4. **After the test: live mode uses the infrared-only version.** Both versions were in the test from the start. On the test
   days the one with visible light caught fewer storms (6 of 62 against 14 of 62), so the simpler one is used. Choosing the
   better of two after seeing the results flatters it a little.
5. **After the test: a "second look"** fitted on all days, each day scored by a version that never saw it. Its settings are
   not used.
