# Swarm progress (spec 24)
Read this first after any interruption. Times are Central. Lead: one session; only the lead merges.

Started December 22, 7:35 PM. Hourly check-ins scheduled to 9:00 AM. Shared brief for agents: see "Rules for lanes".

| Lane | Branch | State | Next | Blocked on |
|---|---|---|---|---|
| 1A-1 alerts and radio | feat/24-1a-radio-winter | running | PR | – |
| 1A-2 dashboard, chase, reports | feat/24-1a-chase-winter | running | PR | – |
| 1B winter hazards, 511 | feat/08-winter-hazards | running | PR | – |
| 1C road files SD MN IA KS | (Actions run 51219583305 on main) | running | check release and manifest | – |
| 1D independent review | – | waiting | review 1A, 1B | 1A, 1B PRs |
| 2A rest of spec 08 | feat/08b-map-hazards | waiting | start after 1B merges | 1B |
| 2B places | feat/09-map-places | not started | start when 1A PRs are open | machine and usage |
| 2C tools | feat/10-map-tools | not started | start when 1A PRs are open | machine and usage |
| 2D icons | feat/24-icons | running | PR (merge after Stage 1) | Stage 1 |
| 3A drift map | feat/17-drift-map | running | December 23 run | – |
| 3B wrapped + HUD | feat/13-wrapped-hud | not started | with 2B, 2C | machine and usage |
| 3C initiation detector | feat/14-initiation-detector | not started | with 2B, 2C | machine and usage |
| 3D initiation timing | feat/15-initiation-timing | not started | with 2B, 2C | machine and usage |
| 3E damage finder | feat/16-damage-finder | not started | with 2B, 2C | machine and usage |

## Rules for lanes
One worktree per lane at /home/user/wt-<lane>. Follow CLAUDE.md, MERGING.md, TEST_STEPS.md, spec 24. Push at least
every 30 minutes. Never write the owner's name. Log decisions in docs/decisions/<lane>.md. Swift tests go through a
shared two-slot queue so lanes don't overload the machine.

## Log
- 7:35 PM: no earlier swarm work found. NWS had 20 Winter Storm Warnings and 2 Blizzard Warnings in the six states.
