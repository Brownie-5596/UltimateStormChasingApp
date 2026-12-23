# Swarm progress (spec 24)
Read this first after any interruption. Times are Central. Lead: one session; only the lead merges.

Started December 22, 7:35 PM. Hourly check-ins scheduled to 9:00 AM. Shared brief for agents: see "Rules for lanes".

| Lane | Branch | State | Next | Blocked on |
|---|---|---|---|---|
| 1A-1 alerts and radio | feat/24-1a-radio-winter | DONE: PR #41 merged, published in 0.3.66 | – | – |
| 1A-2 dashboard, chase, reports | feat/24-1a-chase-winter | DONE: PR #44 merged, published in 0.3.70 | – | – |
| 1B winter hazards, 511 | feat/08-winter-hazards | DONE: PR #43 merged, published in 0.3.73 (STAGE 1 DONE, restore/storm-ready, issues #51 and #52) | – | – |
| 1C road files | fix/24-1c-tiles | DONE: PR #46 merged, all 6 states published and checked | – | – |
| 1D independent review | – | done for Stage 1 | – | – |
| 2A rest of spec 08 | feat/08b-map-hazards | PR #54: 6 serious fixed (45be89f); quieting the missing-file banner, rain offset, building hazard files for six states on GitHub | re-check, Mac build, merge with [skip data] | – |
| 2B places | feat/09-map-places | PR #49 MERGED (0a517b8); main build 51291244371 running; KS file build failed, being re-run | when main is green: comment, tell the owner the version | – |
| 2C tools | feat/10-map-tools | PR #47 re-reviewed: no dangerous route; last fixes being made (position when parked, tornado warning polygons) | Mac build, merge with [skip data], then Data layers pipeline routing, states all | – |
| 2D icons | feat/24-icons | DONE: #39 and #48 merged, published in 0.3.80 | – | – |
| 2E core check (spec 27) | feat/27-core-check | PR #55 safe, all fixes in (1383dea), Mac build 51288916779 queued | after #47: merge (needs main merged in and a green head) | #47 |
| 3A drift map | fix/17-drift-map-06z | DONE: PR #45 and #63 (06Z refresh) merged, picture sent | – | – |
| 3B wrapped + HUD | feat/13-wrapped-hud | DONE: PR #50 merged | – | – |
| 3C initiation detector | feat/14-initiation-detector | DONE: PR #59 merged (weak results) | – | – |
| 3D initiation timing | feat/15-initiation-timing | DONE: PR #53 merged; panel fix #57 rides in #56 | – | – |
| 3E damage finder | feat/16-damage-finder | DONE: PR #58 merged (ties with storm reports) | – | – |
| 3F storm watch (spec 25) | feat/25-storm-watch | DONE: PR #62 merged (155e8d5); no part passed its marks, nothing live | – | – |
| 3G trusted sources (spec 26) | feat/26-trusted-sources | PR #61 check 3: two ways a closure can vanish (r61/REVIEW3.md), being fixed with a random-order test | short check, one Mac build together with 2C and 2E if possible | – |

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
- 10:00 PM: STORM BUILD OUT, 0.3.73, owner told. #46, #45, #50, #53 merged.
- 3G waits for a free slot: the machine is full (load 13 on 4 cores).
- A push that only merges docs or data doesn't start a Mac build; start it by hand (build-ios.yml dispatch).
- 10:40 PM: release page moves past 0.3.73; the exact file was sent to the owner in chat. This session can't create releases.
- 1:15 AM: PR #56 (holds #57 and #60) merged (096edf3), main build green, published as 0.3.90. Owner told; issue #51 updated.
- 12:45 AM: 3G PR #61 (c9338f1) built, independent review running (report: scratchpad r61).
- 12:30 AM: five-hour limit reset; 2A, 2B, 2C, 2E restarted, 3G asked to go on.
- 11:55 PM: IEM archived warnings give only each warning's first version; live feed checked against N W S, fine, so the radio's backup isn't affected. 2E told to redo replay warnings.
