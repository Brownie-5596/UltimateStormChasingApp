# 99 — Integration (run after each wave)

**Goal:** merge the wave's pull requests into `main`, fix conflicts and breakage, and get a build Xavier can install.

## Steps
1. List open pull requests. For each, in dependency order (see `docs/PLAN.md`): read its description, check it stayed
   in its own folders, review "Shared files touched".
2. Merge one at a time into an integration branch `integrate/wave-N`; after each merge run `swift test` for every
   package and Python tests for touched folders; push and let the iOS build run; fix compile errors.
3. Resolve shared-file conflicts (tab bar, settings, ChaseKit, map layer registry) carefully, keeping every module's
   registration.
4. Check the app as a whole: radio still talks with scanner playing while switching tabs; settings import; offline
   map with downloaded layers; no secrets in the repo.
5. Open one pull request `integrate/wave-N → main` with a plain-language summary and an **iPad test checklist** (what
   to tap, what should happen). After Xavier approves and it merges, `main` publishes the new `latest` build.
6. Update each merged spec's Status and `docs/PLAN.md` if anything changed.

## Status
_Run after each wave._
