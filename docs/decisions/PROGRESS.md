# Swarm progress (spec 24)
Read this first after any interruption. Times are Central. Lead: one session; only the lead merges.

Started December 22, 7:35 PM. Hourly check-ins scheduled to 9:00 AM. Shared brief for agents: see "Rules for lanes".

| Lane | Branch | State | Next | Blocked on |
|---|---|---|---|---|
| 1A-1 alerts and radio | feat/24-1a-radio-winter | PR #41 reviewed and fixed, build green | merge | road check on GitHub (Geofabrik download) being re-run |
| 1A-2 dashboard, chase, reports | feat/24-1a-chase-winter | PR #44 reviewed, fixing 1 serious + 7 small | build, merge | – |
| 1B winter hazards, 511 | feat/08-winter-hazards | PR #43 reviewed, fixing 8 serious | re-review, merge | – |
| 1C road files | fix/24-1c-tiles | published files hold one road per tile (all states); fix in progress by lane 2B | merge, rebuild and publish all 6 states, check tile contents | fix |
| 1D independent review | – (wt-1d, wt-1d2) | #41, #43, #44 reviewed once | re-check #43 | fixes |
| 2A rest of spec 08 | feat/08b-map-hazards | waiting | start after 1B merges | 1B |
| 2B places | feat/09-map-places | running; paused for the 1C tile fix | PR | Stage 1 to merge |
| 2C tools | feat/10-map-tools | running | routing interface, PR | Stage 1 to merge |
| 2D icons | feat/24-icons | done, PR #39, build green | merge | Stage 1 |
| 2E core check (spec 27) | feat/27-core-check | not started | after 2C routing interface | 2C |
| 3A drift map | feat/17-drift-map | PR #45 open | December 23 run, report | – |
| 3B wrapped + HUD | feat/13-wrapped-hud | not started | start when Stage 1 is published | machine and usage |
| 3C initiation detector | feat/14-initiation-detector | not started | start when Stage 1 is published | machine and usage |
| 3D initiation timing | feat/15-initiation-timing | not started | start when Stage 1 is published | machine and usage |
| 3E damage finder | feat/16-damage-finder | not started | start when Stage 1 is published | machine and usage |
| 3F storm watch (spec 25) | feat/25-storm-watch | not started | start when Stage 1 is published | machine and usage |
| 3G trusted sources (spec 26) | feat/26-trusted-sources | not started | start when Stage 1 is published | machine and usage |

## Rules for lanes
One worktree per lane at /home/user/wt-<lane>. Follow CLAUDE.md, MERGING.md, TEST_STEPS.md, spec 24. Push at least
every 30 minutes. Never write the owner's name. Log decisions in docs/decisions/<lane>.md. Swift tests go through a
shared two-slot queue so lanes don't overload the machine.

## Log
- 7:35 PM: no earlier swarm work found. NWS had 20 Winter Storm Warnings and 2 Blizzard Warnings in the six states.
- 8:00 PM: specs 25, 26 and 27 were added to main while the swarm ran; added as lanes 3F, 3G, 2E.
- 8:35 PM: road map files found broken (one road per tile, since December 12). Iowa retry cancelled until fixed.
