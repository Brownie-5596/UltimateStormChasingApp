# 99 — Integration (run after each wave)

**Goal:** after each wave, make sure everything is merged into `main`, `main` builds, the app works as a whole, and
there's a restore point. Sessions merge their own pull requests (see `docs/MERGING.md`); this session handles what
they left open and checks the whole app.

## Steps
1. List open pull requests (`gh api "repos/Brownie-5596/UltimateStormChasingApp/pulls?state=open"`). Read the comments
   on any a session left open, and why.
2. For each one, in dependency order (see `docs/PLAN.md`): bring it up to date with `main`, fix conflicts (keep every
   module's registration in shared files), fix the build, and merge it following `docs/MERGING.md`.
3. Check `main` as a whole: all package tests and Python tests pass; the iOS build on `main` passed and a `latest`
   release exists; radio still talks with the scanner playing while switching tabs; settings import; offline map with
   downloaded layers (once they exist); no secrets in the repo. Fix anything broken through a pull request.
   **Privacy check:** make sure `CLAUDE.md` matches `docs/RULES.md` (including the privacy rules), and search every
   file on `main`, and the titles and descriptions of this wave's pull requests and issues, for the owner's personal
   name (the Integration prompt tells you the name; never write it in the repo or anywhere on GitHub). Replace any you find with
   "the owner" or "you" (pull request and issue text can be edited with `gh api -X PATCH`).
4. Save the last good commit on `main` as the restore point branch `restore/wave-<N>-good`
   (`git push origin <sha>:refs/heads/restore/wave-<N>-good`; cloud sessions can't push tags).
5. Open a GitHub issue titled "Wave <N> is ready to test" with a plain-language summary of what's new and an
   **iPad test checklist** written the way `docs/TEST_STEPS.md` says: every step starts at the tab bar, lists each
   tap with the exact button name and where it is on screen, and says what should happen. Check each path in the code. The owner reports problems there.
6. Update each merged spec's Status and `docs/PLAN.md` if anything changed.
7. Update the "Where things stand" table at the top of `PROMPTS.md`: mark this wave's prompts done and say what's next.

## Status
_Run after each wave._

**Wave 3 (December 23, 2026), run by the swarm (spec 24).**
- Open pull requests: none. Merged: #39, #41 to #50, #53 to #64 (#47 and #61 went in with #55; #57 and #60 with #56).
- `main` builds and the `latest` release was published from it. Map files for all six states are in `layers-roads`,
  `layers-routing`, `layers-places` and `layers-hazards`.
- Tests on Linux: every Swift package passes, plus the Python tests in `data/`, `engine/`, `tools/media/` and `research/`.
- Whole app, checked by an independent agent in the code and in simulated drives: no new audio session calls; all 428
  warnings in an overloaded simulation were read to the end; a 0.3.90 settings file and a Storm Radio one load without
  losing anything; no secrets in the repo.
- Found and fixed (#64): routes ignored water the owner had marked; map presets turned off some safety alerts; a core check
  cut off local reports; map files were read several at once after a download.
- Left as it was: blizzard and snow squall warnings wait for the message being read.
- Privacy: no file, pull request, issue, comment or commit from this wave has the owner's name. Public place data has a
  town and a street with the same name; those stay.
- Restore point: `restore/wave-3-good`. Test checklist: the issue "Wave 3 is ready to test". Nothing was tried on an iPad.

**Wave 2 (December 15, 2026).**
- Open pull requests: none. Every wave 2 session (specs 03, 11, 12), the wave 1 fixes (20, 21) and the anytime specs
  (22, 23) merged their own pull requests.
- `main` builds: the iOS build passed on fe0beb2 (the last commit that changed the app; later commits are docs only),
  and the `latest` release was published from it. The `layers-roads` release has North Dakota and Nebraska.
- Tests on Linux: every Swift package passes, plus the Python tests in `engine/`, `data/` and `tools/media/`.
- Whole app, checked in the code: the scanner and the voice belong to the app, not to a tab, so switching tabs doesn't
  stop them; the scanner holds the audio session while it plays; wave 2 added only spec 12's queue hook to the voice
  and no new audio session calls. Every new module's settings go through the merge-onto-defaults path, and
  Import / export settings still takes Storm Radio files. No secrets in the repo.
- Privacy: `CLAUDE.md`'s pull request checklist was behind `docs/RULES.md` (the `docs/TEST_STEPS.md` rule); fixed. No
  file, pull request, issue or comment has the owner's name. Two old commit messages from December 11 do; they can't
  be changed without rewriting `main`'s history, which `docs/MERGING.md` forbids, so they were left and reported to
  the owner.
- Restore point: `restore/wave-2-good`. Test checklist: the issue "Wave 2 is ready to test".
