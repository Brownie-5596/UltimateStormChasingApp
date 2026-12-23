# Storm watch (proof of concept)

Runs on a Windows or Linux PC, not on the iPad. It does three things with free N O A A radar data:

1. **Turning storms:** says when a storm changes direction, most of all when a supercell turns right.
2. **Rotation trend:** says when a storm's rotation is increasing.
3. **Possible debris:** says when radar may be seeing tornado debris, and draws an area to search afterward.

**It is experimental. It never replaces a warning.** Only the N W S issues tornado warnings. If this tool says nothing
about a storm, that does **not** mean the storm is safe. If it shows no debris, that does **not** mean there was no
tornado: far from the radar the beam is too high, and weak tornadoes may lift nothing.

How well each part works, with the misses and false alarms: **[REPORT.md](REPORT.md)**. How the test was set up before
any result was seen: [PROTOCOL.md](PROTOCOL.md).

## Setup (once)
1. Install Python 3.11 or newer from python.org (on Windows, tick "Add python.exe to PATH").
2. Open a terminal in this folder (`research/storm-watch`) and type:
   ```
   python -m venv .venv
   .venv\Scripts\activate          (Windows)
   source .venv/bin/activate       (Linux)
   pip install -r requirements.txt
   ```

## Use it
**A past day.** Times are UTC. This is April 26, 2024 around Omaha, 1 PM to 5 PM Central:
```
python -m stormwatch --date 2024-04-26 --start 18:00 --hours 4 --office OAX --out out
```
**Right now** (the last hour and up to this minute):
```
python -m stormwatch --now --hours 1 --office FGF --out out
```
- `--office` is the three-letter N W S office. Or give a box: `--box=-98,40,-93,44` (west, south, east, north).
- `--here=41.8,-96.3` words the messages from that place ("Storm 20 mi SW of you"). It is not saved or sent anywhere,
  but the messages in `summary.json` then say how far storms were from it, so don't share that file.
- One hour of data takes a minute or two and about 150 MB of download. It uses at most a few hundred MB of disk while
  running and deletes its working files at the end (`--keep somefolder` keeps them).

## What it writes
| File | What's in it |
|---|---|
| `storms.geojson` | turns (a line: where the storm came from, the turn, and where it is heading for 30 minutes) and rotation alerts |
| `debris.geojson` | possible debris: each radar look as a point, and a search area around them |
| `debris-unconfirmed.geojson` | spots seen only once, or among wind turbines. Mostly wrong in the test: do not give this file to the damage finder |
| `rotation-track.geojson` | outlines of the strongest low-level rotation over the period |
| `summary.json` | counts, the messages in plain words, which radars were used, and anything that could not be reached |

Every file has `experimental: true`, the time span, when it was written, and a `problems` list. If a source was down,
it says so there and nothing is filled in.

### The debris file, for the damage finder (spec 16)
`python -m damagefinder ... --debris out/debris.geojson` reads it. Every feature is a point or a polygon with:
- `time` (UTC, when the radar saw it) and `detected` (when it could first be known)
- `confidence`: `high`, `medium` or `low` (low only for the first look at something later confirmed); `radar`; `beamHeightM` (meters above the radar's ground)
- also `cc`, `ccMin`, `reflectivityDbz`, `rotationPerS`, `rotationalVelocityMps`, and `endTime` on areas

Debris drifts downwind, so the polygon is an **area to search**, not a tornado track.

## How it works, briefly
- **Turns.** Each storm is followed three separate ways: its rotation (M R M S low and mid-level), its strongest echo,
  and its ProbSevere outline. For each, the last minutes of motion are compared with the half hour before. A turn is
  called only if at least two agree, it holds for several looks, and a split, merge or relabel doesn't explain it.
  When a storm splits, the two pieces are followed as two storms.
- **Rotation.** ProbTor from ProbSevere reaching 40%. Nothing added to it helped in the test. Low-level rotation is listed as information.
- **Debris.** The lowest radar sweeps are searched for low correlation coefficient with enough echo right at a tight
  rotation couplet. Hail artifacts, insects and dust, wind farms and the melting layer are refused, and each spot is
  looked for again on the next scan or tilt.

## Check it yourself
```
python -m pytest
python -m verify.select_cases --cache work > cases.json      (picks the same 18 days)
python -m verify.get_data --cache work                       (hours of downloading, about 1 GB kept)
python -m verify.get_radar --cache work
python -m verify.run_tracks --cache work --split score
python -m verify.run_radar --cache work --split score
python -m verify.report --cache work
```
Delete the `work` folder when done.
