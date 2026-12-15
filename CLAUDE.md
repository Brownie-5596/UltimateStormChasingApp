# Ultimate Storm Chasing App — rules for every coding session

> The foundation session (spec 00) copies this file to `CLAUDE.md` at the repo root so every later session loads it
> automatically. Until then, read it here.

Single-user, personal app for its owner, a storm chaser based in Grand Forks, ND and Omaha, NE (summers). He chases
within ~5 hours of either base (ND, SD, NE, MN, IA, KS and nearby), in a 2008 Nissan Titan, mostly alone, and uses
an **iPad Pro 13" (Wi-Fi only, on his phone's hotspot)** while chasing, plus an iPhone 16 Pro. He also chases winter
storms (heavy snow bands, ground blizzards) and helps stranded drivers.

This repo started as a **copy** of `Brownie-5596/stormRadio`. That original repo must **never** be changed by any
session here. Read it if you need to; never push to it.

## Radio engine notes
The radio (Storm Radio's engine and screens) is documented in [`docs/STORM_RADIO_NOTES.md`](docs/STORM_RADIO_NOTES.md):
StormRadioCore's files, the audio-session rules (never deactivate or reconfigure the session while the scanner plays),
settings (`SettingsIO.decode`), Data Saver, and CI gotchas. Read it before touching anything under
`Packages/StormRadioCore/` or Storm Radio's screens in `App/Views/` and `App/Services/`.

## Read first
1. `docs/PLAN.md` — the whole app, the tab layout, every module and the build order.
2. Your module's spec in `docs/specs/`.
3. `docs/research/<your spec file name>` if it exists (findings from the research sweep, spec 02). If the research
   changed a decision, follow the research and say so in your pull request.
4. `docs/ARCHITECTURE.md` (written by the foundation session) — shared services and how modules plug in.

## Working in parallel (most important rule)
Several sessions build different modules at the same time. To avoid stepping on each other:
- **Only edit the folders your spec says you own.** If you truly need a change in a shared file (tab bar, ChaseKit,
  map engine, settings), make the smallest possible change, list it under "Shared files touched" in your pull request,
  and never reformat or reorganize shared files.
- Work on your own branch (`feat/<spec-number>-<name>`) and open a pull request into `main` when done.
- **Merge your own pull request** when it's ready, following `docs/MERGING.md` exactly. If it isn't safe to merge,
  leave it open for the Integration session (spec 99) with a comment saying why.
- If something you depend on isn't merged yet, build against the interface described in `docs/ARCHITECTURE.md`
  and stub it, rather than building your own copy of it.

## Layout
```
App/                       SwiftUI iOS/iPadOS app (from Storm Radio), iOS 17+
  Features/<Module>/       each module's screens and app-side services (owned by one session)
  Map/                     the MapLibre map engine wrapper (owned by spec 01)
Packages/
  StormRadioCore/          the radio engine copied from Storm Radio (Linux-testable)
  ChaseKit/                shared, Linux-testable models and services (owned by spec 00, extend carefully)
  <Module>Core/            each module's Linux-testable logic, with tests
data/                      Python "data factory" that builds offline map layers: data/pipelines/<module>/
engine/                    Python background engine on the owner's PC or a small cloud server (spec 05)
tools/media/               Python tools for the Windows PC (footage, photos, posts)
research/                  proof-of-concept science projects (Python), one folder each
docs/                      PLAN, ARCHITECTURE, RULES, specs/, research/, guides/
```

## Build and test
- Logic goes in Swift packages that build and test on **Linux** (`swift test`). Keep MapLibre, UIKit and SwiftUI out
  of packages so they stay testable in cloud sessions.
- The iOS app only builds in **GitHub Actions** on a macOS runner (there is no Mac). Every push to a branch triggers a
  build; read the "Show compile errors" step and fix errors until the build passes.
- Only `main` publishes the installable app to the `latest` release. Branch builds upload a test `.ipa` artifact only.
- Python parts: Python 3.11+, a `requirements.txt` per folder, `pytest` tests, runnable on Windows and Linux.

## Product rules
- **iPad first** (landscape and portrait), still usable on iPhone. Big touch targets. A big-text glanceable mode for
  use while driving.
- **Works offline** wherever it can: cache what was last downloaded and show its age; downloadable regions for maps.
- **The radio never stops** when switching tabs or opening screens. Don't reconfigure or deactivate the audio session
  (see the rules in Storm Radio's notes, kept in `docs/STORM_RADIO_NOTES.md`).
- **Data Saver**: respect the existing data-saver settings; alerts are never slowed down.
- **Free only.** No paid APIs unless the spec says "optional key". Sideloaded with a free Apple ID: no push
  notifications, no CarPlay screen, no critical alerts, no paid entitlements. Phone pings go through **ntfy** (spec 05).
- **Settings**: Codable, always decoded through the lenient merge-onto-defaults path (the `SettingsIO` pattern from
  Storm Radio). New settings get defaults. The app can import a Storm Radio settings export.
- Keep spoken text TTS-friendly (no URLs; spell out letters like "N W S").
- Plain-language UI text. The owner is a meteorology student; weather jargon is fine, programmer jargon is not.

## Privacy and secrets (this repo is public)
- **Never write the owner's personal name anywhere on GitHub**: not in files, code comments, commit messages, branch
  names, pull request titles or descriptions, issues or comments. Call him "the owner" in docs and "you" when
  writing to him (pull requests, issues). If you find his name anywhere, replace it.
- Never commit API keys, passwords, cookies, browser profiles, phone numbers, the owner's address or home coordinates.
  Use `.env` files (git-ignored) and GitHub Actions secrets.
- The background engine's logged-in browser profile lives only on the machine that runs it.

## Pull request checklist
- What's done, what isn't, and why.
- "Shared files touched" list.
- Anything the owner must do by hand (keys, logins, settings), in plain steps.
- How to test it on the iPad, step by step, written the way `docs/TEST_STEPS.md` says (exact taps from the tab bar,
  exact button names, where they are on screen).
- Update the "Status" section at the bottom of your spec, and any decision you changed.
