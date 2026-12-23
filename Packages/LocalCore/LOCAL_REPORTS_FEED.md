# Local reports in the app

**The feed's format is described in one place: [`engine/FEED_FORMAT.md`](../../engine/FEED_FORMAT.md).** `LocalReport`
decodes it as is, and `EngineFeedTests` reads files the engine itself wrote (`engine/tests/fixtures/engine_output/`).

What the app does with it:
- Only `id` and `text` are required. Unknown fields are ignored and unknown `sourceKind` values read as `other`.
- `precision` `offset` reads as `exact`; `area` is rough and isn't used to merge by distance.
- The app adds its own sources (`nws-lsr`, `nws-text`, `spotter-network`, `mping`) in the same shape, with `lsrType` and
  `magnitude` for storm reports.

## Urgency rules (same in the engine and the app)

The app's defaults are in `UrgencyKeywords.defaults` (`Sources/LocalCore/Urgency.swift`):

- **Urgent (3):** trapped, injuries/injured, collapse, rollover / rolled over, power lines down / lines down, tornado on
  the ground, confirmed tornado, tornado touchdown, fatality, killed, entrapment, pinned, house destroyed, swept away,
  water rescue, stranded motorists, multi vehicle crash. NWS tornado reports and hail ≥ 2 in.
- **Notable (2):** trees down, hail, flooding, flash flood, funnel, wall cloud, rotation, roof damage, damage, road
  closed / blocked, power outage, vehicle in ditch, jackknifed, semi rolled, whiteout, blizzard, no travel, stranded,
  spun out. NWS hail, funnel, wind damage and flash flood reports.
- **Low (0):** test, drill, all clear, cancelled, exercise (only when nothing more urgent matched).

Matching: lowercase, accents and punctuation removed, links and @handles removed, little words ignored ("on", "the"…),
simple stemming ("downed" = "down", "lines" = "line"), and a phrase matches when all its words appear within a few words
of each other in any order.

Merging: same `url` or `clusterId`; or within 30 minutes, same place (≤ 8 km, or same county with very similar words),
not naming different kinds of event (tornado vs hail…), and ≥ 50 % shared words (25 % when both name the same kind of
event).

## Example feed

`LocalSamples.feed()` (in `Sources/LocalCore/LocalModuleCore.swift`) is a valid example feed. The app shows it when
Local settings › Sources › "Show example items" is on, so the screens can be tried before the engine runs.
