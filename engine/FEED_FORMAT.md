# Engine feed format (version 1)

What the background engine (spec 05) publishes for the app, and what the app can send back. The app side lives in
ChaseKit's `RemoteFeedClient` (envelope) and spec 04's `LocalCore` (report items).

All times are UTC ISO 8601 with a `Z` and no fractional seconds (`2026-05-14T22:41:00Z`). All JSON keys are
camelCase. **Unknown fields must be ignored**: the engine may add fields at any time without changing `version`.
`version` only goes up if a field changes meaning or is removed.

## 1. The envelope (every feed)

```json
{"format": "ultimate-chase-feed", "version": 1, "feed": "local-reports",
 "generated": "2026-05-14T22:41:00Z", "items": [ … ]}
```

Exactly ChaseKit's `RemoteFeed<Item>`. A higher `version` than the app knows → "update the app".

## 2. Two ways to read it

### A. HTTP files (works with ChaseKit's `HTTPFeedTransport` today)

The engine writes `engine/data/feeds/<feed>.json` and serves them at `http://127.0.0.1:8765/feeds/<feed>.json`.
In the app, **Settings › Chasing › Background engine** address = the folder URL, e.g.
`https://<pc-name>.<tailnet>.ts.net/feeds` when the PC is shared with `tailscale serve` (README, "Reading the feed
on the iPad"). The app fetches `<address>/<feed>.json`. iOS needs HTTPS for this (the app has no plain-HTTP
exception); Tailscale serve gives a real certificate.

Each file holds the whole feed (reports from the last `publish.keep_hours`, default 24 h, newest first).
`/feeds/…` needs no password; everything else on the engine's web server does.

### B. The private ntfy feed topic (reachable from anywhere, no tunnel)

The engine also posts **new and changed items** to the ntfy topic in `.env` → `NTFY_FEED_TOPIC` (a long random
name; treat it like a password). Each ntfy message's `message` text is **one complete envelope** (compact JSON,
at most ~3,900 bytes) for one feed, holding one or more items. Long texts are trimmed with "…" to fit.

Reading it (what an `NtfyFeedTransport` in ChaseKit should do; it isn't built yet because ChaseKit belongs to
spec 00 — see "For the app" below):

1. `GET https://ntfy.sh/<feed-topic>/json?poll=1&since=<last message id, or 12h the first time>`
   (server from `NTFY_SERVER`). The answer is one JSON object per line; keep lines with `"event": "message"`.
2. For each, parse `message` as an envelope. Skip it if `format` isn't `ultimate-chase-feed`; refuse a higher
   `version`.
3. Group by envelope `feed`. Within a feed, merge items **by `id`; a later message replaces an earlier copy** of the
   same item (items can gain `alsoFrom` entries, for example).
4. Remember the last message `id` for the next `since=`. ntfy keeps messages only **12 hours**, so the app keeps
   its own history (the OfflineStore copy).
5. Poll no faster than every 60 s (ntfy.sh allows 1 request per 5 s per address, 60 burst).

