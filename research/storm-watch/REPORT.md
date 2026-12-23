# Storm watch: does it work?

**None of the three parts passed the marks set before the test.** Debris came closest and is useful for finding damage
afterward. Turn calls and the extra rotation checks should stay off as live alerts.

| Part | Mark set beforehand | Result on 11 scoring days | Verdict |
|---|---|---|---|
| Right turns | 60% of calls true, half of turns caught | 64% true (39% by a stricter count), **40% caught** | **Doesn't work** |
| Rotation extras on top of ProbTor | 5 more minutes of lead, or 10% more tornadoes, with no more false alarms | no gain from any of the three | **Doesn't work** |
| Debris | 80% of likely detections real, half of EF2+ found (beam below 2 km) | **73% real** (8 of 11), 50% found (4 of 8) | **Just misses** |

No signature never means no tornado, and no alert never means a storm is safe. Only the N W S issues tornado warnings.

## How it was tested
18 past Plains days: 7 to tune on, 11 to score on. The days, the rule for picking them and the pass marks were saved
before any result, and settings were frozen before any scoring day was run ([PROTOCOL.md](PROTOCOL.md)). Each day was
replayed with only what had arrived by that minute, including normal delays. Truth is N W S damage surveys, storm
reports and warnings. The detectors never see any of it, and only the time an event happened is used from a report.

**One day carries much of the result.** April 26, 2024 around Omaha has 22 of the 47 scored tornadoes and all 9 rated
EF2 or stronger. A different set of days could move these numbers a lot.

## 1. Turning storms: doesn't work
- 43 true right turns, 17 caught. A caught turn was called about **22 minutes after** it happened.
- 34 right-turn calls: 18 true, 8 too small (10 to 20°), 2 false, 6 couldn't be judged. "True" includes calls within
  30 minutes of a real turn on that storm. Counting only calls where the storm had really turned 20° or more at that
  moment, 39% were true.
- **The new direction was a worse forecast than the old one.** For the 40 left and right calls that could be checked
  30 minutes later, the storm was closer to where the *old* motion pointed in 24. The typical miss was 12.5 km with the
  new motion and 8 km with the old. Many "turns" were short wobbles.
- The confidence label doesn't help: medium-confidence calls did worse than low ones.
- Left turns did worse: 9 of 35 caught.
- N W S forecasters' typed motions could be compared for 17 calls. They changed the same way by 10° or more in 6, the
  opposite way in 2.

**What it does do** is cut false alarms: 0.4 per 100 storm-hours, against 11 when ProbSevere's own motion is used by
itself, which also caught fewer (35%). Earlier calls cost more false alarms:

| Turn needed | True turns caught (of 43) | Small | False | Typical delay |
|---|---|---|---|---|
| 10° | 20 | 16 | 5 | 19 min |
| 15° | 19 | 13 | 4 | 20 min |
| **20° (used)** | **17** | **8** | **2** | **22 min** |
| 25° | 10 | 8 | 1 | 22 min |
| 30° | 8 | 3 | 0 | 21 min |

![Turns caught against false calls](results/turns-tradeoff.png)

The three biggest calls that counted as caught. In the first two the storm soon went back to its old direction:
![Biggest calls that counted](results/turns-hits.png)

Worst calls:
![Worst calls](results/turns-worst-false.png)

Biggest misses. The "true" turn is shaky here too: some are rotation centers jumping around in slow or messy storms, so
part of the 60% missed is probably noise in the answer key.
![Biggest misses](results/turns-worst-missed.png)

## 2. Rotation: ProbTor alone is as good as anything added to it
Each extra was compared with ProbTor alone at a limit giving at least as many false alerts.

| Rule | Tornadoes with an alert before (of 47) | Alerts | False | Typical lead |
|---|---|---|---|---|
| ProbTor 40% alone | 20 | 34 | 24 | 37 min |
| with rising low-level rotation | 20 | 67 | 54 | 37 min |
| with a tight Level II couplet | 20 | 74 | 62 | 40 min |
| with a right turn | 20 | 39 | 29 | 37 min |
| **N W S tornado warning** | **33** | | | **22 min** |

- Rising low-level rotation looked good on the tuning days and failed on the scoring days. This is why days were split.
- So the tool now uses ProbTor alone and shows low-level rotation only as information.
- **The N W S warned far more tornadoes** (33 against 20). Where both existed, ProbTor reached 40% a typical 14 minutes
  before the warning. But 18 of those 20 were on April 26, 2024, on storms whose alert stayed on for up to hours, so
  that's not 14 minutes you can count on. 7 in 10 alerts had no tornado.
- **The current ProbSevere (version 3, since August 2025) found none** of the 12 tornadoes on its 6 days, all EF1 or
  weaker. At 10% it still found none, with 69 false alerts. The settings were tuned on the old version. There is no
  evidence yet that 40% is a good limit now.

![Lead against false alerts](results/rotation-tradeoff.png)
![Each tornado](results/rotation-leads.png)

## 3. Debris: close, and best for damage finding
Likely detections are those rated medium or high (seen on at least two scans or tilts).
- 11 detections: 8 at a real tornado, 3 false. High alone: 7 of 8.
- With the beam below 2 km: 4 of 8 EF2 or stronger, 3 of 21 EF1, **0 of 15 weaker or unrated**. All four strong ones
  were on April 26, 2024.
- It is not early: known about **13 minutes after** the tornado started, and typically 17 minutes after the N W S
  warning first said "observed".
- Spots seen only once were mostly wrong (4 of 21 real), so they go in a separate file the damage finder doesn't get.

![Debris found by strength and beam height](results/debris-found.png)
![Real debris](results/debris-hits.png)

**The three false ones are the same mistake:** May 9, 2023, a long narrow strip of low CC pointing away from the
radar behind very large hail, lined up with a wind shift. The hail check looks for a thin spoke and these are wider.
I didn't fix that, because tuning on a scoring day would spoil the test.
![False debris](results/debris-worst-false.png)

## What I'd do next
1. Keep live alerts off for turns. Use the debris file with the damage finder as one clue.
2. Add a check for wide hail streaks, then score it on **new** days.
3. Retune the ProbTor limit on version 3 days once more of them have tornadoes.

## Limits
- Few strong tornadoes. All six strong tornadoes with a low enough beam used for tuning came from one day (March 5, 2022).
- Surveyed start times can be off by several minutes. Weak tornadoes in open country may never be surveyed, so some
  "false" alerts may have been real.
- A wrong warning comparison was found and fixed after the first scoring run. It changed only the N W S numbers
  (details at the end of PROTOCOL.md).
- The Iowa State storm-attribute feed (optional in the spec) and radar wind profiles weren't used.
- All numbers are in `results/scores.json`.
