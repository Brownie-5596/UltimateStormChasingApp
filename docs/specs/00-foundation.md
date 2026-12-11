# 00 — Foundation

**Goal:** turn this repo into a working copy of Storm Radio with the new five-tab layout and the shared pieces every
other module plugs into, without changing the original Storm Radio repo.

**Owns:** everything at first. Afterwards: the tab bar (`App/ContentView` or equivalent), `Packages/ChaseKit/`,
`.github/workflows/`, `project.yml`, `docs/ARCHITECTURE.md`.

## Steps
1. **Copy Storm Radio in.** Clone the public repo `https://github.com/Brownie-5596/stormRadio` (read-only) and copy its
   files into this repo (no git history needed). Do not push anything to stormRadio.
   - Keep this repo's own `README.md`, `PROMPTS.md` and `docs/` files. Merge Storm Radio's README into this README as
     a "What the radio does" section instead of overwriting it.
   - Copy its `CLAUDE.md` to `docs/STORM_RADIO_NOTES.md` (it documents the radio engine and audio rules).
   - Copy `docs/RULES.md` to `CLAUDE.md` at the repo root, and add a short "Radio engine notes" pointer to
     `docs/STORM_RADIO_NOTES.md`.
2. **New identity** so it installs next to Storm Radio:
   - Bundle ID `com.ultimatestormchasing.app`; display name **"Ultimate Chase"** (short enough for the home screen;
     easy to change in `project.yml`).
   - New app icon placeholder (a simple storm/lightning mark is fine), new names in README and release notes.
   - Keep the Swift package name `StormRadioCore` (it is the radio engine).
3. **Release channel fix.** In the build workflow, only pushes to `main` publish to the `latest` release and the
   SideStore/AltStore source. Other branches build and upload a test `.ipa` artifact named after the branch, and do not
   touch any release. Update the app's update checker to this repo's release URL.
4. **Five tabs:** Radio | Feed | Map | Dashboard | Chase.
   - Radio: unchanged.
   - Feed: keep Storm Radio's segments and add a **Local** segment showing a placeholder ("Coming soon: local reports").
   - Map: keep the current Apple Maps screen for now (spec 01 replaces it). Leave a clear seam (one view to swap).
   - Dashboard: move Storm Radio's Products screen here as the first section; placeholder for panels.
   - Chase: move Storm Radio's Chasers screen here as a section ("Chasers"); placeholder section "My chase".
   - Make sure the iPad layout works in landscape and portrait.
5. **ChaseKit** (Linux-testable Swift package) with the shared pieces modules need:
   - `ModuleRegistry`: how a module adds a tab section, a settings page, a map layer (protocol only; spec 01 makes
     the map side real), and background jobs.
   - `ChaseSettings`: a settings branch for the new modules, stored next to Storm Radio's settings, decoded through
     the same merge-onto-defaults path. **Import a Storm Radio settings export** (keeps profiles and rules).
   - `TrackStore`: one shared GPS track (timestamped points) that the chase log, cell signal map and others read, so
     the app keeps one location stream.
   - `OfflineStore`: where downloaded files live, their size, age and a delete button.
   - `RemoteFeedClient`: reads small JSON feeds the background engine publishes (format defined in spec 05; stub it).
   - `ExportKit`: shared export of chase data (GPX, JSON, CSV) for the PC tools.
6. **`docs/ARCHITECTURE.md`**: the shared services above, how a module registers itself, folder ownership, naming,
   how settings and exports work. Other sessions build from this, so keep it short and exact.
7. Tests for ChaseKit; make sure Storm Radio's tests still pass; get the iOS build green in Actions.

## Done when
- The app builds in Actions, installs, and behaves exactly like Storm Radio on the Radio tab.
- The five tabs exist, with the moved screens and placeholders.
- A Storm Radio settings file imports.
- Branch pushes don't publish to `latest`.

## Status
**Done (branch `feat/00-foundation`), waiting for review and merge.**

- Storm Radio copied in from `Brownie-5596/stormRadio` at `60c0c05` (first commit is the unchanged copy, so the PR's
  second commit shows exactly what changed). Its `CLAUDE.md` is `docs/STORM_RADIO_NOTES.md` (with a "what changed"
  preface); `docs/RULES.md` is copied to `CLAUDE.md` with a "Radio engine notes" pointer; its README is merged into
  `README.md` as "What the radio does".
- Identity: bundle id `com.ultimatestormchasing.app`, display name "Ultimate Chase", Xcode target/product
  `UltimateChase` (`UltimateChase.ipa`), new placeholder icon (`tools/make_app_icon.py` redraws it).
- Release channel: only `main` publishes to `latest` + the SideStore/AltStore source; branches upload
  `UltimateChase-<branch>-build<run>` artifacts. `UpdateChecker` reads this repo. Version numbers are now `0.3.<run>`.
  CI now runs every package's tests and fails the build if any fail (Storm Radio's workflow ignored test failures).
- Five tabs with the moved screens and placeholders; Dashboard and Chase are registry-driven sectioned tabs.
- ChaseKit: `ModuleRegistry` + `JobScheduler`, `ChaseSettings` (+ per-module `ModuleSettings`, combined export,
  Storm Radio import), `TrackStore`, `OfflineStore`, `RemoteFeedClient`, `ExportKit`. 18 tests; Storm Radio's 99 still pass.
- Decisions made here (see `docs/ARCHITECTURE.md`):
  - Chase settings are a separate file `chase-settings.json` next to Storm Radio's untouched `settings.json`; module
    settings live under `modules["<id>"]` so modules never edit a shared struct.
  - The track records while radio monitoring is on (that's when the app has location).
  - Glance mode = Dynamic Type raised to accessibility sizes app-wide (Settings › Chasing › Big text while driving).
  - Remote feeds: one JSON envelope (`ultimate-chase-feed`), HTTP transport for now; spec 05 may add ntfy.
