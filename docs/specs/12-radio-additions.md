# 12 — Radio additions

**Goal:** add new announcement types to the radio and finish ideas from Storm Radio's own "ideas for later" list.

**Owns:** `App/Features/RadioPlus/`; small, clearly marked hooks in `Packages/StormRadioCore` (list every change in the
pull request; keep Storm Radio's existing behavior and tests unchanged).

## New announcements (each with on/off, sound, priority, distance, interrupt rules like existing types)
- **Ground blizzard / blowing snow** near you or on your route (from WSSI, nearby obs visibility drops, and the engine).
- **First storm going up** near your target (from spec 14 via the engine feed).
- **Close lightning** (distance setting).
- **Driving alerts** from map modules (railroad crossing, stop sign, pavement ends, low-water crossing, black ice on
  bridge, deer zone at dusk, last gas, dead zone ahead): one shared low-priority category with its own tone, never
  interrupting warnings.
- **Fatigue reminders** (from spec 06).
- **Urgent local reports** (from spec 04).

## From Storm Radio's ideas list
- Storm-track based ETAs (radar storm cells, not only warning text).
- Quiet hours.
- A home screen widget (nearest alert, sunset, next ping).
- Live Activities (local updates while the app runs; no push).
- Directions relative to where you're driving: "ahead and to your left", "behind you".

## Done when
New types appear in settings with the same controls as existing ones, are covered by tests in the replay tool, and the
widget and Live Activity show on the device.

## Status
_Not started._
