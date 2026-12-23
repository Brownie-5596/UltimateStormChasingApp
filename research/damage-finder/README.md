# Damage finder

After storms, this makes a ranked list and a map of places where damage is most likely, moved to the nearest public
road, with the reasons for each. It runs on a PC (Windows or Linux), not on the iPad. It's a proof of concept.

It looks for thunderstorm damage only: tornadoes, wind and hail. It does nothing for snow or ice.

**How well it works:** see [REPORT.md](REPORT.md). In short, it finds about as many surveyed tornado paths as following
the storm reports does, and some that nobody reported. It is not a survey, it misses
weak and short tornadoes, and a place that isn't on the list can still have damage.

## Setting it up (once)
1. Install Python 3.11 or newer from python.org. On Windows, tick **Add python.exe to PATH**.
2. Open a terminal in this folder (`research/damage-finder`).
3. Type `pip install -r requirements.txt` and press Enter.

No keys, logins or accounts are needed.

## Making a list
```
python -m damagefinder run --office OAX --hours 12
python -m damagefinder run --office FGF --date 2026-06-14
```
- `--office` is the N W S office whose area to search: FGF, BIS, ABR, FSD, OAX, LBF, GID, DMX, MPX, TOP and so on.
  Or give a box in degrees: `--box=-98,46,-95,49` (west, south, east, north).
- `--hours 12` means the last 12 hours. `--date` means 7 AM Central (daylight time) that day to 7 AM the next.
  `--start` and `--end` take exact UTC times, like `2026-06-14T20:00`.
- `--no-radar` skips the radar wind check. It's faster and downloads much less, and on the test days the list was about as
  good.

It takes a few minutes and downloads roughly 100 to 500 MB for a full day, so run it on Wi-Fi, not the hotspot. You get
three files in the `out` folder:
- `spots.txt`: the list to read, with the reasons
- `map.png`: a picture
- `spots.geojson`: the same spots for a map

Each spot is **strong**, **fair** or **long shot**. The time is good to about 20 minutes, the place to a few miles.
"Not on the list" never means "no damage".

Downloads are kept in the `work` folder so a second run is quick. Delete it whenever you like.

## Where big hail may still be on the ground
```
python -m damagefinder hail-now --office OAX
```
The five places near roads where radar saw the biggest hail in the last 90 minutes, and a **rough guess** of what's
left after melting. Nothing measures hail on the ground, so that number has never been checked. Radar hail size often
runs too big.

## Days later: the satellite check (optional)
```
pip install -r requirements-satellite.txt
python -m damagefinder satellite --spots out/spots.geojson
```
Looks for a fresh streak of lost green near each spot, using free Sentinel-2 pictures from before and after. It adds a
note to the file and never changes the ranking. **In the test it couldn't tell tornado paths from other places**, so
don't decide anything by it.

## What the ranking uses
| Evidence | From | Most points |
|---|---|---|
| Low-level rotation along the storm's path, above its surroundings | MRMS rotation tracks, half-hourly | 35 |
| Radar tornado chance (ProbTor) | ProbSevere storm outlines, every 6 minutes | 25 |
| Rotation and wind on the lowest radar sweep | NEXRAD Level II, first 45 places only | 25 + 10 |
| Tornado, wind and funnel reports close in time and place | N W S storm report bulletins | about 50, 30, 9 |
| Possible debris signature | storm watch file, if there is one | 45 |
| Damage post | background engine file, if there is one | 40, less for less trusted sources |

Points are added up. 75 or more is strong, 45 or more is fair, under 25 isn't listed. After a spot is picked, others
within 15 km on the same storm count a bit less, so other storms get a turn. That's why the points don't always go
down the list in order. All the numbers are in `damagefinder/settings.py`.

**N W S survey results are never used**, including storm reports that quote a survey or an EF rating. Hail has its own
list because surveys rarely cover it.

Not used: mPING and SpotterNetwork reports (mPING needs a key, and there was no past data at hand to test either),
live power outages (no free source), and GOES pictures (too coarse).

Roads are the Census Bureau's public road lines: highways, county and local roads. Private roads, farm lanes and field
trails are left out, and a freeway is used only when there's no other road. Some lines can still be unmaintained
section roads that are bad when wet, or roads that turned private. Check before you drive in.

## The two optional input files
Leave them out and everything still works. The output then says, for example, "No debris file, so debris signatures
were not checked", and no spot loses points for it. All times are UTC with a `Z`. Rows that can't be read are skipped
and counted in the notes. Unknown extra fields are ignored.

### Debris signatures, from storm watch (spec 25): `--debris debris.geojson`
A GeoJSON FeatureCollection in longitude, latitude. Each feature is a Point, LineString or Polygon:
```json
{"type": "FeatureCollection", "features": [
  {"type": "Feature", "geometry": {"type": "Point", "coordinates": [-96.55, 41.79]},
   "properties": {"time": "2026-06-14T23:15:00Z", "confidence": "medium", "radar": "KOAX",
                  "beamHeightM": 540, "cc": 0.62, "reflectivityDbz": 47, "rotationPerS": 0.021}}]}
```
- Needed: `time`, and `confidence` as `high`, `medium`, `low` or a number from 0 to 1 (left out counts as low).
- Optional: `endTime` for an area that covers a stretch of time, and `detected`, when it could first be known (later
  than the cutoff time means it's left out).
- The rest is kept for people reading the file. It isn't used for ranking.
- A signature counts within 8 km and 40 minutes of a spot, less the farther away it is, because debris drifts. One
  with no rotation nearby still becomes its own spot.

### Damage posts, from the background engine (spec 26): `--damage damage-events.json`
The engine's normal feed envelope (`engine/FEED_FORMAT.md`) with `feed` set to `damage-events`:
```json
{"format": "ultimate-chase-feed", "version": 1, "feed": "damage-events", "generated": "2026-06-15T01:00:00Z",
 "items": [
  {"id": "dmg-1", "time": "2026-06-14T23:40:00Z", "postedAt": "2026-06-14T23:52:00Z",
   "text": "Barn down, power lines across the road", "trust": "official", "independentSources": 2,
   "links": ["https://example.org/post/1"], "isSurvey": false,
   "place": {"name": "Uehling, NE", "lat": 41.73, "lon": -96.50, "precision": "town"}}]}
```
- Needed: `time` (when it happened, or when posted if that's all there is), `trust` (`official`, `known` or
  `unconfirmed`) and `place` with `lat` and `lon`.
- `precision` `exact` must be within 3 km of a spot; anything else within 6 km.
- Set `isSurvey` to true for N W S survey results. Those are left out of the ranking and counted in the notes.
- Never put a private person's name or home address in it.

## The output file, for a later map layer
`spots.geojson` has features with `kind`:
- `damage-spot`: `rank`, `hazard` (tornado, wind or rotation), `confidence`, `points`, `time`, `why` (a list of plain
  sentences), `road`, `radarPeak` (where the radar evidence was, before moving to the road)
- `damage-spot-no-road`: nothing public within 3 km
- `hail-swath-spot`: the biggest radar hail

The file also carries `caution` and `notes`. Show both wherever the spots are shown.

## Checking it against surveys
[PROTOCOL.md](PROTOCOL.md) has the rules, written before the results. To repeat it:
```
python -m verify.select_events --cache work > results/events.json
python -m verify.evaluate --cache work --split tuning
python -m verify.evaluate --cache work --split held-out
python -m verify.summary
python -m pytest
```
