# 24 — Swarm: storm-ready first, then everything that's left

**Goal:** one lead session runs many subagents. First get a tested build ready for the winter storm on
**December 23, 2026**. Then finish as much of the remaining plan as possible, without ever breaking `main`.

If time or usage runs out, what's finished must already be merged and usable. That's why the order matters.

## Rules for the lead
- You coordinate, review and merge. Subagents build. Don't build a whole module yourself.
- **One git worktree and one branch per agent** (`git worktree add ../wt-<lane> -b <branch> origin/main`). Agents
  share a disk, so two agents must never work in the same checkout.
- Give each agent its spec, its research file, the folders it owns, `CLAUDE.md`, `docs/MERGING.md` and
  `docs/TEST_STEPS.md`. Tell it to commit and push often, so nothing is lost if it stops.
- Run every lane that isn't waiting on another at the same time. When one finishes, start the next. If the session
  caps how many agents run at once, follow the lane order below.
- **Only the lead merges**, one pull request at a time, following `docs/MERGING.md`: green build, passing tests, clean
  merge. After each merge, check the build on `main` before the next one. Revert right away if it breaks.
- Mac build machines are limited. Agents run `swift test` on Linux until it passes, then push for an iOS build. They
  don't push every small edit. A build cancelled because no machine was free is re-run, not "fixed".
- Expected shared-file conflicts: `App/Modules/AppModules.swift` and `project.yml`. Keep both sides.
- **Keep going.** Don't pause for questions, progress check-ins or approval between stages. Answer the question
  yourself, log it (see "Decision log") and continue. Stop only for something big (see "What counts as big").
- Report honestly. "Built but not tried on a real iPad" is not "tested". Never show made-up or sample data as live.
- Never change the original radio repo or the radar overlay repo. Never write the owner's name on GitHub.

## Running overnight
The owner is asleep and the session will hit its five-hour usage limit at least once. Plan for being cut off at any time.
- **Wake yourself up.** Before starting any lane, if this session has a tool that sends a message back into it later
  (for example `send_later`), schedule hourly check-ins from now until 9 AM Central: "Check the swarm: read
  `docs/decisions/PROGRESS.md`, open pull requests and branches, restart any lane that stopped, and continue spec 24."
  Schedule them all up front, because a check-in due while the limit is on may not run. When one arrives and work is
  already going, just carry on. Cancel what's left once everything is finished. If there's no such tool, say so in your
  first message.
- **Agents push at least every 30 minutes** of work, even unfinished work, to their own branch. Unpushed work can be lost.
- **Keep `docs/decisions/PROGRESS.md` current** on the branch `swarm/progress`: each lane's branch, state, what's next
  and what it's blocked on. Read that branch first after any interruption.
- **Don't use paid usage credits** and never use the owner's one-time limit reset. That's his to decide.
- After a cutoff, storm work comes first again if Stage 1 isn't published.

## Decision log
Every question an agent would have asked the owner, and every assumption that changes what he sees or how something
works, gets logged when it's made, not from memory at the end. Skip routine coding choices he'd have no opinion on.

- Each lane writes its own file, `docs/decisions/<lane>.md` (for example `1B.md`), so agents never conflict. It merges
  with that lane's pull request.
- One entry per decision, in plain words:
  - **Number and title** (`1B-3: Which 511 cameras show by default`)
  - **Question:** what it would have asked
  - **Options:** the real choices
  - **What I picked, and why**
  - **Assumptions:** what it took to be true without being able to check
  - **How sure:** high, medium or low
  - **What I did:** the change, with the pull request number and where to see it in the app
  - **To change it:** what switching would take (a setting, a small fix, or a rebuild)
- The lead keeps `docs/decisions/README.md`: a summary table of every entry, with the ones most worth the owner's time
  first (low confidence, hard to change, or very visible). After Stage 1 and at the Finish, the lead opens or updates
  one issue, **"Decisions to review"**, with that table and a checkbox for each entry.
- An entry saying "I skipped this" or "I couldn't check this" is as important as a choice. Log those too.

## What counts as big (stop and ask)
- It can't be undone, or could lose the owner's data, settings or chase logs.
- It costs money, or needs a password, key, login or an agreement accepted in his name.
- It would break or change how the radio speaks warnings, or leave out a safety alert.
- It would expose private information (his name, location, keys).
- It means dropping a whole feature, or a redesign that would make him redo work.
- `main` is broken and reverting didn't fix it.

When that happens, stop **only the affected lane**. Log it, tell the owner clearly what's needed with a recommendation,
and keep every other lane running. Everything else: decide, log, continue.

## Stage 1: storm-ready build (do this before anything else is merged)

