# 14 — Storm initiation detector (proof of concept)

**Goal:** catch growing cumulus towers on satellite before radar shows much, and say which ones are going, so the owner
doesn't have to stare at satellite while driving. Runs on the PC or Google Cloud, not the iPad.

**Owns:** `research/initiation-detector/`.

## Background
NOAA/CIMSS already runs LightningCast (satellite AI that predicts lightning, often 15–30 min ahead; v2 adds radar
reflectivity at −10 °C). Use it as the benchmark and learn from it; our angle is tracking individual towers near the owner's
target and sending a simple ping.

## Approach (proof of concept)
- Data: GOES-19 (GOES-East) ABI from AWS open data: CONUS every 5 min, mesoscale sectors every 1 min when over the
  area; GLM for first lightning; MRMS (reflectivity at −10 °C, echo tops, composite reflectivity) for first echoes.
- Detect and track cumulus objects in a target box: visible reflectance growth and texture, 10.3 µm cloud-top cooling
  rate, cloud-top temperature crossing thresholds, overshooting/bubbling signals; track each tower ID over time.
- Score each tower; when a tower's score crosses a threshold, log it and (later) send a ping via the engine:
  "Tower going up 25 mi SW of you".
- **Verification**: for past cases in ND/NE/SD (pick 10–20 days, including some busts), compare our first-tower time
  with MRMS first 35 dBZ at −10 °C, GLM first flash and LightningCast; report lead time, hits, misses, false alarms.
- Outputs: a notebook/report with charts, a command to run on a date, and a live mode for the current day.

## Done when
A report shows lead times on the case days, and the live mode prints alerts for a chosen box.
Could later become an AMS student poster.

## Status
**Built and tested on past days (December 23, 2026). Works, but not reliable enough to depend on.** Start with
`research/initiation-detector/README.md`.
- Test: 14 afternoons and 3 nights drawn by a rule written beforehand, no-storm days included. In daytime it caught 14 of 62
  new storms (typical lead 20 minutes), and 45 of 64 pings were false. 9 of the 14 catches were on one day.
- Changed from the plan: GOES-16 for days before April 7, 2025; places are corrected for cloud height; own tower tracking
  instead of `tobac`; no 0.5 km visible texture and no overshooting-top detection.
- Not done: the LightningCast comparison (its download needs a registered login, and there is no public archive). Not tried:
  pings through a running engine to a phone, and live mode on a real summer storm day.
