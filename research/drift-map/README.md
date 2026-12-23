# Drift map (spec 17, proof of concept)

Shows which stretches of highway are most likely to get whiteouts and drifts, and when. **Experimental.** It doesn't
decide whether a road is safe: the state 511 sites and the NWS do.

## Run it
Python 3.11+ on Windows or Linux:
```
pip install -r requirements.txt
python run.py --states IA NE MN SD KS --box -97.6 40.0 -91.6 44.2 --start 2026-12-23T12 --end 2026-12-24T12
python -m pytest            # tests, no internet needed
python verify_cases.py      # replays three past blizzards (about 1 GB of downloads)
```
Times are UTC. Without `--cycle` it takes the newest complete HRRR run. The first run of a new area is slow: tree data
is about 70 MB per tile (81 tiles for the box above, each deleted after it is shrunk). `--no-trees` skips it and misses
most shelterbelts. PMTiles are made only if `tippecanoe` is installed.

In `out/`: `drift_map.png` (the picture), `drift_roads.geojsonl` and `.pmtiles` (each 500 m of road: risk 0-4, why, peak
time, open ground upwind), `drift_grid.tif` (3 km driftability grid), `ground_blizzard.json` (ping item, in the envelope
of `engine/FEED_FORMAT.md`), `run.json` (forecast cycle and totals).

## How it works
1. **Snow** (`snowpack.py`): the last 48 hours of HRRR, then the forecast, hour by hour: how much loose snow, how long
   since it snowed, and whether a thaw or rain put a crust on it.
2. **Whiteout odds** (`blsn.py`): chance of visibility under 1/2 mile on open ground. This is the NWS Aberdeen blowing
   snow tool (Baggaley & Hanesiak 2005) rewritten in Python; tests compare it with 1,008 results from NWS's own code.
3. **Open ground** (`fetch.py`): for every 500 m of road, how far the wind runs before it meets trees, a farmyard or a
   town, in 16 directions, up to 5 km.
4. **Risk** (`risk.py`), 0 to 4, the worse of:
   - *whiteout*: the odds times how open the road is. Steps at 10, 25, 50 and 80 %; the top three follow Aberdeen's guide.
   - *drifting*: blown snow reaching the road (Tabler's transport and fetch equations, stronger when the wind crosses the
     road). Steps at 100, 300, 1,000 and 3,000 kg per metre of road are **our own**, not a published scale.

## How good is it?
`verify_cases.py`, run 2026-12-23: HRRR forecasts made before each storm against airport visibility in the six states.

| Storm | Readings at 1/2 mile or less | Caught at 25 % odds | False alarms | Skill vs. always saying the average |
|---|---|---|---|---|
| Feb 12, 2020, North Dakota ground blizzard | 308 of 4,916 | 33 % | 52 % | +0.17 |
| Jan 14-15, 2021, Iowa and Minnesota blizzard | 424 of 10,872 | 54 % | 63 % | +0.19 |
| same, only Iowa and its edges | 316 of 3,006 | 69 % | 52 % | +0.30 |
| Dec 22-23, 2022, Arctic blizzard | 1,133 of 10,770 | 77 % | 76 % | **-0.08** |

- In the first two, 25-50 % odds came true 31-41 % of the time and 50-80 % odds 58-77 %. Odds over 80 % were too rare to judge.
- In December 2022 it warned far too much (25-50 % odds came true 14 % of the time). No fix has been made for that.
- It missed two thirds of the bad hours in the 2020 ground blizzard. **Gray on the map doesn't mean safe.**
- Not checked at all: road sheltering, drift amounts and road-by-road risk. Airports only test the weather half.

## Known limits
- HRRR's strongest winds run low: when airports report 25 kt or more it has about 20 (Dec 22, 2026).
- Only interstates, U.S. and state highways (Census 2025). No county or gravel roads, where drifting is often worse.
- Cuts, ditches, snow fences, plowing, standing corn and road height aren't included. Lakes count as open ground.
- Land cover is from 2021 and the tree data from older satellite images, so newer or removed tree rows are wrong.
- Snow already down when the 48 hours start is called loose or crusted from its density alone.

## Credits
NOAA HRRR; NWS Aberdeen blowing snow tool; Baggaley & Hanesiak 2005; Tabler 2003; Li & Pomeroy 1997; Essery et al. 1999;
USGS NLCD 2021; canopy height by Meta and WRI (CC BY 4.0); U.S. Census TIGER; Iowa Environmental Mesonet.
