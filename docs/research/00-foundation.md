# Research — 00 Foundation

> Spec: `docs/specs/00-foundation.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Kept short on purpose: the foundation is mostly "copy Storm Radio and rename", and Storm Radio's build pipeline already
works. This file covers what the build session needs to know about sideloading limits, the macOS runners, XcodeGen and
the SideStore/AltStore source file. (EU alternative marketplaces don't matter here: the owner is in the US.)

## 1. Already exists

| Thing | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| **Storm Radio's own pipeline** (read-only clone of `Brownie-5596/stormRadio`, checked 2026-12-11) | `.github/workflows/build-ios.yml`, `tools/make_altstore_source.py`, `App/Services/UpdateChecker.swift`, `project.yml` | `macos-15` runner → `swift test` in `Packages/StormRadioCore` → `brew install xcodegen` → `xcodegen generate` → unsigned `xcodebuild … CODE_SIGNING_ALLOWED=NO` → zip `Payload/` → `.ipa` → upload artifact → write `altstore-source.json` from the built Info.plist → force-move tag `latest` and upload to the `latest` prerelease | the user's own code | **Copy it as is.** Only the release step needs the branch condition (spec step 3), the names change, and `UpdateChecker.repo` must point at this repo. It already reads permissions from the built Info.plist so the source matches the IPA. |
| SideStore | https://sidestore.io/ ✅ 200 · source read via shallow `git clone` of `SideStore/SideStore` (last commit 2026-12-06) | On-device sideloading and 7-day auto-refresh with a free Apple ID, through the LocalDevVPN app + a pairing file (no PC needed after setup). iOS 14+. | AGPL-3.0 (unverified, not re-read) | How it handles app extensions and App Groups (below). |
| AltStore Classic | https://faq.altstore.io/altstore-classic/app-ids ✅ | Same idea, needs AltServer on a PC on the same Wi-Fi to refresh | – | Its source-file format is the one SideStore reads. |
| Sideloadly | https://sideloadly.io ✅ (via search) | PC/Mac tool, signs with a free Apple ID over USB/Wi-Fi; Storm Radio's README tells the owner to use it | freeware | Has an option to remove app extensions at install time. |
| XcodeGen | https://github.com/yonaskolb/XcodeGen (CHANGELOG read: latest **2.49.1**) | `project.yml` → `.xcodeproj` | MIT | Already used by Storm Radio. Widget/Live Activity extension targets (spec 12) go in the same `project.yml` as a second target of `type: app-extension`. |
| GitHub-hosted macOS runners | https://github.com/actions/runner-images ✅ (README + image readmes read 2026-12-11) | Free macOS build machines for public repos | – | See versions below. |

### macOS runner images today (from the runner-images readmes, image versions 2026-11-23 … 2026-11-30)

| Label | OS | Xcode versions installed | Default Xcode |
|---|---|---|---|
| `macos-15` (arm64) | macOS 15.8.2 | 16.0–16.4, 26.0.1–26.3 | **16.4** (what Storm Radio's CLAUDE.md says it builds with) |
| `macos-26` (arm64) = **`macos-latest`** | macOS 26.7.2 | 26.0.1 … 26.6 | 26.6 |
| `xcode-27` (arm64) | macOS 27.0.1 | 27.0, 27.1, 27.2 | 27.1 |
| `macos-15-intel`, `macos-26-intel` | x64 | – | not needed |

`macos-latest` has moved to macOS 26, so always pin a label. The runner policy is "one major Xcode per macOS
image" with older majors kept on older images, so `macos-15` + Xcode 16.4 stays available for now.

## 2. Data sources

These are services and file formats, not weather data, so the state columns are "n/a".

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| GitHub Actions standard runners | https://docs.github.com/en/billing/concepts/product-billing/github-actions | – | per push | n/a | n/a | n/a | n/a | n/a | n/a | GitHub ToS | no | "Standard GitHub-hosted runners in public repositories" are free (macOS included). Private repos: $12/month included compute; macOS costs $0.062/min | – | ✅ 200 on 2026-12-11 |
| GitHub artifact storage | same page | zip | – | n/a | n/a | n/a | n/a | n/a | n/a | – | no | Free plan lists 500 MB of included artifact/Packages storage. Whether public repos are exempt is not stated on that page (unverified). Set short retention. | – | ✅ |
| Runner image readmes | https://raw.githubusercontent.com/actions/runner-images/main/images/macos/macos-15-arm64-Readme.md (and `macos-26-arm64`, `xcode-27-arm64`) | Markdown | weekly | n/a | n/a | n/a | n/a | n/a | n/a | MIT | no | – | – | ✅ 200 |
| AltStore source format | https://faq.altstore.io/developers/make-a-source | JSON | – | n/a | n/a | n/a | n/a | n/a | n/a | – | no | – | – | ✅ 200 |
| Apple capabilities table (free vs paid) | https://developer.apple.com/help/account/reference/supported-capabilities-ios | HTML table | – | n/a | n/a | n/a | n/a | n/a | n/a | – | no | – | – | ✅ 200 (table parsed) |
| AltStore App ID rules | https://faq.altstore.io/altstore-classic/app-ids | HTML | – | n/a | n/a | n/a | n/a | n/a | n/a | – | – | "You can only register up to 10 App IDs at a time … each App ID expires after one week." | – | ✅ 200 |

### Free Apple ID ("Apple Developer" column, no paid membership) — what's allowed

Parsed from Apple's capabilities table on 2026-12-11. Available with a free account:
**App Groups, Background Modes, Data Protection, HealthKit, HomeKit, Inter-App Audio, Keychain Sharing, Maps,
Wireless Accessory Configuration.**

Not available with a free account: **Push Notifications, Time Sensitive Notifications, Siri, WeatherKit, Access Wi-Fi
Information, iCloud (all three), Associated Domains, Network Extensions, Personal VPN, Hotspot, NFC, Sign in with
Apple, Game Center, Apple Pay, Push to Talk, Communication Notifications, Increased Debugging Memory Limit.** CarPlay and
Critical Alerts need Apple's approval and aren't in the table at all.

What this means for us:
- Background audio, background location and background fetch work. They are Info.plist `UIBackgroundModes` and are
  already in Storm Radio's `project.yml` (`[audio, location, fetch]`).
- No push, so phone pings stay on ntfy (spec 05). No Time Sensitive interruption level, so local notifications can't
  break through Focus.
- Siri capability isn't allowed. Storm Radio already ships App Shortcuts (`App/Intents/StormRadioShortcuts.swift`), and
  those don't need the Siri entitlement. Keep them as they are and don't add SiriKit intents.
- **App Groups are allowed.** A widget or Live Activity extension (spec 12) can share data with the app, but see the
  catches in section 3.

### Sideloading limits (free Apple ID)

| Limit | Value | Source |
|---|---|---|
| Signing lifetime | 7 days, then the app won't open until refreshed | AltStore/SideStore docs (✅); SideStore README: "refresh your apps in the background, to keep their normal 7-day development period from expiring" |
| Active apps | **3 sideloaded apps per device, and SideStore itself counts as one** | AltStore FAQ "only 3 sideloaded apps can be active at a time" (✅ via search; page `faq.altstore.io/altstore-classic/activating-apps`) |
| App IDs | 10 registered at a time, each expiring after 1 week. **Every app extension needs its own App ID.** | ✅ faq.altstore.io/altstore-classic/app-ids |
| Refreshing | Reuses existing App IDs, so it doesn't use new ones (unverified, but that's how AltStore/SideStore behave in practice). A new bundle ID or a new extension uses one. | – |

### SideStore / AltStore source JSON (what our generator must produce)

The format is already produced by Storm Radio's `tools/make_altstore_source.py`. The rules confirmed from the AltStore
docs:
- Top level: `name`, `apps`, `news` (required); `subtitle`, `description`, `iconURL`, `website`, `tintColor` optional.
- App: `name`, `bundleIdentifier` (must match Info.plist exactly), `developerName`, `localizedDescription`, `iconURL`,
  `versions`, `appPermissions` (required). `category` is one of `developer, entertainment, games, lifestyle, other,
  photo-video, social, utilities`.
- Version: `version` (= `CFBundleShortVersionString`), `buildVersion` (= `CFBundleVersion`), `date` (ISO 8601),
  `downloadURL`, `size` (bytes). `minOSVersion` is optional. AltStore treats the **first** version in the array as the
  latest.
- `appPermissions` is an **object**: `{"entitlements": [...], "privacy": {"NS…UsageDescription": "…"}}`. AltStore
  checks these against the IPA and refuses to install if they don't match. **If we add an App Group (spec 12),
  `entitlements` must list `com.apple.security.application-groups`.** Storm Radio's script currently hard-codes
  `"entitlements": []`.

## 3. Gaps and blockers

1. **Three-app limit.** With SideStore on the iPad, the three slots are SideStore + Storm Radio + Ultimate Chase. That's
   full: nothing else can be sideloaded, including the separate camera app spec 19 mentions. Workarounds:
   (a) delete Storm Radio once Ultimate Chase's Radio tab is proven on a real chase; (b) install with Sideloadly from
   the PC (Sideloadly doesn't take a slot, but refreshing needs the PC every 7 days); (c) use LiveContainer (runs
   several apps inside one slot; fragile with background audio and location, so not recommended).
2. **App IDs per week.** The app plus one widget extension uses 2 of the 10 App IDs. Installing Storm Radio,
   Ultimate Chase and its widget on both iPad and iPhone with the same Apple ID costs about 3 IDs (they're per
   account, not per device). That's fine, but don't change the bundle ID or rename extensions casually.
3. **Unsigned IPA and entitlements.** Storm Radio builds with `CODE_SIGNING_ALLOWED=NO`, so no entitlements are
   embedded in the binary. SideStore reads the App Groups it must register **from the app bundle's entitlements**
   (`FetchProvisioningProfilesOperation.updateAppGroups` reads `targetAppBundle.entitlements`). An unsigned build would
   therefore get no App Group, and the widget couldn't read the app's data. **Workaround (unverified, test in spec
   00/12):** after `xcodebuild`, ad-hoc sign with the entitlements files, extension first:
   `codesign -f -s - --entitlements Widget.entitlements Payload/X.app/PlugIns/Widget.appex` then
   `codesign -f -s - --entitlements App.entitlements Payload/X.app`. Check the result with
   `codesign -d --entitlements :- Payload/X.app`. (Another option: build with `CODE_SIGN_IDENTITY=-` and
   `CODE_SIGNING_ALLOWED=YES`.) Only needed once an extension exists, so spec 00 can leave signing alone for the
   first green build.
4. **SideStore rewrites App Group IDs.** It registers groups with the team ID appended (`group.<id>.<TEAMID>`, see
   the fallback in `updateAppGroups`) and bundle IDs also get `.<TEAMID>`. **The app must not hard-code the group
   name.** At launch, read the real group from the app's embedded provisioning profile (`embedded.mobileprovision`,
   a CMS-wrapped plist: find `<?xml` … `</plist>` and read `Entitlements → com.apple.security.application-groups`),
   or use the first `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)` that returns non-nil. If no
   group is found, the widget shows "Open the app" instead of data. Sideloadly's behaviour with App Groups wasn't
   found documented (unverified).
5. **Version drift.** `macos-latest` is now macOS 26 / Xcode 26.6. Storm Radio's notes record an SDK difference
   (`MTAudioProcessingTapCreate` returns `Unmanaged<…>?` under Xcode 16.4) that may change under newer SDKs. Pin
   `macos-15` and Xcode 16.4 for the first green build. Moving to Xcode 26.x (iOS 26 SDK) is a separate, deliberate
   change.
6. **Artifact storage.** Storm Radio keeps branch IPAs for 30 days. With several parallel branches that's many tens of
   MB each. Use `retention-days: 7` for branch artifacts.
7. **Update checker** reads `altstore-source.json` from the `latest` release. Branch builds must not upload there
   (spec step 3), or the iPad will offer test builds as updates.

## 4. Recommendation

- Copy `build-ios.yml` and keep `runs-on: macos-15` and `timeout-minutes: 45`. Add an explicit
  `sudo xcode-select -s /Applications/Xcode_16.4.app` so a future default change on the image can't surprise you.
- Run the release steps only on main: `if: github.ref == 'refs/heads/main'` on "Make AltStore / SideStore source" and
  "Publish to the latest release". On other branches, upload the artifact as
  `UltimateChase-${{ github.ref_name }}` (slashes replaced) with `retention-days: 7`.
- Keep `paths-ignore: ["**.md", "docs/**", "tools/**"]` and add `data/**`, `engine/**`, `research/**`, `tools/media/**`
  so Python-only pushes don't use macOS minutes. Give the Python parts their own Linux workflow.
- `project.yml`: `name: UltimateChase`, `bundleIdPrefix: com.ultimatestormchasing`,
  `PRODUCT_BUNDLE_IDENTIFIER: com.ultimatestormchasing.app`, `CFBundleDisplayName: Ultimate Chase`. Keep `iOS: "17.0"`,
  `TARGETED_DEVICE_FAMILY: "1,2"` and the `UIBackgroundModes` and orientation lists unchanged. Add the
  `Packages/ChaseKit` local package next to `StormRadioCore`.
- Generalize `tools/make_altstore_source.py`: take `--name`, `--subtitle` and `--entitlements-from <path to .app>`
  (read with `codesign -d --entitlements :-` when signed; empty list when unsigned). Change `UpdateChecker.repo`
  to this repo's `owner/name`.
- Linux CI (`ubuntu-latest`) for `swift test` on `Packages/ChaseKit` and `Packages/StormRadioCore` is optional, but it
  saves macOS minutes and gives faster feedback.
- Don't add any entitlement in spec 00. Leave the App Group, widget and ad-hoc signing for spec 12, but write
  ARCHITECTURE.md so shared data that a widget will need lives behind one `SharedContainer` helper. That helper finds
  the App Group at runtime, as described in section 3.

## 5. Decisions that change the plan

- **Spec 12 (widget and Live Activity):** needs an app-extension target, an App Group, ad-hoc signing with
  entitlements in CI, `com.apple.security.application-groups` listed in the source JSON's `appPermissions`, and
  runtime discovery of the rewritten group ID. Spec 00 should leave hooks for this (`SharedContainer`) and not
  hard-code `group.com.ultimatestormchasing.app`.
- **Three-app limit:** Ultimate Chase + Storm Radio + SideStore fill the iPad. The plan says the new app "installs next
  to Storm Radio", which works but leaves no free slot. Note in the README that Storm Radio can be removed once
  Ultimate Chase's Radio tab is trusted.
- **Runner:** keep `macos-15` with Xcode 16.4 pinned. `macos-latest` now means macOS 26 / Xcode 26.6.

## 6. Open questions for the owner

- Do you install with **SideStore on the iPad** or **Sideloadly from the PC**? (This decides whether the three-app
  limit bites and how the 7-day refresh happens.)
- Keep Storm Radio installed next to Ultimate Chase, or remove it once the new Radio tab is trusted?
- Is the repo public? Free macOS minutes depend on it. (`docs/RULES.md` says it is.)
