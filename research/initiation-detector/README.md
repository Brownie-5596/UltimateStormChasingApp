# Storm initiation detector (proof of concept)

Watches weather satellite pictures for cloud towers that are growing fast, and says which ones might become storms before
radar shows much. Runs on a PC (Windows or Linux), not the iPad. All the data is free from NOAA, with no key or login.

## Does it work? Not well enough to rely on yet
The test: 14 afternoons from 2024 to 2026 around Grand Forks, Huron, Kearney and Omaha, drawn by a rule written down before
any data was read, including days with no storms. A "new storm" is the first 35 dBZ at the -10 °C level on radar.

| | |
|---|---|
| New storms | 62 |
| Caught ahead of time | **14 (23%)**, 48 missed |
| Pings | 64: 16 had a storm start within the hour, **45 were false alarms (74%)**, 3 came late |
| Typical lead time | 20 minutes (half were between about 9 and 40) |
| The same pings put on random towers | about 3 to 4% would have been right |

- **One day flatters it.** 9 of the 14 catches were on May 7, 2024, a cool, showery day. On the other 13 days it caught 5 of 46,
  and about 1 ping in 8 was right.
- **Quiet days were fairly quiet.** On the 4 days with no new storms it pinged 3 times. The worst day was July 12, 2024: 11 pings,
  all false.
- **Night (3 nights, 32 new storms):** 5 caught, all on one night. Too few to judge.
- **Against first lightning** (59 starts): 11 caught, 80% false.
- **Why storms were missed:** of the 48, 14 had no separate tower to follow, 6 were next to a storm that already existed, 5 were
  under cloud that was already very cold, and 23 had a tower that didn't cool fast or didn't score high enough.
- It did better than the plain rule "top colder than -20 °C" (1,422 pings, 98% false). NSSL's lightning probability caught
  0 or 1 under the same rules, because it mostly reacts to storms radar already sees. It is made for a different job.
- **It has not been compared with NOAA's LightningCast**, which is the one to beat. That needs a login (see below).
- On the 6 days used for building it, a similar version caught 20 of 41. The drop on new days is why the test days
  were kept separate.

All tables, charts, every ping and every storm: [results/REPORT.md](results/REPORT.md). The rules and every later change:
[cases/PROTOCOL.md](cases/PROTOCOL.md).

## Set it up (once)
You need Python 3.11 or newer. On Windows, open the Command Prompt in this folder (type `cmd` in the File Explorer address
bar and press Enter), then type:
```
py -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
```
On Linux: `python3 -m venv .venv`, `source .venv/bin/activate`, then the same `pip` line.
In each new window, run the `activate` line again first.

## Watch a box now
```
python run.py live --at 41.26,-95.94 --name Omaha
```
It watches 95 miles each way from that spot, looks every minute, and prints a line for each tower going up:
```
20:41Z  Tower going up 26 mi SW of Omaha. Top -20 °C, cooled 18 °C in 15 min, score 72 of 100, satellite scan 5 min old. ...
```
(That line shows the layout; it isn't a real event.) Every 10 minutes it prints how old the satellite and radar data are. If
the data stops, it says so. Press **Ctrl+C** to stop. It downloads very roughly 40 MB an hour or more, so use the PC's internet, not
the hotspot.

- `--name you` makes it say "of you". Only do that if the spot really is where you are: it doesn't follow you.
- To also get pings on your phone, start the chase engine, set `ENGINE_API_TOKEN` (it's in the engine's `.env` file) and add
  `--engine http://127.0.0.1:8765`. This hasn't been tried with a running engine yet.
- It was built and tested on May to August storms. **Don't use it for snow.**

## Check a past day
```
python run.py date 2026-07-03 --at 44.36,-98.21
```
Lists that day's pings, what followed each one, and what was missed. Downloads about 400 MB and takes 5 to 10 minutes. Works
back to October 14, 2020. Afternoon (17 to 24 UTC) by default; for night use `--hours 26-31` (02 to 07 UTC the next day).

## Build a LightningCast archive
```
python run.py save-lightningcast
```
Saves the public LightningCast map file as it is right now. NOAA keeps no public history, so running this every 5 minutes on
storm days (Windows Task Scheduler can do it) is the free way to compare the two later.

## How it works
1. Every 5 minutes, reads the GOES-East scan over the box (2 km detail) and finds spots colder than their surroundings.
2. Moves each one to where it really is. From GOES-East, a 12 km tall cloud over North Dakota looks about 20 km too far
   northwest.
3. Follows each tower and measures how fast its top cools, how much it stands out, moisture, any weak radar echo, and
   instability from the HRRR model run made 2 hours earlier.
4. Adds those up into a score (the weights are in `settings.json`). Over the limit: one ping. No pings within 20 km of a
   storm that already exists.

It only uses what had been published by that minute: the satellite file's own creation time plus a minute, and radar 100
seconds after its valid time. A test replays a day cut short at several points and checks that nothing decided earlier
changes.

## Known limits
- Radar was read every 4 minutes, so a storm's recorded start can be up to 4 minutes late, which can add that to a lead time.
- Radar sees little at low levels in parts of the western Dakotas. None of the test boxes are there.
- 14 days is few. The ranges in the report are wide.
- One-minute satellite sectors are only used live, to get a fresher picture. The test used the 5-minute scans.
- A later look with more days to learn from caught 44% but with 84% false alarms. More data alone doesn't fix it.

## Run the test again
`python run.py cases fetch --set tune`, then the same with `test` and `night` (about 10 GB downloaded, 0.5 GB kept in `cache`).
Then `cases evaluate --set test`, `cases evaluate --set night` and `cases report`. Tests of the code: `python -m pytest`.
