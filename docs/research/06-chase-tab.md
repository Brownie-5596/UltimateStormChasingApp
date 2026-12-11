# Research — 06 Chase tab

> Spec: `docs/specs/06-chase-tab.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Answers spec 02's "Must answer" items for the Chase tab: what iOS allows for a Bluetooth shutter remote as a mark
button, background location for the GPS log on a free-Apple-ID sideloaded app, and Kestrel export. It also covers the
other external things the spec names: Shortcuts/Action Button, GPX, wind chill and frostbite times, storm-report links,
and cell-signal logging.

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| Highways & Hailstones (iOS) | https://apps.apple.com/app/id1562171693 ✅ 200 on 2026-12-11 | Chase route recording with GPS and a multimedia chase log you can publish to the H&H community. Last update v5.2 (July 2024) | Proprietary, free | Proves the "chase log + route" idea. The listing mentions no marks, GPX export, warnings-inside or decision journal, so it doesn't replace ours |
| Storm Chaser Atlas (iOS) | https://apps.apple.com/app/id6758031108 ✅ 200 | Automatic drive tracking, mileage, season grouping, per-drive JSON export, a drive dashboard and leaderboard. Pro subscription $2.99/mo | Proprietary | Season view and per-drive JSON export are worth copying. It's cloud and social, and has no warnings-inside or Kestrel support |
| Kestrel LiNK app (iOS) | https://apps.apple.com/app/id1489485544 ✅ 200 (v1.3.7, "Nov 16", © 2026) | Official app for Kestrel 5-series LiNK meters and DROP loggers: live readings, log sync, "Capture" snapshots with GPS and notes, export | Proprietary | This is the only supported way to read a LiNK Kestrel. Our app should **import its CSV export** rather than talk to the meter (see §3) |
| Kestrel LiNK manual (PDF, rev 12/22/20) | https://cdn.shopify.com/s/files/1/0568/7577/8202/files/Kestrel-LINK-Manual.pdf ✅ 200 | Documents Sync Data, **Export Data ("to email or other platform")**, logging rate, wrap log, and "Power Saving off = stays connected in background" | Proprietary doc | Export goes through the share sheet, so it can land in our app or Files. Firmware/BLE-profile update **erases the meter log** (warn the owner) |
| KestrelPlot (Python) | https://github.com/alexandarZ/KestrelPlot (README read via raw.githubusercontent ✅) | Plots Kestrel 5500 CSV exports | GPL-3.0 (GitHub API) | Documents the 5500 CSV layout: **3 header lines (device name, mode, serial), then a column-name row, then a units row** (`yyyy-MM-dd hh:mm:ss a,°C,°C,%,mb,m,mb,km/h,…,Data Type,Record name,Start time,Duration (H:M:S),Location description,Location address,Location coordinates,Notes`), then data rows. Write our own parser; don't copy GPL code |
| ihough/kestrel-tools | https://github.com/ihough/kestrel-tools (README only) | Python scripts for Kestrel 5500 data (2017) | MIT | Old; reference only |
| Storm Radio (our base) | `Brownie-5596/stormRadio` | Already has Siri shortcuts, SpotterNetwork and mPING reports, LSRs, sunset countdown, alert history (PLAN "Already in Storm Radio") | ours | Reuse its alert history for "warnings you were inside", its sunset code, and its App Intents pattern for "Mark it" |
| JPSVolumeButtonHandler (iOS lib, cited in Apple forum answers) | https://developer.apple.com/forums/thread/107241 (search result; forum fetches got 429) | Volume-button capture by observing `outputVolume` and resetting volume | MIT (unverified) | **Don't use the volume-reset part.** It changes the system volume, which fights the radio (see §3) |
| Flic 2 smart button + flic2lib-ios | https://github.com/50ButtonsEach/flic2lib-ios (README via raw ✅) | Official iOS framework for Flic 2 BLE buttons. Works with the app **in the background** through the Bluetooth background mode, and iOS can relaunch the app on a press | Repo docs and sample code are CC0; the framework binary's own terms weren't checked (unverified) | Best hardware mark button if the owner wants one that works while the screen is off or another app is in front (see §4) |

Nothing existing does the whole list: one-tap mark with GPS and heading, warnings-inside duration, decision journal,
recovery and rope log, and Kestrel import. Build it.

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| On-device GPS (Core Location `CLLocationUpdate.liveUpdates` + `CLBackgroundActivitySession`) | https://developer.apple.com/videos/play/wwdc2023/10180 | Swift API | ~1 Hz while moving; auto-pause when stationary | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Apple SDK | No | Battery only | ✅ | ✅ 200 (WWDC page) |
| Apple capability table (free "Apple Developer" column) | https://developer.apple.com/help/account/reference/supported-capabilities-ios | HTML table | n/a | – | – | – | – | – | – | – | – | – | – | ✅ 200, parsed |
| Kestrel LiNK CSV export | via Kestrel LiNK app share sheet | CSV (3 metadata lines, header row, units row, data) | When the owner exports | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | The owner's own data | No | – | ✅ (file) | Format from KestrelPlot README ✅ |
| NWS wind chill formula | https://www.weather.gov/safety/cold-wind-chill-chart | Formula | Static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain (https://www.weather.gov/disclaimer ✅) | No | – | ✅ | ✅ 200 |
| Environment Canada frostbite-time bands | https://www.canada.ca/en/services/environment/weather/severeweather/wind-chill-index.html | Table | Static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Free non-commercial reproduction with attribution (canada.ca terms, fetched) | No | – | ✅ | ✅ fetched |
| GPX 1.1 schema | https://www.topografix.com/GPX/1/1/gpx.xsd | XML schema | Static | – | – | – | – | – | – | Open standard | No | – | ✅ | ✅ 200 |
| NWS Central Region "How to Submit Storm Reports" (per office) | `https://www.weather.gov/crh/stormreports?sid=<wfo>` (fgf, bis, abr, fsd, unr, oax, gid, lbf, mpx, dlh, dmx, dvn, ict, top, ddc, gld all ✅ 200) | HTML | Static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | link only | ✅ 200 |
| NWS online storm report form | https://public-partnerservices.nws.noaa.gov/ui/sasr/ | Web form | Live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public | No | – | ❌ | ✅ 200 |
| Old iNWS report page | https://inws.ncep.noaa.gov/report/ | – | – | – | – | – | – | – | – | – | – | – | – | ⚠️ 200 but it's a "Page not found": **iNWS was decommissioned on 22 Oct 2026** (SCN 26-92). Don't link it |
| mPING | https://mping.ou.edu/ (app); API docs https://mping.ou.edu/api/ | App; REST API (`api/reports/post.html` covers submitting) | Live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | API needs registration and a token (`Authorization: Token …`, from search result of the docs) | Yes (free registration, unverified) | unknown | ❌ | ✅ 200 |
| SpotterNetwork | https://www.spotternetwork.org/ | Web (report page redirects to login) | Live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Account required | Login | – | ❌ | ✅ 200; `/report` → login |