Which feeds go to ntfy: `local-reports` (batched, at most one batch a minute; urgent reports go at once),
`engine-pings` (each ping as it's sent) and `engine-status` (about hourly). `lightning` is HTTP-only (too chatty).
When ntfy's daily allowance runs low (250 messages a day per internet address on ntfy.sh) the engine sends
fewer, bigger batches and stops feed messages before pings are affected.

## 3. Feeds

### `local-reports`: local reports from X, Facebook, Bluesky, email alerts, RSS

```json
{
  "id": "x:1866000000000000001",
  "source": "Omaha Scanner",
  "sourceKind": "x",
  "sourceId": "x-watch-list",
  "author": "@OmahaScanner",
  "text": "Two people trapped after a rollover on Highway 36 near Bennington",
  "postedAt": "2026-12-11T20:05:00Z",
  "fetchedAt": "2026-12-11T20:06:12Z",
  "url": "https://x.com/OmahaScanner/status/1866000000000000001",
  "hasPhoto": true,
  "hasVideo": false,
  "place": {"name": "Bennington, NE", "lat": 41.3676, "lon": -96.1617, "precision": "town",
            "town": "Bennington", "county": "Douglas", "countyFIPS": "31055", "state": "NE"},
  "urgency": 3,
  "urgencyLabel": "top",
  "keywordsMatched": ["trapped", "rollover"],
  "clusterId": "x:1866000000000000001",
  "alsoFrom": [{"id": "facebook:pfbid0abc", "source": "Douglas County Sheriff", "sourceKind": "facebook",
                "postedAt": "2026-12-11T20:09:00Z", "url": "https://www.facebook.com/…"}]
}
```

| Field | Type | Always? | Meaning |
|---|---|---|---|
| `id` | string | yes | Stable and unique: `<sourceKind>:<the site's own id or a hash>`. The same post seen twice has the same id. |
| `source` | string | yes | Who posted it, as a person would say it ("Omaha Scanner", "Grand Forks County (CodeRED alert)"). |
| `sourceKind` | string | yes | `x`, `facebook`, `bluesky`, `email`, `rss` (more may come; treat unknown as "other"). |
| `sourceId` | string | yes | Which engine source found it (its id in `config.yaml`). |
| `author` | string | no | Handle when it differs from `source` (`@OmahaScanner`). |
| `text` | string | yes | The post's text, cleaned (no site buttons, real links instead of t.co). Up to ~2,000 characters in the HTTP feed; may be trimmed with "…" on ntfy. |
| `postedAt` | date | yes | When it was posted. |
| `timeApproximate` | bool | no | `true` when the site hid the exact time (Facebook: from "2h" labels, or when the engine saw it). |
| `fetchedAt` | date | yes | When the engine read it. |
| `url` | string | no | Link to the original post (email alerts have none). |
| `hasPhoto`, `hasVideo` | bool | yes | Attached media. |
| `place` | object | no | Where the post is about (see below). Missing when nothing could be placed. |
| `urgency` | int | yes | 3 = life safety (trapped, injuries, collapse, rollover, power lines down, tornado on the ground), 2 = damage and hazards (trees down, hail, flooding, roads closed, whiteout…), 1 = weather talk, 0 = other. Lists are in `config.yaml` (`urgency:`). "No injuries" / "non-injury" don't count. |
| `urgencyLabel` | string | yes | `top`, `high`, `weather`, `other` (same as `urgency`). |
| `keywordsMatched` | [string] | yes | The words that set the urgency. |
| `clusterId` | string | yes | Items with the same `clusterId` are the same event from different sources (close in time and place, similar words). The first item's `id`. |
| `alsoFrom` | [object] | no | On the first item of a cluster: short entries (`id`, `source`, `sourceKind`, `postedAt`, `url`) for the later duplicates. The duplicates are still in the feed as their own items. |

`place`:

| Field | Type | Meaning |
|---|---|---|
| `name` | string | Ready to show: `3 mi SW of Larimore, ND`, `Fremont, NE`, `Cass County, ND`, `near Omaha, NE`. |
| `lat`, `lon` | number | Point (4 decimals). |
| `precision` | string | `offset` (distance and direction from a town), `town` (town centre), `county` (county centre), `area` (only the source's home area was known: treat as rough, don't draw it as a precise pin). |
| `town`, `county`, `countyFIPS`, `state` | string | When known. `countyFIPS` is 5 digits (`38035`). |

Place names are found offline from the US Census town and county lists (11 states: ND SD NE MN IA KS MO WI MT WY CO).

### `engine-status`: is the engine alive? (one item)

```json
{"id": "engine-status", "engineVersion": "1.0.0", "startedAt": "…", "generated": "…",
 "chasing": true, "manualChasing": false, "positionAgeMinutes": 3.5, "positionNear": "4 mi from Larimore, ND",
 "pausedAll": false, "ntfyMessagesLeftToday": 180, "pingsToday": 2, "activeWarnings": 1, "itemsLast24h": 37,
 "sitePauses": {"facebook": "2026-12-11T22:10:00Z"},
 "sources": [{"id": "x-watch-list", "kind": "x", "state": "ok", "lastOk": "…", "problem": "…"}]}
```

`sources[].state`: `ok`, `checking`, `waiting` (not chasing / no warnings), `paused` (by the owner or after a site
warning), `problem` (errors; see `problem`/`lastError`), `needs setup`, `off`. The HTTP file has more per-source
fields (`name`, `note`, `lastRun`, `nextRun`, `foundTotal`, `everyMinutes`, `activeWhen`, `area`). The ntfy copy is
shortened (first 15 sources). If `generated` is old, the engine (or the PC) is off: show its age.

### `engine-pings`: pings sent to the phone in the last 24 h (newest first)

```json
{"id": "ping:3f2a…", "type": "first-storm", "title": "Tower going up 12 mi W of you",
 "message": "…", "priority": 4, "time": "2026-12-11T20:41:00Z", "sent": true,
 "url": "https://…", "lat": 41.2, "lon": -96.3}
```

`type`: `local-urgent`, `local-damage`, `nws-winter`, `nws-warning`, `first-storm`, `lightning`, `module`, or
whatever another tool sent. `url`, `lat`, `lon` are optional. Engine-health and test pings aren't in the ntfy copy.

### `lightning`: GOES lightning mapper flashes near you (HTTP only)

Only while chasing with a position from the app (source kind `glm`). Flashes from the last 15 minutes within
`within_miles` (default 30) of the last position:

```json
{"id": "glm:2026-12-11T20:40:20Z:41.312:-96.210", "time": "2026-12-11T20:40:20Z", "lat": 41.312, "lon": -96.21,
 "distanceMiles": 8.4, "direction": "WNW"}
```

`time` is the start of the 20-second GLM file. Positions are good to a few miles.

### `initiation-timing`: when the models start storms over a target (HTTP only)

Written by `research/initiation-timing` (spec 15), not by the engine, so it's missing until that tool has run on the
same PC. One item. Unlike the other feeds its keys are snake_case, as spec 15 and the Dashboard's reader have them:

```json
{"id": "initiation:2026-07-19:42.03,-97.42", "target": {"name": "Norfolk, NE", "lat": 42.03, "lon": -97.42, "box_km": 100},
 "generated_at": "2026-07-19T15:20:00Z", "window_start": "…", "window_end": "…",
 "summary": "Models start storms 21Z to 23Z (4 PM to 6 PM CDT)… Checked Sun 1520Z (10:20 AM CDT).",
 "forecast": {"storm": true, "time": "…", "early": "…", "late": "…", "runs_with_storm": 4, "runs": 4},
 "trend_hours": 1.5,
 "models": [{"model": "HRRR", "run": "14Z", "run_time": "…", "status": "storm", "ci_time_40dbz": "…",
             "ci_time_kain": "…", "uh_time": null, "cap_break_time": "…"}],
 "refs_chance": {"run": "12Z", "run_time": "…", "hours": [{"time": "…", "percent": 40}]},
 "problems": [], "replay": false, "image_url": "data:image/png;base64,…"}
```

`status`: `storm`, `already` (there at the first hour looked at), `quiet`, `missing` (couldn't be read; never treat it as
quiet). The file stays after the tool stops, so always show `generated_at` or the summary, which ends with its own time.

## 4. What the app sends to the engine

### Its position ("Where's the owner")

Every ~5 minutes while chasing, rounded to 2 decimals (~1 km). Either:

- **ntfy** (works from the hotspot, no tunnel): `POST https://ntfy.sh/<NTFY_POSITION_TOPIC>` with the body
  `{"lat": 47.91, "lon": -97.63, "time": "2026-12-11T20:41:00Z", "chasing": true}` (or just `47.91,-97.63`).
  About 120 messages a day from the hotspot's address, under ntfy's 250. The engine reads the topic every minute.
- **HTTP** (over Tailscale): `POST <engine>/api/position` with the same JSON and
  `Authorization: Bearer <ENGINE_API_TOKEN>`.

`"chasing": false` sends a position without turning chasing mode on. The engine keeps it in memory only, and counts
it as "chasing" for `chasing.position_max_age_minutes` (30) after it was sent.

### Pings from other tools (spec 14's storm detector, scripts)

`POST http://127.0.0.1:8765/api/ping` with `Authorization: Bearer <ENGINE_API_TOKEN>`:

```json
{"type": "first-storm", "title": "Tower going up 12 mi W of you", "message": "Cooling −18 °C in 10 min…",
 "priority": 4, "url": "https://…", "key": "tower-2026-12-11-2041", "cooldownMinutes": 30, "lat": 41.2, "lon": -96.3}
```

Only `title` is required. `key` + `cooldownMinutes` stop repeats. Answer: `{"sent": true|false, "reason": "…"}`
(quiet hours, type turned off, daily limit…). From the command line: `python -m stormengine ping --type first-storm
--title "…" --message "…" --priority 4`.

Priorities on the iPhone's ntfy app: 5 and 4 = Time Sensitive (5 only for life safety), 3 = normal, 1–2 = quiet.

## 5. For the app (spec 04 / spec 99)

- HTTP option: nothing to add; point the Background engine address at `https://…/feeds` and decode
  `RemoteFeed<LocalReportItem>`.
- ntfy option: add an `NtfyFeedTransport: RemoteFeedTransport` in ChaseKit that does section 2B and returns one merged
  envelope's bytes per feed, and pick it in `RemoteFeedClient.init(settings:cache:)` when the address looks like
  `ntfy://ntfy.sh/<feed-topic>` (spec 00 owns ChaseKit; it isn't changed by spec 05).
- A Codable sketch for LocalCore:

```swift
public struct EngineReport: Codable, Sendable, Identifiable {
    public struct Place: Codable, Sendable {
        public var name: String; public var lat: Double; public var lon: Double; public var precision: String
        public var town: String?; public var county: String?; public var countyFIPS: String?; public var state: String?
    }
    public struct Also: Codable, Sendable {
        public var id: String; public var source: String; public var sourceKind: String
        public var postedAt: Date?; public var url: String?
    }
    public var id: String; public var source: String; public var sourceKind: String; public var sourceId: String?
    public var author: String?; public var text: String; public var postedAt: Date; public var fetchedAt: Date?
    public var timeApproximate: Bool?; public var url: String?; public var hasPhoto: Bool?; public var hasVideo: Bool?
    public var place: Place?; public var urgency: Int; public var urgencyLabel: String?
    public var keywordsMatched: [String]?; public var clusterId: String?; public var alsoFrom: [Also]?
}
// let result = try await services.remoteFeeds.fetch("local-reports", as: EngineReport.self)
```
