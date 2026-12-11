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
4. Save the last good commit on `main` as the restore point branch `restore/wave-<N>-good`
   (`git push origin <sha>:refs/heads/restore/wave-<N>-good`; cloud sessions can't push tags).
5. Open a GitHub issue titled "Wave <N> is ready to test" with a plain-language summary of what's new and an
   **iPad test checklist** (what to tap, what should happen). Xavier reports problems there.
6. Update each merged spec's Status and `docs/PLAN.md` if anything changed.

## Status
_Run after each wave._