Notes:
- **Wind chill (NWS):** `WC = 35.74 + 0.6215·T − 35.75·V^0.16 + 0.4275·T·V^0.16` (°F, mph). Defined only for
  T ≤ 50 °F and V > 3 mph (quoted from the NWS page).
- **Frostbite time** (Environment Canada bands, wind chill in °C): −28 to −39 → 10–30 min; −40 to −47 → 5–10 min;
  −48 to −54 → 2–5 min; ≤ −55 → under 2 min. They add that "in sustained winds over 50 km/h, frostbite can occur
  faster than indicated". Convert °F to °C and show the band. Don't invent a continuous formula.
- **Storm report links:** the NWS CR pages list the web form above, mPING, Facebook/X and email. For the app, a
  "Report it" button can (a) copy a formatted text report (spec 04's formatter) and (b) open the NWS form or mPING
  app. **No public SpotterNetwork submit API was found.** SN reports go through their site or partner apps.
- **Storm reports near your route / LSRs** for the auto-filled log: the IEM LSR CSV endpoint
  (`https://mesonet.agron.iastate.edu/cgi-bin/request/gis/lsr.py?wfo=FGF&sts=…&ets=…&fmt=csv`, ✅ 200 with real rows)
  and SPC `https://www.spc.noaa.gov/climo/reports/YYMMDD_rpts_filtered.csv` (✅ 200). Storm Radio already pulls LSRs,
  so reuse that.

## 3. Gaps and blockers

**Bluetooth shutter remote as a MARK button**
- Cheap shutter remotes (the "AB Shutter3" kind) pair as **HID devices**. The iOS button sends **Consumer-page Volume Up
  (0xE9)**, and on two-button models the "Android" button usually sends a **keyboard Enter/Return**. The DPReview HID
  thread confirms Volume Up; Enter on the second button is widely reported but I couldn't confirm it.
- iOS has **no public API for volume-button presses**. An Apple DTS reply says so (Apple forums, via search; forum
  pages returned 429 when fetched). Options:
  1. **KVO on `AVAudioSession.sharedInstance().outputVolume`**: fires when the volume changes. Caveats from Apple
     forums: no event at max volume (up) or min (down). It only updates **in the foreground** (forum thread 813242:
     "does not reflect system volume changes made while app is in background"). Reliability reports differ on
     iOS 18+. Each press also **really changes the radio volume by one step**. The usual fix is to snap the volume
     back with the `MPVolumeView` slider hack, but that changes the owner's system volume and is App-Review-grey.
     **RULES.md says never reconfigure the audio session.** Reading `outputVolume` doesn't reconfigure anything, but
     the snap-back does fight the radio. → If we use this path: observe only, never set the volume, and let the
     MARK fire on any change. The radio stays as Storm Radio configured it.
  2. **Keyboard keys via `UIKeyCommand` / `pressesBegan` / `GCKeyboard`**: Enter/Return (and arrow or space keys on
     presenter clickers) arrive as normal key presses. They work **only while our app is in the foreground and
     active**. They're clean, don't touch volume, and don't need the audio session. **Recommended for the second
     button / any presenter clicker.**
  3. **`AVCaptureEventInteraction` (iOS 17.2+)**: the official volume and Camera Control button API, but per WWDC25 it
     **only delivers events while an `AVCaptureSession` is running** in the foreground. Running the camera just to
     get a button would drain power and might take over the audio route. **Skip.**
  4. **`MPRemoteCommandCenter` (AirPods / headset / car play-pause)**: the radio's Now Playing already owns these
     commands. Registering a "mark" handler would break play/pause for the radio. **Skip.**
- **Background:** none of 1–3 works while the app is backgrounded or the screen is locked. A **Flic 2** button
  (flic2lib-ios, BLE, background mode "Uses Bluetooth LE accessories", relaunch on press) is the only
  background-capable hardware button found. Generic HID shutters can't be read through CoreBluetooth, because iOS
  hides the HID service from apps (well known; not re-verified here).
- **Gotcha:** an HID remote pairs as a **keyboard**, so iPadOS may **hide the on-screen keyboard** while it's
  connected. This is widely reported but unverified here. Typing journal notes with the remote connected may need the
  keyboard toggle, or the remote switched off.
- Siri/Shortcuts "Mark it" and the **iPhone 16 Pro Action Button → Shortcut** both work through **App Intents**. App
  Intents don't need the paid "Siri" capability, which is ❌ for free accounts in Apple's table. Apple's guidance
  (via forum search): "you don't need to request authorization if your app only supports actions in the Shortcuts
  app." Storm Radio's existing Siri shortcuts already work sideloaded. An App Intent with
  `openAppWhenRun = false` can log a mark **in the background**, which makes it the best hands-free path on iPhone.
  The iPad has no Action Button; there, use "Hey Siri, mark it" or the on-screen MARK.

**Background location for the GPS log (free Apple ID)**
- Apple's capability table (parsed 2026-12-11) shows **"Background modes" ✅ for the free "Apple Developer" tier**.
  Push notifications, Siri, iCloud, Access WiFi Information and Time Sensitive Notifications are ❌ for that tier.
  `UIBackgroundModes` is an Info.plist key, not a paid entitlement. → `location` (and `bluetooth-central` for Flic)
  are fine.
- iOS 17+: `CLLocationUpdate.liveUpdates()` plus a retained `CLBackgroundActivitySession`. WWDC23 quotes: the session
  "keeps the app effectively in-use letting it access locations even from the background". It needs **only "When In
  Use"** permission (blue indicator), but "your app still needs to have location in its UIBackgroundModes array". It
  must be **started from the foreground**, and deallocating it "will automatically invalidate the session". →
  **"Always" permission is not needed** for start/stop-chase logging. Automatic start ("leaving home area") would
  need region monitoring (`CLMonitor`), which wants Always. Make it optional.
- `isStationary` auto-pause saves battery when parked. Use the `.automotiveNavigation` or `.otherNavigation` live
  configuration. One forum report says `.automotiveNavigation` "spams" updates after waking from stationary. Throttle
  writes yourself: keep a point every ≥ 5 s or ≥ 25 m.
- Apple forum thread 844579 reports background deliveries stopping after 2–5 minutes on iOS 27 "despite
  guidance-compliant configuration" (title seen in search; page returned 429, unverified). **Test on the owner's iPad
  and iPhone with a 30-minute drive.** Because the radio already plays background audio, the app usually stays alive
  anyway, but don't rely on that.
- Battery: GPS at ~1 Hz with the screen off costs a few %/hour (unverified figure). The iPad is normally on power in
  the truck.

**Kestrel**
- **Which red Kestrel?** Body colours found: **Kestrel 3000 = red** (wind, temp, RH, **dewpoint**, wind chill, heat
  index; **no pressure, no logging, no Bluetooth**; ExtremeMeters ✅ 200). **Kestrel 5100 Racing = red** (part
  0851RED; LiNK version **0851LRED** has Bluetooth). Kestrel **DROP D2/D3 = red** option (Bluetooth loggers, no wind).
  The **5500 comes in yellow/olive/tan, not red**. The red "NV" backlight is a display option on 5-series units, not
  a body colour. LiNK models are only the 5-series (5000/5100/5200/5400/5500/5700) and 3550FW/3550AG; the
  2500/3000/3500 have none (Kestrel compare page ✅ 200; ExtremeMeters ✅).
- **LiNK protocol is not documented**, and no open-source reader was found on GitHub. Repos searched: "kestrel ble",
  "kestrel bluetooth weather", "kestrel 5500", "kestrel link meter". The only hits were CSV plotting tools.
  Reverse-engineering with an nRF sniffer is possible but not worth it. → **Import the LiNK app's CSV through the
  share sheet / Files**, and keep **manual quick entry**, which is required anyway for a Kestrel 3000.
- kestrelmeters.com pages (`/pages/link-for-ios`, FAQ ids 86/89) return **406 to scripts**. The content came from
  search snippets (unverified directly).

**Cell signal logging**
- iOS gives apps **no signal strength (RSSI/RSRP/bars)**. On the iPhone, `CTTelephonyNetworkInfo.serviceCurrentRadioAccessTechnology`
  still returns the RAT constant (LTE / NR / NRNSA). Compare it only to `CTRadioAccessTechnology…` constants (Apple
  engineer, forum via search). `CTCarrier` returns static values since iOS 16.4.
- The **Wi-Fi-only iPad on a hotspot** can only see `NWPathMonitor`: `status`, `isExpensive` (Apple: true for
  "Cellular or a Personal Hotspot") and `isConstrained`. It **can't see the phone's radio**. → Log on the iPhone
  (RAT + a tiny HEAD/latency probe), log "data worked / latency" on the iPad, and merge by time on export (spec 10
  owns the layer).

**Other**
- No push → reminders (warm-up, fatigue, rope inspection) use **local notifications** (allowed free) plus spoken
  text through the existing TTS. Spoken text mustn't take over the audio session. Use Storm Radio's existing speech
  path.
- Upload to "a folder the owner chooses": use `UIDocumentPickerViewController` / `fileExporter` and the share sheet. No
  iCloud entitlement is needed (iCloud is ❌ for free accounts, but Files → iCloud Drive via the picker works).

## 4. Recommendation

- **Mark sources, in priority order:**
  1. The on-screen MARK.
  2. App Intent `MarkItIntent` (background, no UI) exposed as an App Shortcut. This gives "Hey Siri, mark it" and the
     iPhone Action Button.
  3. Hardware keys in the foreground: handle `pressesBegan` (Return, Enter, Space, Page Down, Right Arrow) at the root
     view controller with `UIKeyCommand`s (`wantsPriorityOverSystemBehavior = true` for arrows/space).
  4. Volume change as MARK: **opt-in setting, default off**. Observe `outputVolume` KVO only (never set the volume, no
     `MPVolumeView` hack), and debounce 400 ms. Document that it nudges the radio volume and does nothing at
     max/min.
  5. Optional **Flic 2** support behind a setting (flic2lib-ios, `bluetooth-central` background mode) for true
     background marks. Ask the owner first (§6).
- **Mark record** (`ChaseLogCore`): `id, utc time (ms), lat, lon, hAcc, speed, course, heading (CLHeading if
  available), label enum, voiceNotePath?, source (screen|intent|key|volume|flic)`. Export as JSON and CSV, plus GPX
  `<wpt>` with `<time>`, `<name>` (= label) and `<desc>`.
- **GPS log:** `CLLocationUpdate.liveUpdates(.otherNavigation)` + `CLBackgroundActivitySession` held by the chase
  service. Ask for When In Use only, and add `UIBackgroundModes = [audio, location]`, keeping the existing audio
  value. Store points in a compact file (append-only binary or SQLite), thin to ≥ 5 s / ≥ 25 m, and keep raw
  accuracy. Recreate the session after a background relaunch, as WWDC advises.
- **Exports:** GPX 1.1 (`<trk>` for the route, `<wpt>` for marks, extensions namespace `usc:` for warnings and
  Kestrel), plus JSON (full chase, the canonical input for specs 07 and 13) and CSV (points, marks, fuel, Kestrel).
  Times in **UTC ISO 8601 with Z**; also record the device time zone so the PC tools can handle camera offsets.
- **Kestrel (the owner's is a Kestrel 3000, confirmed 2026-12-11):** build the **quick-entry sheet** as the main path,
  with big fields matching what the 3000 shows: wind (current, average, max gust), temperature, relative humidity,
  dewpoint, wind chill, heat index. Stamp each entry with GPS and time. Leave pressure as an optional field filled from
  the nearest ob, since the 3000 has no barometer. The 3000 has no logging, Bluetooth or export, so the CSV import is
  low priority. Build it only if he upgrades to a LiNK meter. It would parse the LiNK format (skip 3 metadata lines; header row; units row; tolerate missing
  columns; handle the 12-hour `hh:mm:ss a` timestamps in the export's local time).
- **Wind chill timer:** NWS formula plus the Environment Canada frostbite bands. Inputs come from the nearest ob
  (Storm Radio already has obs) or a Kestrel entry. Countdown with local notifications.
- **Warnings inside:** a point-in-polygon of the track against StormRadioCore's alert history, summing durations.
- **Report it:** buttons that open `https://public-partnerservices.nws.noaa.gov/ui/sasr/` and the mPING app, and copy
  formatted text. Link the per-office CR page `weather.gov/crh/stormreports?sid=<wfo>` for phone numbers.
- **Skip:** `AVCaptureEventInteraction`, `MPRemoteCommandCenter` marks, the volume snap-back hack, "Always" location
  by default, and Kestrel BLE reverse-engineering.

## 5. Decisions that change the plan

- **Spec 06 (mark button):** a cheap volume-up shutter remote is *not* a good primary mark button. It only works in
  the foreground and changes the radio volume on every press. Make **App Intent + Action Button / Siri** the primary
  hands-free mark, **keyboard-key capture** the shutter/clicker path, and volume-KVO an opt-in fallback. Offer
  **Flic 2** for marks with the app in the background.
- **Spec 06 (Kestrel):** "import from the Kestrel app/LiNK export" means **CSV import through the share sheet only**.
  There's no direct Bluetooth link (protocol undocumented). If the owner's red Kestrel is a **3000**, there is no export
  at all, only manual entry, and it has no pressure.
- **Spec 06 (chase log):** automatic chase start ("leaving home area") needs region monitoring and "Always" location.
  Make it optional; manual start/stop works with When In Use.
- **Spec 06 (report links):** don't use iNWS (decommissioned 22 Oct 2026). Use the NWS `public-partnerservices…/sasr/`
  form and mPING.

## 6. Open questions for the owner

- ~~Which red Kestrel is it?~~ **Answered 2026-12-11: Kestrel 3000.** Manual quick entry only; no import.
- Want a **Flic 2 button** (about US $30, unverified price) for marks that work with the iPad locked or in another
  app? Otherwise the shutter remote only works with our app on screen.
- Which **shutter remote** exactly (one or two buttons)? If two, we'll map the "Android/Enter" button to MARK so the
  radio volume isn't touched.
- Is it OK for the app to ask for **"Always" location** (needed only for automatic chase start)?
