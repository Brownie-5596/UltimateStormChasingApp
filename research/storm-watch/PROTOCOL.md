# How the test was set up (written before any result was looked at)

Committed before any detector was run, and before the test days were known. Anything changed later is listed at the
bottom with the reason.

## Which days
A "day" is 12:00 UTC to 12:00 UTC the next day, for one N W S office's area.
Offices within roughly five hours of Grand Forks or Omaha: FGF BIS ABR FSD MPX DLH OAX LBF GID DMX ARX DVN TOP ICT EAX.
Years 2021 to 2026 (the MRMS archive starts in October 2020), March to October.

Days are put in groups from survey tracks, storm reports and the storm motion the N W S forecaster typed into each
warning (the "TIME...MOT...LOC" line). None of that comes from the detectors here. Warnings are chained into storms: a
warning point belongs to a chain if it is within 15 km of where that chain should be, at most 30 minutes later.

| Group | Rule | Days |
|---|---|---|
| Tornado, storm turned right | a survey (DAT) tornado track; a chain with a tornado warning whose typed direction swings 25° or more to the right within 90 minutes, at 10 knots or more | 5 |
| Tornado, storms went straight | 3 or more DAT tornado tracks; at least two chains 45 minutes long with 3 or more motions; no chain swings 20° or more either way | 4 |
| Splitting storms | two warnings within 15 minutes and 60 km of each other whose typed directions differ by 40° or more, both 10 knots or more | 3 |
| Squall line | 20 or more wind reports (damage, or 58 mph or more), at most 3 hail reports of 1.75 inches or more, middle warning speed 35 knots or more | 3 |
| Big hail, no tornado | 5 or more hail reports of 1.75 inches or more; no tornado report, no DAT track | 3 |

That is 18 days. For each group, in the table's order: list the candidates, shuffle with a fixed seed (25), walk down the list and take
days that fit. No calendar date twice, and no office twice within a group. The first day taken in each group must be from 6 August
2025 or later, when ProbSevere 3.0 (the version running now) replaced version 2; if there is none, the next in the
list. A day is replaced only if more than 10% of its ProbSevere or MRMS files are missing.

Hours: the six hours in a row with the most severe thunderstorm and tornado warnings from that office, whole hours, the
earliest if tied. Area: the office's area plus 50 km.

## Tuning days and scoring days
Within each group, in the order taken: first = **score**, second = tune, third = **score**, fourth = tune, fifth =
**score**. That gives 7 tuning days and 11 scoring days. Scoring days are run once, after the settings are frozen in a commit. Their
numbers are reported whatever they are.

## Only what was available at that minute
Each source becomes visible to the detectors only after its normal delay:
- ProbSevere: 3.5 minutes after its own time (measured on the live archive: 1.3 to 3.4).
- MRMS rotation and reflectivity: 1.5 minutes (measured: about 0.7 to 1.3).
- Level II: one minute after the last sweep of the volume (the archive only gets whole volumes).
- Soundings: 2 hours after launch time. N W S radar cell table (IEM): 2 minutes.

Surveys, storm reports and warnings are used only for scoring.
Storm reports come from Iowa Environmental Mesonet's ready-made feed. That feed overwrites when a report was sent, and
some reports are written from the survey afterward. That does not matter here: the detectors never see reports, and
scoring uses only when the event happened, never when the report was sent.

## What is scored

### 1. Turns
Nobody keeps an official list of storm turns, so truth is **hindsight**: with the whole path known, compare the storm's
motion in the 30 minutes after each moment with the 30 minutes before.
- True right turn: 20° or more clockwise, at 5 m/s or more both before and after, seen in the path of the rotation and
  agreed on (10° or more, same way) by the echo core or the ProbSevere path. Storms with less than 30 minutes of path on either side
  cannot be judged and are left out of the counts, and how many is reported.
- Hit: a right-turn call from 10 minutes before to 30 minutes after the true turn, on that storm. Delay = call minus turn.
- False alarm: a call with less than 10° of true right turn. Between 10° and 20° is "small turn", counted on its own.
- Because the hindsight path uses the same radar, three independent checks: the forecasters' typed motions before and
  after; whether the new motion forecast the storm's position 30 minutes later better than the old motion did (this
  is what matters on the road); and pictures looked at by eye.
