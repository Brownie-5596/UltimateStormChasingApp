# Swarm progress (spec 24)
Read this first after any interruption. Times are Central. Lead: one session; only the lead merges.

Started December 22, 7:35 PM. Hourly check-ins scheduled to 9:00 AM. Shared brief for agents: see "Rules for lanes".

| Lane | Branch | State | Next | Blocked on |
|---|---|---|---|---|
| 1A-1 alerts and radio | feat/24-1a-radio-winter | DONE: PR #41 merged, published in 0.3.66 | – | – |
| 1A-2 dashboard, chase, reports | feat/24-1a-chase-winter | DONE: PR #44 merged, published in 0.3.70 | – | – |
| 1B winter hazards, 511 | feat/08-winter-hazards | PR #43 MERGED (b9c67fe) | build on main must pass, then the Stage 1 done steps, comment on the PR | – |
| 1C road files | fix/24-1c-tiles | all 6 states published and contents checked; PR #46 open | merge with [skip data] after Stage 1 | – |
| 1D independent review | – (wt-1d, wt-1d2) | #41, #43, #44 reviewed once | re-check #43 | fixes |
| 2A rest of spec 08 | feat/08b-map-hazards | running | draft PR, Mac build after Stage 1 | – |
| 2B places | feat/09-map-places | PR #49 (811388d) written, ND and NE files published; being reviewed | merge main in, Mac build, merge with [skip data] | Stage 1 |
| 2C tools | feat/10-map-tools | PR #47: Linux tests pass, NEVER compiled on a Mac; now adding the hazards connection | after Stage 1: Mac build, independent review, merge with [skip data], then Data layers pipeline `routing`, states all, publish on | Stage 1 |
| 2D icons | feat/24-icons | done, PR #39, build green | merge | Stage 1 |
| 2E core check (spec 27) | feat/27-core-check | written (9835f44), Linux tests pass, NEVER compiled on a Mac, no PR yet; built on #47 | after #47 merges: Mac build, PR, review | #47 |
| 3A drift map | feat/17-drift-map | done, PR #45; picture sent to the owner | refresh with 06Z run at 2:15 AM (scheduled), merge after Stage 1 | – |
| 3B wrapped + HUD | feat/13-wrapped-hud | done, PR #50 (9cff669) | merge after Stage 1 | Stage 1 |
| 3C initiation detector | feat/14-initiation-detector | running | PR | – |
| 3D initiation timing | feat/15-initiation-timing | running | PR | – |
| 3E damage finder | feat/16-damage-finder | running | PR | – |
| 3F storm watch (spec 25) | feat/25-storm-watch | running | PR | – |
| 3G trusted sources (spec 26) | feat/26-trusted-sources | not started | start when Stage 1 is published | machine and usage |

## Rules for lanes
One worktree per lane at /home/user/wt-<lane>. Follow CLAUDE.md, MERGING.md, TEST_STEPS.md, spec 24. Push at least
every 30 minutes. Never write the owner's name. Log decisions in docs/decisions/<lane>.md. Swift tests go through a
shared two-slot queue so lanes don't overload the machine.

## Log
- 7:35 PM: no earlier swarm work found. NWS had 20 Winter Storm Warnings and 2 Blizzard Warnings in the six states.
- 8:00 PM: specs 25, 26 and 27 were added to main while the swarm ran; added as lanes 3F, 3G, 2E.
- 8:35 PM: road map files found broken (one road per tile, since December 12). Iowa retry cancelled until fixed.
- 8:30 PM: #41 merged. Owner asked whether the radio should speak advisories and watches that are off by default (1A1-5); no answer yet, radio left as is.
- Note: road builds go red at random when a GitHub machine can't reach download.geofabrik.de. Re-run the failed job. Use [skip data] when merging main into a branch.
- After #43 and #47 merge: write the adapter from hazards to `RoadHazardProviding` (`MapToolsCenter.shared.hazardSources`), or every route says "Not checked" for closures.
- 8:45 PM: #43 and #44 review fixes pushed and being re-checked; storm builds waiting for GitHub Mac machines.
- 8:50 PM: 0.3.66 published (alerts and radio). #44 merged. After #43: publish check, branch restore/storm-ready, issue "Storm test: December 23", tell the owner.
- 9:00 PM: #44's build on main and #43's final build are queued for Macs. Road rebuild: ND failed, re-run it when MN ends. Storm issue text is drafted. Starting 2E, 3B, 3C now because no Stage 1 agent is running.
- 9:20 PM: all six road files published and checked. #44 out as 0.3.70. #43 merged; its main build is the storm-ready one. PR #48 (fix/24-border-names) needs a Mac build after Stage 1.
- GitHub drops a Mac build after about 15 minutes without a free machine (shows as cancelled). Re-run it; it isn't a code error.
- 9:30 PM check-in: all lanes running except 3G (start when a slot frees). Storm build on main (run 51236812037) still waiting for a Mac.
