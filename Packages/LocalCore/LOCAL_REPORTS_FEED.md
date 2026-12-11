# `local-reports` feed (engine → app)

The background engine (spec 05) publishes local reports in ChaseKit's standard feed envelope. The app reads it with
`services.remoteFeeds.fetch("local-reports", as: LocalReport.self)` (ChaseKit `RemoteFeedClient`).

**The engine's own description, `engine/FEED_FORMAT.md`, is the reference now that spec 05 is merged.** `LocalReport`
decodes it as is (tested in `testEngineFeedExampleDecodes`): the engine's `offset` precision reads as `exact`, `area`
is kept as rough (not used for distance merging), and `sourceId`, `author`, `urgencyLabel`, `alsoFrom` and
`timeApproximate` are ignored (duplicates are merged by `clusterId`). The notes below are what this module was
built against before the engine existed.

```json
{
  "format": "ultimate-chase-feed",
  "version": 1,
  "feed": "local-reports",
  "generated": "2026-06-14T23:50:00Z",
  "items": [
    {
      "id": "x|1801234567890",
      "source": "Omaha Scanner",
      "sourceKind": "x",
      "postedAt": "2026-06-14T23:41:12Z",
      "fetchedAt": "2026-06-14T23:42:00Z",
      "text": "Trees down blocking Blondo St at 120th.",
      "url": "https://x.com/omaha_scanner/status/1801234567890",
      "hasPhoto": true,
      "hasVideo": false,
      "place": {
        "name": "Omaha", "county": "Douglas", "countyFIPS": "31055", "state": "NE",
        "lat": 41.27, "lon": -96.10, "precision": "town"
      },
      "urgency": 2,
      "keywordsMatched": ["trees down"],
      "clusterId": "c-20260614-0007",
      "lsrType": null,
      "magnitude": null
    }
  ]
}
```

## Item fields

Only `id` and `text` are required. Everything else is optional and the app fills in what's missing. Unknown fields are
ignored, so the engine can add fields at any time.

| Field | Type | Meaning |
|---|---|---|
| `id` | string | Stable and unique across sources, e.g. `x|<post id>`, `fb|<page>|<post id>`, `email|<message id>`. The same post must keep the same id on every publish. |
| `source` | string | Display name ("Omaha Scanner", "Grand Forks County Sheriff"). Used for muting by source. |
| `sourceKind` | string | `engine`, `x`, `facebook`, `bluesky`, `rss`, `email`, `scanner`, `nws-lsr`, `nws-text`, `spotter-network`, `mping`, `other`. Unknown values read as `other`. |
| `postedAt` | ISO 8601 UTC | When the source posted it (event time for NWS reports). Missing → `fetchedAt`. |
| `fetchedAt` | ISO 8601 UTC | When the engine first saw it. |
| `text` | string | The post text (plain text; trim to about 4 KB). |
| `url` | string | Link to the original post. Two items with the same `url` are always merged. |
| `hasPhoto`, `hasVideo` | bool | Media flags (default false). |
| `place.name` | string | "3 mi SW of Larimore" or a town. |
| `place.county`, `place.countyFIPS`, `place.state` | string | County name without "County", 5-digit FIPS, two-letter state. FIPS is what county mutes and "under warnings" use. |
| `place.lat`, `place.lon` | number | Point, WGS84. |
| `place.precision` | string | `exact`, `town`, `county`, `state`, `unknown`. |
| `urgency` | int 0–3 | The engine's own ranking (0 low, 1 normal, 2 notable, 3 urgent). The app ranks again with the owner's keyword lists; this is kept for the engine's ntfy pings. |
| `keywordsMatched` | [string] | Words that set the engine's urgency. |
| `clusterId` | string | The engine's duplicate group. Items with the same `clusterId` are always merged in the app. |
| `lsrType` | string | For NWS storm reports: the LSR type text (`TORNADO`, `HAIL`, `TSTM WND DMG`…). |
| `magnitude` | number | Hail size (in) or wind (mph) for storm reports. |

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

## Transport

The default `HTTPFeedTransport` reads `<engine address>/local-reports.json`. If spec 05 publishes through an ntfy topic
instead, add a `RemoteFeedTransport` in ChaseKit; the app code here doesn't change.

## Example feed

`LocalSamples.feed()` (in `Sources/LocalCore/LocalModuleCore.swift`) is a valid example feed. The app shows it when
Local settings › Sources › "Show example items" is on, so the screens can be tried before the engine runs.