- Compared with: a 20° change in ProbSevere's own motion, one source, no other rules.

### 2. Rotation trend
Truth: DAT tornado tracks with a start time. Tornado reports without a survey only excuse false alarms; they aren't counted as misses.
- Alert found the tornado if it was on within 60 minutes before the start, on a storm within 15 km of the start point.
- Lead = tornado start minus start of the alert. Warning lead = tornado start minus the first tornado warning that covered the
  start point and was in force. Also given: alert start minus warning.
- False alarm: an alert with no tornado (survey or report) from that storm in the next 60 minutes.
- ProbTor alone is the yardstick. Adding shear trend, a tightening couplet or the turn counts as **useful** only if, on
  the scoring days, with no more false alarms than ProbTor alone, it adds 5 or more minutes to the middle lead or finds 10% more tornadoes.

### 3. Debris
Truth: DAT tornado tracks, and tornado reports to excuse false alarms.
- Found: a debris detection within 5 km of the track, from 2 minutes before the start to 15 minutes after the end.
- False alarm: no track or tornado report within 10 km from 30 minutes before to 15 minutes after.
- Given by rating and by beam height. Delay from the start of the tornado, and lead or lag against the first warning
  update marked "OBSERVED".

## Pass marks, decided now
- **Turns work** if on the scoring days at least 60% of right-turn calls are true (20° or more) and at least 50% of
  true right turns are caught.
- **Rotation add-ons work** by the "useful" rule above.
- **Debris works** if at least 80% of "likely" detections are at a real tornado and at least half of EF2 or stronger
  tornadoes with the beam below 2 km are found.

## Changes after this was written
1. **Hindsight path for turns** (changed after seeing the first two tuning days, before any scoring day was run). The
   plan judged a storm only on its rotation path. Few rotation paths last the full hour needed, so almost every call
   came out "cannot tell". Now the rotation path is used when it is long enough, else the echo core, else the
   ProbSevere outline, and a true turn must still be seen (10° or more, same way) by a second kind of path. The
   20°, 30-minute and pass-mark rules are unchanged.

## Settings, frozen before any scoring day was run
Picked on the 7 tuning days (`stormwatch/settings.py`). On those days, which flatter any setting:
- **Turns:** 20°, two sources that each turned at least 10°, the last 12 minutes against the 40 before, held 3 looks.
  12 of 20 true right turns caught, 15 of 19 judged calls true, none false, found about 15 minutes after the turn.
  A 2-look hold caught a little more and said it 3 minutes sooner, but only 62% of its calls were true.
- **Rotation:** ProbTor 60%, or ProbTor 10% with low-level rotation rising by 0.001 per second. Compared with ProbTor
  alone at 40%. One couplet rule and one turn rule were also fixed (`verify/score_rotation.py`, `CHOSEN`), all of which
  get scored. "No more false alarms than ProbTor alone" means: against the tightest ProbTor limit that has at least as
  many false alerts as the rule.
- **Debris:** CC below 0.70 (the spec's start was 0.80), at least 30 dBZ, 0.8 km², 10 m/s rotation. "Likely" in the pass
  mark means rated medium or high: seen on at least two scans or tilts, and not among wind turbines. 5 of 6 tornadoes
  rated EF2 or stronger found, 1 of 7 detections false. All six strong tornadoes came from one day (March 5, 2022).
- Storm positions come from the middle of each ProbSevere outline, not its MLAT/MLON fields (cut to whole degrees in
  2026 files).

## Mistake found and fixed after scoring
The feed used for N W S warning outlines gives only the first version of each warning and ends it at the first update.
The first run of the scores therefore counted most warned tornadoes as unwarned (15 of 47). Warnings are now read from
the original bulletins, every update included, and a tornado counts as warned if a warning in force when it started had
covered its start point in any version. Only the N W S comparison numbers changed. No detector, setting, hit or false
alarm did.
