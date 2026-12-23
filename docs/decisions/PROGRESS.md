# Swarm progress (spec 24)
Read this first after any interruption. Times are Central. Lead: one session; only the lead merges.

Started December 22, 7:35 PM. Hourly check-ins scheduled to 9:00 AM. Shared brief for agents: see "Rules for lanes".

| Lane | Branch | State | Next | Blocked on |
|---|---|---|---|---|
| 1A-1 alerts and radio | feat/24-1a-radio-winter | DONE: PR #41 merged, published in 0.3.66 | – | – |
| 1A-2 dashboard, chase, reports | feat/24-1a-chase-winter | PR #44 MERGED (874ba4a) | build on main must pass, comment on the PR | – |
| 1B winter hazards, 511 | feat/08-winter-hazards | PR #43 re-checked good; final SD age fix and merge of main | green build, merge, then Stage 1 done steps | – |
| 1C road files | fix/24-1c-tiles | PR #46: ND and NE test builds good; publishing all 6 states from the branch | re-run states that Geofabrik refuses, check tile contents, merge with [skip data] after #44 and #43 | – |
| 1D independent review | – (wt-1d, wt-1d2) | #41, #43, #44 reviewed once | re-check #43 | fixes |
| 2A rest of spec 08 | feat/08b-map-hazards | waiting | start after 1B merges | 1B |
| 2B places | feat/09-map-places | running; no Mac builds until Stage 1 ships | PR | Stage 1 |
| 2C tools | feat/10-map-tools | PR #47 (7611b9e): written, Linux tests pass, NEVER compiled on a Mac yet | after Stage 1: run Build iOS app on the branch, fix, independent review, merge with [skip data], then Data layers pipeline `routing`, states all, publish on | Stage 1 |
| 2D icons | feat/24-icons | done, PR #39, build green | merge | Stage 1 |
| 2E core check (spec 27) | feat/27-core-check | ready to start (routing interface is in ARCHITECTURE.md on feat/10-map-tools) | start when Stage 1 is published | – |
| 3A drift map | feat/17-drift-map | done, PR #45; picture sent to the owner | refresh with 06Z run at 2:15 AM (scheduled), merge after Stage 1 | – |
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
- 8:30 PM: #41 merged. Owner asked whether the radio should speak advisories and watches that are off by default (1A1-5); no answer yet, radio left as is.
- Note: road builds go red at random when a GitHub machine can't reach download.geofabrik.de. Re-run the failed job. Use [skip data] when merging main into a branch.
- After #43 and #47 merge: write the adapter from hazards to `RoadHazardProviding` (`MapToolsCenter.shared.hazardSources`), or every route says "Not checked" for closures.
- 8:45 PM: #43 and #44 review fixes pushed and being re-checked; storm builds waiting for GitHub Mac machines.
- 8:50 PM: 0.3.66 published (alerts and radio). #44 merged. After #43: publish check, branch restore/storm-ready, issue "Storm test: December 23", tell the owner.
- 9:00 PM: #44's build on main and #43's final build are queued for Macs. Road rebuild: ND failed, re-run it when MN ends. Storm issue text is drafted. Starting 2E, 3B, 3C now because no Stage 1 agent is running.
