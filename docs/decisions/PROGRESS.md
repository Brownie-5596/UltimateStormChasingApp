# Swarm progress (spec 24)
Read this first after any interruption. Times are Central. Lead: one session; only the lead merges.

Started December 22, 7:35 PM. Hourly check-ins scheduled to 9:00 AM. Shared brief for agents: see "Rules for lanes".

| Lane | Branch | State | Next | Blocked on |
|---|---|---|---|---|
| 1A-1 alerts and radio | feat/24-1a-radio-winter | PR #41 open, in review by 1D | build, fix findings, merge | review |
| 1A-2 dashboard, chase, reports | feat/24-1a-chase-winter | running | PR | – |
| 1B winter hazards, 511 | feat/08-winter-hazards | running | PR | – |
| 1C road files SD MN IA KS | fix/24-1c-iowa-roads (PR #42 merged) | SD, MN, KS published; IA and KS rebuilding (run 51221948216) | check release and manifest | – |
| 1D independent review | – (wt-1d) | reviewing #41 | then 1A-2, 1B | – |
| 2A rest of spec 08 | feat/08b-map-hazards | waiting | start after 1B merges | 1B |
| 2B places | feat/09-map-places | running | PR | Stage 1 to merge |
| 2C tools | feat/10-map-tools | running | routing interface, PR | Stage 1 to merge |
| 2D icons | feat/24-icons | done, PR #39, build green | merge | Stage 1 |
| 2E core check (spec 27) | feat/27-core-check | not started | after 2C routing interface | 2C |
| 3A drift map | feat/17-drift-map | running | December 23 run | – |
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
