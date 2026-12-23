# Initiation timing (spec 15)

Reads the newest model runs and tells you when they put the first storm over your target, and how much they disagree.
It makes a timeline picture, a small JSON, and one line like:

> Models start storms 15Z to 2230Z (10 AM to 5:30 PM CDT), most likely near 17Z. 4 of 4 runs have one. Over the last
> runs HRRR has moved earlier by about 6 h. Newest run 13Z. Checked Mon 15Z (10 AM CDT).

![A replay of September 14, 2026 over Mason City, Iowa](results/example-replay.png)

**Experimental.** It says what the models say. It doesn't replace the SPC outlook, the radar or warnings.

## Run it
Python 3.11 or newer, on Windows or Linux. In this folder:
```
pip install -r requirements.txt
python run.py now --target "Norfolk, NE"
python run.py watch --target "Norfolk, NE"
python run.py day --date 2026-09-14 --target "Mason City, IA"
python -m pytest
```
- `now` checks once, `watch` checks every hour until the window ends, `day` replays a past day at 10 AM CDT using only files
  that were up by then.
- `--target` takes a town and state (the engine's town list: ND SD NE MN IA KS MO WI MT WY CO) or a position like `42.03,-97.42`.
- `--box-km 150` changes the box (default 100 km wide). `--until 9` looks later into the night (default 04Z, 11 PM CDT).
- A check downloads up to about 150 MB the first time and takes one to two minutes. Files are kept in `cache/`;
  `watch` clears what's older than two days.

The picture and JSON go to `output/`. If the background engine has run on this PC, the result also goes to its feeds
folder, and the Dashboard's Initiation panel reads it from there. The last result stays until the next check, so look at
the "Checked" time.

## What it looks at
| | Used for |
|---|---|
| HRRR, newest 4 runs | the time, the window and the summary line |
| RRFS, newest 3 runs, and its 5 ensemble members | shown in the picture and JSON for comparison |
| REFS (the ensemble that replaced HREF) | hourly chance of 40 dBZ near the box, JSON only |

NAM 3 km and HREF were retired on November 3, 2026. Warn-on-Forecast has no public data, only its
[viewer](https://cbwofs.nssl.noaa.gov/).

- **First storm:** 40 dBZ over at least 9 touching model squares (81 square km) in the box, still there an hour later. It
  counts storms that move in as well as ones that form there. Times are good to 15 minutes in the model, not in real life.
- **-10 C mark:** 35 dBZ at the -10 C level, the definition in Kain et al. (2013).
- **Rotation:** updraft helicity (2 to 5 km) of 75 or more. **Not checked against real storms.**
- **Cap weak:** average CIN weaker than -25 and CAPE over 500 in the box.
- RRFS runs outside 00, 03, 06... Z and the ensemble members lack some of these fields, so a missing mark there doesn't mean "none".

## How good is it?
Tested on past days at nine towns, forecasts made at 10 AM CDT for the hours to 11 PM. The rule for picking days, the split and
the scoring were written down first ([cases/PROTOCOL.md](cases/PROTOCOL.md)). Settings came from 20 days in 2023-24. The
28 days below, from 2025-26, were held back and run once. **Only 8 of the 28 had a storm in the box**, so treat the timing numbers as rough.

| 28 held-back days, 100 km box | Cost, hours (lower is better) | Storm days caught | False alarms | Average time error |
|---|---|---|---|---|
| **This tool** (4 HRRR runs) | **1.31** | 7 of 8 | 6 of 20 | 1.3 h |
| Usual time of day, on days SPC had a risk | 2.64 | 8 of 8 | 13 of 20 | 3.9 h |
| Usual time of day, every day | 3.64 | 8 of 8 | 20 of 20 | 3.9 h |
| Newest HRRR run alone | 1.36 | 7 of 8 | 5 of 20 | 2.0 h |
| NAM 3 km alone (retired) | 1.85 | 8 of 8 | 10 of 20 | 2.1 h |

Cost is the time error, at most 4 hours; a missed storm or a false alarm costs 4.

- **Beats the usual time of day.** 1.3 hours better per day than the usual time on risk days (95% range 0.6 to 2.1).
- **Doesn't beat just reading the newest HRRR.** The difference is 0.04 hours (range -0.5 to +0.6). What four runs add is the
  window: the first storm fell inside it on 6 of 7 days (and 14 of 16 with a 200 km box).
- **200 km box** (16 storm days): this tool 1.28, usual time on risk days 2.30, newest HRRR alone 1.17. Same story.
- **A run-to-run shift hasn't been a hint.** On the 6 days in all sets when the first storm moved an hour or more between runs, the
  real storm never came further along that way. Six days prove nothing, but don't chase the shift.
- **Weak cap isn't a clock.** On the held-back days the cap check came true on 9 days and storms followed on 5. Storms also came on 3 days
  when it never did.
- **RRFS: can't say yet.** Public RRFS files start in August 2026. On 10 days (3 with storms), HRRR alone cost 1.84 and HRRR plus
  RRFS 1.31, but the newest HRRR alone did best at 0.80. RRFS stays out of the summary until a full season can be scored.
- Weak spot seen while tuning: when a model wrongly has storms at 10 AM already, its time is far too early. Check the radar.
- Only May to September afternoons and evenings were tested. Overnight and winter storms weren't.

Full numbers are in `results/`. To redo it (about 8 GB of downloads, about an hour): `python run.py backtest tune`, then `test`, then `rrfs`.

## Sources
NOAA Open Data on Amazon (HRRR, RRFS, REFS, NAM, MRMS radar; free, no key) and Iowa State's archive of SPC outlooks.
Method: Kain et al. 2013, doi:10.1175/BAMS-D-11-00264.1.
