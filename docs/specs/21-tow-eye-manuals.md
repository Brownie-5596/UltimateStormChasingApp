# 21 — Tow-eye lookup: can you pull them out with it?

**Goal:** when the owner stops to help a stuck driver, the tow-eye lookup answers the first question right away: can
this vehicle's tow eye (or hook) be used to pull it out of a ditch, snow or mud, and how does its owner's manual say to
do it?

**Owns:** `docs/guides/recovery/tow-eye-lookup.csv`, `docs/guides/recovery/tow-eye-lookup.md`,
`Packages/ChaseLogCore/Sources/ChaseLogCore/TowEye.swift` (and its tests), and the `TowEyeSearchView` part of
`App/Features/Chase/WinterView.swift`. Spec 20 also edits other parts of `WinterView.swift`: touch only the tow-eye
lookup view there, and merge `main` in before you finish.

## What's there now
Chase › **Winter & recovery** › **Tow points** › **Look up where a vehicle's tow eye goes** searches a table of 65
vehicles (`tow-eye-lookup.csv`): where the eye is, where it's stored, the bumper cover, the thread direction, notes
and a manual link. What the manual says about stuck-vehicle recovery is sometimes in the notes, but there's no clear
answer, and many rows don't say.

## What to add
1. **A verdict on every row,** shown at the top of each result in large, colored text:
   - **Yes, steady pull only.** The manual allows using the eye or hook to free a stuck vehicle.
   - **Use the frame hooks, not the eye.** The vehicle has rated recovery hooks.
   - **No: towing or flatbed only.** The manual says the eye is only for towing or pulling onto a flatbed, or says not
     to use it for snow, mud, sand or a ditch.
   - **No attachment point.** No eye and no hooks: call a tow truck.
   - **The manual doesn't say.** Treat it as a slow, straight pull with the strap only, or call a tow truck.
2. **"What the manual says":** one or two plain sentences in your own words (no long quotes): the allowed direction
   and angle, no jerking, speed or distance limits, special steps (neutral, transport mode, parking brake), with the
   manual's page number and link.
3. **Kinetic rope line:** on every row, one line that follows the recovery guide: the rope goes only on rated frame
   hooks or a rated receiver mount, never on a screw-in eye, unless that manual says its eye is a recovery point.
4. **More vehicles.** Add the vehicles he's most likely to find stuck on Plains roads that aren't in the table yet,
   including older generations (about 2008 and newer). At least: Ford Expedition, Ranger, Maverick, Super Duty,
   F-150 Lightning; Chevy and GMC Colorado/Canyon, Silverado and Sierra HD, Blazer, Trailblazer, Impala; Ram 2500/3500;
   Toyota 4Runner and Sequoia; Jeep Gladiator; Nissan Titan, Pathfinder, Murano and Kicks; Hyundai Kona and Palisade;
   Kia Seltos; Subaru Impreza and Legacy; Dodge Charger; Chrysler 300; Cadillac Escalade; Lincoln Navigator; Tesla
   Model S and X. Older generations of rows already in the table count too.
5. **The recovery log:** when a make and model are entered in a recovery (Chase › Winter & recovery › **Start a
   recovery**), show the verdict line right under the vehicle fields, above the existing **Where's the tow eye?** link.

## Sources and honesty
- Owner's manuals only: the maker's own site first, then a manual mirror if the maker's copy can't be reached. Cite
  the page.
- Never guess. If you can't find the manual, the verdict is "The manual doesn't say" and the confidence column says
  "not checked".
- Keep each row's existing data unless its manual says otherwise; list every changed row in the pull request.
- Keep `tow-eye-lookup.md` in step with the table (the "Read this first" list and brand patterns).
- The table ships inside the app (`project.yml` bundles `docs/guides`), but the build workflow skips changes that are
  only under `docs/`. Your Swift changes start the build; make sure the merge to `main` produces a new release.

## Test steps
Write them per `docs/TEST_STEPS.md`: look up a vehicle with each kind of verdict, and check the verdict line in the
recovery log.

## Status
Done (December 2026).
- 152 rows (65 existing, 87 new), each with a verdict, what the manual says (with the page) and a kinetic rope line.
  151 rows were read in an owner's manual; the Ram 2500 / 3500 2010-2018 manual couldn't be found ("not checked").
- Verdict rule used: fixed hooks count as "Use the frame hooks" only when the manual allows them for a stuck vehicle
  (or calls them recovery or emergency rescue hooks). Hooks the manual describes only for road towing (Toyota trucks,
  Subaru Ascent and 2026 Outback) are "The manual doesn't say".
- The lookup shows the verdict in large colored text at the top of each result; the recovery log shows the verdict
  line under the vehicle fields (one line per year range when the years differ).
