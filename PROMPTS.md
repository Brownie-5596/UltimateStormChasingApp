# Prompts, in order

Each prompt below starts one Claude Code session (or one thread in a Claude Code Project). Copy the text in the box.
The details live in `docs/specs/`, so the prompts stay short.

## Where things stand (updated December 23)

| Prompt | What | Model, effort | Status |
|---|---|---|---|
| A–D | Wave 0: foundation, research sweep, media tools, guides | | ✅ Done |
| E–H | Wave 1: map engine, Feed › Local, background engine, Chase tab | | ✅ Done |
| T | Fixes from Wave 1 testing | Opus, high | ✅ Done |
| U | Tow-eye verdicts from owner's manuals | Opus, medium | ✅ Done |
| I–K | Wave 2: map roads, dashboard, radio additions | | ✅ Done |
| Integration | Wave 2 checklist and restore point | Opus, high | ✅ Done: restore point `restore/wave-2-good`, issue "Wave 2 is ready to test" |
| V | Nebraska road surfaces from NDOT county maps | Opus, high | ✅ Done: stopped after the proof (the maps are pictures, not lines) |
| W | State and county borders | Opus, medium | ✅ Done |
| **SWARM** | One prompt: storm-ready build, then L–S and X–Z all together | Opus, high | ✅ Done (December 23): storm version 0.3.90, restore point `restore/wave-3-good`, issues "Wave 3 is ready to test" and "Decisions to review" |
| L–N | Wave 3: map hazards; places, viewpoints, chaseability; map tools | Opus, high | ✅ Done by SWARM (#43, #54; #49; #47) |
| O | Chase Wrapped + HUD overlay | Opus, medium | ✅ Done by SWARM; not tried in Premiere or with a real chase |
| P–S | PC and cloud projects: initiation detector and timing, damage finder, drift map | P, R, S: Opus, high. Q: Opus, medium | ✅ Done by SWARM as research. The detector isn't reliable enough to depend on |
| X | Storm watch: turning storms, rotation trend, debris signatures | Opus, high | ✅ Done by SWARM as research. No part passed its test, so it's not in the app |
| Y | Trusted sources, damage watch, PC-to-iPad link (spec 26) | Opus, high | ✅ Done by SWARM (#61); not tried with your logins or Tailscale |
| Z | Core check: hail, echo tops, rotation, ways out (spec 27) | Opus, high | ✅ Done by SWARM (#55) |
| Next | Try it on the iPad with the issue "Wave 3 is ready to test", then fix what you find | | ⏳ You |

New prompts are added here and in the sections below as soon as their spec is written.

---

## Step 0: set up (by hand, once)

1. On GitHub, create a new **empty** repository named **`UltimateStormChasingApp`**. Make it **Public**: GitHub's
   Mac build machines are free and unlimited for public repos, while private repos only get a small monthly allowance
   and Mac minutes use it up fast. Nothing secret goes in the repo (keys and logins stay on your devices).
2. Upload this folder's files to it: on the repo page, **Add file → Upload files**, drag in everything from this folder
   (keep the `docs/` folder structure), and commit to `main`.
3. Make sure the Claude GitHub App can access the new repo (github.com/settings/installations → Claude → Repository
   access → add `UltimateStormChasingApp`).
4. In Claude Code (the Code tab, or claude.ai/code): if you see **Projects**, create a project with this repo and use
   the "Project coordinator" prompt at the bottom. If not, start one session per prompt below, with this repo selected.
5. Your original **stormRadio** repo is never touched. The new app installs as a separate app called "Ultimate Chase"
   (it needs its own app slot; when it does everything Storm Radio does, you can swap Storm Radio out).

**How to run the waves:** start the prompts in a wave together (2–3 at a time is plenty at first). Each session merges its own pull request when its build and tests pass, following `docs/MERGING.md` (every merge can be undone, and history is never rewritten). When a wave is finished, run the **Integration** prompt: it merges anything left open, checks the whole app, saves a restore point and opens a "ready to test" issue with an iPad checklist. Install the latest build, test, then start the next wave.

---

## Wave 0 (done and merged)

### A. Foundation
```
Read docs/RULES.md, docs/PLAN.md and docs/specs/00-foundation.md, then build spec 00.
This repo is a new app made from a COPY of my public repo Brownie-5596/stormRadio. Clone stormRadio read-only and
copy its files in; never push to or change stormRadio. Copy docs/RULES.md to CLAUDE.md at the repo root as the spec
says. Work on branch feat/00-foundation. Get the core tests passing on Linux and the iOS build green in GitHub
Actions (read the "Show compile errors" step and fix errors). Write docs/ARCHITECTURE.md carefully; every other
session builds from it. Open a pull request into main with the checklist from docs/RULES.md, including how I test it
on my iPad.
```

### B. Research sweep
```
Read docs/RULES.md, docs/PLAN.md and docs/specs/02-research-sweep.md, then do spec 02.
Don't write app code. Use subagents in parallel (one per group of specs) to research every spec in docs/specs/ and
write one file per spec in docs/research/ plus docs/research/SUMMARY.md, exactly as spec 02 describes. Check real
URLs, licenses, free limits and whether each source covers ND, SD, NE, MN, IA and KS. Work on branch
feat/02-research and open a pull request into main.
```

### C. Media tools (Windows PC)
```
Read docs/RULES.md, docs/PLAN.md and docs/specs/07-media-tools.md (and docs/research/07-media-tools.md if it
exists), then build spec 07 in tools/media/. Only edit tools/media/ (not tools/media/wrapped or tools/media/hud).
These run on my Windows PC: Python + ffmpeg + exiftool, each tool usable by double-clicking a .bat or one command.
Include tests on small generated sample clips. Write tools/media/README.md with plain setup steps for Windows.
Work on branch feat/07-media-tools and open a pull request into main.
```

### D. Guides content
```
Read docs/RULES.md and docs/specs/18-guides-content.md, then write the guides in docs/guides/ as spec 18 describes:
the recovery hookup guide built around my gear (kinetic rope, tow strap, soft shackle, receiver shackle mount, sand,
shovel, 2 traction boards) with a one-page quick card and a tow-eye lookup table, and the EF-scale damage indicator /
degree of damage field guide with a one-page checklist. Research carefully, be conservative on safety, use
public-domain or original wording, cite sources, and mark anything unverified. Work on branch feat/18-guides and
open a pull request into main.
```

---

## Wave 1 (done and merged)

### E. Map engine
```
One-time housekeeping first: make CLAUDE.md match docs/RULES.md (sessions now merge their own pull requests by
following docs/MERGING.md, and the privacy rules changed), and include it in your pull request.
Then read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/01-map-engine.md and docs/research/01-map-engine.md
(if it exists), then build spec 01. Replace the Map tab's Apple Maps screen with MapLibre Native (Swift Package),
keep everything the old map showed, add the imagery switcher (USGS Imagery default, Esri World Imagery with a key
I enter in Settings), the vector base map, the layer system other map modules will use, and the offline download
manager. Only edit App/Map/ and Packages/MapCore/ plus the one seam in the tab bar. Add a "Map layers" section to
docs/ARCHITECTURE.md. Work on branch feat/01-map-engine, get the iOS build green in Actions, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### F. Feed › Local
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/04-local-reports.md and docs/research/04-local-reports.md
(if it exists), then build spec 04: the Local section of the Feed tab (local reports with urgency ranking, duplicate
merging, muting, replay, map layer), the who-to-call card and the report formatter. If the background engine
(spec 05) isn't merged yet, stub its feed using the format in docs/specs/05-background-engine.md. Only edit
App/Features/Local/ and Packages/LocalCore/ (list any shared file you had to touch). Work on branch
feat/04-local-reports, get the iOS build green in Actions, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### G. Background engine
```
Read CLAUDE.md (or docs/RULES.md), docs/PLAN.md, docs/specs/05-background-engine.md and
docs/research/05-background-engine.md (if it exists), then build spec 05 in engine/. It runs on my Windows PC first
(Linux too): a slow, human-like logged-in browser watcher for X accounts and Facebook pages, plus Bluesky, email
alerts and RSS; a published JSON feed for the app (document the format in engine/FEED_FORMAT.md); and phone pings
through ntfy. No secrets in the repo: config goes in a git-ignored file with an example committed. Write
engine/README.md as plain step-by-step setup for me. Only edit engine/. Work on branch feat/05-engine and open a
pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### H. Chase tab
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/06-chase-tab.md and docs/research/06-chase-tab.md
(if it exists), then build spec 06: mark button (on-screen, Bluetooth shutter remote if iOS allows, Shortcut),
chase log with warnings-inside detection, decision journal, fuel/cost and Kestrel entry, exports, season view,
wind chill and recovery timers, recovery log with rope pull counter and tow-eye lookup, fatigue tracker, cell signal
logging, the guides reader and achievements. Keep Storm Radio's Chasers section working. Only edit
App/Features/Chase/ and Packages/ChaseLogCore/. Work on branch feat/06-chase-tab, get the iOS build green in Actions,
and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

---

## Fixes from Wave 1 testing (done and merged)

### T. Wave 1 fixes (Opus, effort high)
```
Read CLAUDE.md, docs/STORM_RADIO_NOTES.md, docs/PLAN.md, docs/ARCHITECTURE.md (especially "Map layers") and
docs/specs/20-wave1-fixes.md, then fix all nine items in spec 20, in order: the Chase/Dashboard section buttons under
the tab bar, the full-screen report card, local reports + marks + route on the main Map (removing Local's Apple Maps
screen), every NWS alert type on the map, alerts that survive api.weather.gov errors (retry, clearer message, IEM
backup), nearest station, your position without GPS, new report and mark icons (original designs, preview image in the
pull request), and faster close-up imagery. Only edit the folders spec 20 lists; list every shared file you touch.
Keep every radio test green. Work on branch feat/20-wave1-fixes, get the iOS build green in Actions, and open a pull
request. Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull
request yourself by following docs/MERGING.md.
```

### U. Tow-eye: can you pull them out with it? (Opus, effort medium)
```
Read CLAUDE.md, docs/specs/21-tow-eye-manuals.md, docs/guides/recovery/tow-eye-lookup.md and
docs/guides/recovery/recovery-hookup-guide.md, then do spec 21: give every vehicle in the tow-eye table a clear
verdict on whether its tow eye can be used to pull it out when stuck, what its owner's manual says (in your own words,
with the page), and a kinetic-rope line; add the missing common vehicles; and show the verdict in the lookup and in
the recovery log. Owner's manuals only, never guess. Only edit the files spec 21 lists. Work on branch
feat/21-tow-eye-manuals, get the iOS build green in Actions, and open a pull request. Write the iPad test steps the way
docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request yourself by following docs/MERGING.md.
```

---

## Wave 2 (done and merged)

### I. Map roads + data factory
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md (especially "Map layers"), docs/specs/03-map-roads.md and
docs/research/03-map-roads.md (if it exists), then build spec 03: the data/ pipeline framework (Python, per-state
PMTiles, GitHub Actions workflow, layers-<module> releases with a manifest) and the roads module: road type/surface
with transitions, speed limits, dead ends/gates/minimum maintenance, railroad crossings, bridges, river barriers,
stop sign and uncontrolled intersection alerts, my driven roads, my corrections, optional surface detection, and the
driving alerts. Start with ND and NE. Only edit data/, App/Features/MapRoads/ and Packages/RoadsCore/. Work on branch
feat/03-map-roads, run the pipeline so a real release exists, get the iOS build green, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### J. Dashboard
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/11-dashboard.md and docs/research/11-dashboard.md
(if it exists), then build spec 11: the weather-wall panels (inspired by weather.atmos.und.edu/weather-wall but
following my GPS or a picked region), modes, big-text mode, and the night & photo section (sprite finder, moon and
Milky Way, post-storm sky, structure light, lightning safety countdown). Keep the existing Products section working.
Only edit App/Features/Dashboard/ and Packages/DashboardCore/. Work on branch feat/11-dashboard, get the iOS build
green in Actions, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### K. Radio additions
```
Read CLAUDE.md, docs/STORM_RADIO_NOTES.md, docs/PLAN.md, docs/specs/12-radio-additions.md and
docs/research/12-radio-additions.md (if it exists), then build spec 12: new announcement types (ground blizzard,
first storm, close lightning, the shared driving-alerts category, fatigue reminders, urgent local reports) with the
same settings controls as existing types, plus storm-track ETAs, quiet hours, a widget, Live Activities and
"ahead and to your left" directions. Keep every existing radio behavior and test unchanged, including what spec 20
added to the alert download (quick retries after server errors, the IEM backup source, the map's all-alerts layer);
list every change you make in Packages/StormRadioCore. Work on branch feat/12-radio-additions, get the iOS build green, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

---

## Extras (anytime; they don't wait for a wave)

### V. Nebraska road surfaces from NDOT county maps (Opus, effort high)
```
Read CLAUDE.md, docs/specs/03-map-roads.md, docs/research/03-map-roads.md, data/README.md and
docs/specs/22-nebraska-county-maps.md, then do spec 22: read the Nebraska DOT county maps' road surface classes,
line them up with real coordinates, and feed them into the roads pipeline as a new Nebraska source. Start with the
three-county proof and stop if the maps are scanned pictures. Do the downloading in the Data layers workflow (cloud
sessions can't reach dot.nebraska.gov). Only edit the folders spec 22 lists. Work on branch feat/22-ne-county-maps,
get the workflow and any iOS build green, and open a pull request with the before and after numbers. Write the iPad
test steps the way docs/TEST_STEPS.md says. When everything passes, merge your pull request yourself by following
docs/MERGING.md.
```

### W. State and county borders (Opus, effort medium)
```
Read CLAUDE.md, docs/ARCHITECTURE.md (especially "Map layers"), data/README.md and docs/specs/23-map-borders.md,
then do spec 23: state and county lines for all 50 states that show at every zoom and stay visible over satellite
imagery, a Borders section in Layers with on/off, thickness, opacity, color, dashed and outline controls (also used
for the NWS alerts layer), and no doubled state lines from the base map. Only edit the folders spec 23 lists; list
every shared file you touch. Work on branch feat/23-map-borders, get the iOS build green in Actions, and open a pull
request. Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull
request yourself by following docs/MERGING.md.
```

---

## SWARM: everything that's left, in one session (Opus, effort high)
```
Read CLAUDE.md, docs/MERGING.md, docs/TEST_STEPS.md, docs/PLAN.md, docs/ARCHITECTURE.md and docs/specs/24-swarm.md.
You are the lead. I'm explicitly asking you to use subagents: run spec 24 as a swarm, with as many in parallel as are
useful, each in its own git worktree and branch. A winter storm hits tomorrow, December 23, so finish Stage 1 (the
storm-ready build) first and tell me the moment it's published. Then keep going through Stages 2 and 3 and the Finish
steps. Only you merge, one pull request at a time, following docs/MERGING.md. Keep going without stopping to ask me:
when you or a subagent has a question, pick the best answer, log it in the decision log the way spec 24 says (question,
options, what you picked and why, assumptions, how sure, what you did), and continue. I'll review them all later. Stop
only for something big, as spec 24 defines it, and then stop only that lane and keep the rest running. This runs overnight and
will hit the five-hour limit, so set up the check-ins in "Running overnight" before anything else. If earlier swarm
work exists, continue it instead of starting over. Privacy check: my first name is <TYPE YOUR FIRST NAME HERE>. Never
write it anywhere on GitHub, and tell every subagent the same.
```

---

## Wave 3 (covered by SWARM; use these only to run one piece by itself)

### L. Map hazards
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/08-map-hazards.md and docs/research/08-map-hazards.md
(if it exists), then build spec 08: mud risk, flood-prone spots and low-water crossings, hydroplaning, deer zones,
black ice (bridges first), 511 for ND/SD/NE/MN/IA/KS with cameras, best-effort stuck drivers, drifting/ground
blizzard, whiteout escape, and the driving alerts. Use the data/ pipeline framework for any built layers. Only edit
App/Features/MapHazards/, Packages/HazardsCore/ and data/pipelines/hazards/. Work on branch feat/08-map-hazards, get
the iOS build green, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### M. Map places, viewpoints, chaseability
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/09-map-places.md and docs/research/09-map-places.md
(if it exists), then build spec 09: gas stations (pay-at-pump, 24 h, my marks, last-gas warning), hail shelters with
clearance for my truck, bridges/overpasses, pull-off spots, the viewpoint finder (elevation + tree cover) and the
chaseability map. Heavy processing can run on my PC or Google Cloud with the same script. Only edit
App/Features/MapPlaces/, Packages/PlacesCore/ and data/pipelines/places/. Work on branch feat/09-map-places and open a
pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### N. Map tools
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md, docs/specs/10-map-tools.md and docs/research/10-map-tools.md
(if it exists), then build spec 10: escape check, intercept calculator (road speeds, sunset, fuel), storm-side check,
chaser traffic density with nearby livestreams, and the cell signal layer with dead zones ahead. Routing must work
offline. Only edit App/Features/MapTools/ and Packages/MapToolsCore/. Work on branch feat/10-map-tools, get the iOS
build green, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

---

## Anytime (PC / cloud projects; best after the research sweep is merged)

### O. Chase Wrapped + HUD overlay
```
Read docs/RULES.md (or CLAUDE.md), docs/specs/13-wrapped-and-hud.md and docs/research/13-wrapped-and-hud.md (if it
exists), then build spec 13 in tools/media/wrapped/ and tools/media/hud/ for my Windows PC. Read my repo
Brownie-5596/stormChaseRadarOutput to reuse its approach, but don't change it. If the chase export format from
spec 06 isn't merged yet, define a sample export file and build against it. Work on branch feat/13-wrapped-hud and
open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### P. Storm initiation detector (proof of concept)
```
Read docs/RULES.md (or CLAUDE.md), docs/specs/14-initiation-detector.md and docs/research/14-initiation-detector.md
(if it exists), then build the spec 14 proof of concept in research/initiation-detector/ (Python, GOES-19 and MRMS
from AWS open data, GLM, LightningCast as the benchmark). Pick 10–20 past case days in ND/NE/SD, run the verification,
and write the results report with charts. Work on branch feat/14-initiation-detector and open a pull request with
the findings summarized in plain language.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### Q. Initiation timing
```
Read docs/RULES.md (or CLAUDE.md), docs/specs/15-initiation-timing.md and docs/research/15-initiation-timing.md
(if it exists), then build spec 15 in research/initiation-timing/: compare when HRRR, RRFS, NAM 3 km and free
ensembles start storms over a target box, with the run-to-run trend, as a chart and a small JSON. Work on branch
feat/15-initiation-timing and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### R. Damage finder (proof of concept)
```
Read docs/RULES.md (or CLAUDE.md), docs/specs/16-damage-finder.md and docs/research/16-damage-finder.md (if it
exists), then build the spec 16 proof of concept in research/damage-finder/: rotation tracks, MESH, radar velocity,
report clusters, satellite change detection and the hail ground-truth finder, producing a ranked "go check" list and a
map file. Test it on 3+ past Plains events and compare with the NWS surveys. Work on branch feat/16-damage-finder and
open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### S. Snow driftability + drift map
```
Read docs/RULES.md (or CLAUDE.md), docs/specs/17-drift-map.md and docs/research/17-drift-map.md (if it exists), then
build spec 17 in research/drift-map/: the driftability grid, per-road drift risk from snowpack, wind, WSSI and open
upwind fetch, and the ground blizzard feed item. Verify on a few past Red River Valley ground blizzards. Work on
branch feat/17-drift-map and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### X. Storm watch: turning storms, rotation trend, debris signatures (proof of concept)
```
Read CLAUDE.md, docs/specs/25-storm-watch.md, docs/specs/16-damage-finder.md and docs/research/11, 12, 14 and 16, then
build the spec 25 proof of concept in research/storm-watch/: the turn detector, the rotation trend and the debris
signature finder, verified on at least 15 past Plains days including null cases. Say plainly which parts work and which
don't. Work on branch feat/25-storm-watch and open a pull request. When the tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### Y. Trusted sources, damage watch, PC-to-iPad link
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md and docs/specs/26-trusted-sources.md, then build that spec. Extend what's already built.
Only edit the folders it owns. Work on branch feat/26-trusted-sources, get tests and any iOS build green, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

### Z. Core check
```
Read CLAUDE.md, docs/PLAN.md, docs/ARCHITECTURE.md and docs/specs/27-core-check.md, then build that spec. Extend what's already built.
Only edit the folders it owns. Work on branch feat/27-core-check, get tests and any iOS build green, and open a pull request.
Write the iPad test steps the way docs/TEST_STEPS.md says. When the build and tests pass, merge your pull request
yourself by following docs/MERGING.md.
```

---

## Integration (after each wave)
```
Read CLAUDE.md, docs/MERGING.md, docs/PLAN.md and docs/specs/99-integration.md, then do spec 99 for wave <N>:
merge any pull requests the sessions left open (fixing conflicts and builds, following docs/MERGING.md), check that
main builds and the app works as a whole (radio keeps talking while the scanner plays and tabs switch), save the
restore point branch restore/wave-<N>-good, and open a GitHub issue "Wave <N> is ready to test" with a plain-language summary and
an iPad test checklist. Privacy check: my first name is <TYPE YOUR FIRST NAME HERE>. Make sure it appears nowhere
in the repo's files or in pull request and issue text, and never write it anywhere on GitHub.
```

---

## Project coordinator (only if you use Claude Code Projects)
Paste this as the first message in the project:
```
This project builds the app described in docs/PLAN.md, one module per thread. Rules for every thread are in
CLAUDE.md, docs/RULES.md and docs/MERGING.md (threads merge their own pull requests by following docs/MERGING.md).
PROMPTS.md has the exact prompt for each thread, grouped in waves; Wave 0 is done. Run at most 3 app threads at
once. When every thread in a wave has finished, start an Integration thread for that wave. Ask me before starting
each new wave and before starting the "Anytime" threads (O–S). Never change my other repos (stormRadio,
stormChaseRadarOutput).
```