| Lane | Work | Owns |
|---|---|---|
| 1A | **Winter check of what's already in the app.** Trace and test each path against live data: every winter alert type on the map and spoken by the radio, ground blizzard announcements, storm reports, WSSI and the Winter mode on the Dashboard, wind chill timer and nearest station, recovery timer and log, chase log and marks, position without GPS, quiet hours not silencing warnings, behavior with no signal. Fix what's broken, with a test for each fix. | Bug fixes only, in any module; list every file |
| 1B | **Winter half of spec 08:** 511 closures, travel advisories, road conditions, crashes and cameras; black ice (bridges first); drifting and ground blizzard areas; whiteout escape; stuck drivers (best effort); "road closed ahead" and "black ice likely on the bridge ahead". ND, NE, SD and MN first, then IA and KS. | Spec 08's folders |
| 1C | **Road files for SD, MN, IA and KS.** Run the **Data layers** workflow (pipeline `roads`, publish on), once. If the OpenStreetMap server refuses, wait and retry later instead of repeating. Check that each new file is in the release and its manifest. | `data/pipelines/roads/` fixes only |
| 1D | **Independent review.** An agent that built none of it reads the Stage 1 changes looking for crashes, wrong units or times, stale data shown as current, missed alerts, and anything that stops the radio. | Review only |

**Stage 1 is done when** 1A and 1B are merged, 1D's serious findings are fixed, and the build on `main` is green and
published to `latest`. If one 511 state or layer is holding things up, leave it out, say so, and ship the rest. Then:
1. Save the commit as the branch `restore/storm-ready`.
2. Open the issue **"Storm test: December 23"** (contents below) and tell the owner it's ready, with the version number.

### The storm test issue
- The version to install, and a reminder to install and open it at home on Wi-Fi before the storm: apps signed with a
  free Apple ID stop opening after 7 days.
- **Before you leave** (Wi-Fi): permissions, radio profile on GPS, map files and saved areas for the states he'll be
  in, the map layers to turn on, a sound check.
- **During the storm:** at most 10 short checks, most important first, each doable while parked.
- **After:** what to screenshot and write down for anything that failed (time, screen, what he expected).
- What's known not to work, and which data sources were down when checked.
- App data can be late or wrong. The state 511 site and the N W S decide whether to travel; the app doesn't.

## Stage 2: the rest of the app
Start these while Stage 1 runs, but don't merge them until Stage 1 is done.

| Lane | Work | Branch |
|---|---|---|
| 2A | Rest of spec 08: mud, flood spots and low-water crossings, hydroplaning, deer zones, their driving alerts. Starts after 1B is merged (same folders). | `feat/08b-map-hazards` |
| 2B | Spec 09: places, viewpoints, chaseability | `feat/09-map-places` |
| 2C | Spec 10: escape check, intercept, storm side, chaser traffic, cell signal, offline routing. Build against spec 08's interface until 2A is merged. | `feat/10-map-tools` |
| 2E | Spec 27: core check. Starts after 2C's routing interface exists. | `feat/27-core-check` |
| 2D | Icons: use Apple's built-in `tornado` symbol for tornado. Redraw funnel (just a thin wiggly funnel), shelf cloud and structure as original designs; the owner disliked the current ones. Put a preview image in the pull request. | `feat/24-icons` |

## Stage 3: PC and cloud projects
These don't touch the app, so they can run and merge at any time once Stage 1 has enough agents.

| Lane | Work | Branch |
|---|---|---|
| 3A | Spec 17: driftability and drift map. Start first; run it for December 23 if it's ready in time. | `feat/17-drift-map` |
| 3B | Spec 13: Chase Wrapped and HUD overlay | `feat/13-wrapped-hud` |
| 3C | Spec 14: storm initiation detector | `feat/14-initiation-detector` |
| 3D | Spec 15: initiation timing | `feat/15-initiation-timing` |
| 3E | Spec 16: damage finder | `feat/16-damage-finder` |
| 3F | Spec 25: storm watch (turning storms, rotation trend, debris signatures). Added after the swarm started; feeds spec 16. | `feat/25-storm-watch` |
| 3G | Spec 26: trusted sources, damage watch, and the PC-to-iPad link. Touches the app's Feed › Local, so its app part merges like a Stage 2 lane. ND and NE sources first. | `feat/26-trusted-sources` |

If a data source can't be reached from the session, do that download in GitHub Actions. If that fails too, finish the
code and tests, and say plainly that the real-data run hasn't happened. Never invent results.

## Finish
1. Run spec 99 as wave 3: whole-app check, privacy check, `restore/wave-3-good`, and the issue "Wave 3 is ready to test".
2. Update the status table in `PROMPTS.md` and each spec's Status.
3. Finish the "Decisions to review" issue.
4. Final report to the owner, in plain words: what's merged, what isn't and why, what's untested, what he must do by
   hand, and which version to install.

**If the session stops early:** a new session given the same prompt reads the open branches, pull requests and issues,
works out what's done, and continues from there. Don't start over.

## Status
**Done (December 23, 2026).** Every lane is merged; nothing has been tried on an iPad yet.
- Stage 1, the storm-ready build, was published first as 0.3.73 (branch `restore/storm-ready`), then with safety
  fixes as **0.3.90** (branch `restore/storm-ready-0.3.90`).
- Stages 2 and 3 followed the same night. What each lane did is in its spec's Status and its decision log.
- Every choice is in `docs/decisions/README.md` and the issue "Decisions to review".
- The whole-app check is in spec 99's Status.
