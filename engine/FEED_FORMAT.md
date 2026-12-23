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

This is the only description of the format. `tests/fixtures/engine_output/` holds the engine's real output, written by
`tests/test_engine_output.py` and read by the app's own tests (`Packages/LocalCore/Tests/LocalCoreTests/EngineFeedTests.swift`).
After a change on purpose: `UPDATE_ENGINE_OUTPUT=1 python -m pytest tests/test_engine_output.py`, then run both.

## 2. Two ways to read it

ChaseKit's `RemoteFeedClient` does both: the PC first, the backup topic when the PC doesn't answer.

### A. From the PC (the main way)

`GET <address>/<feed>.json?since=<cursor>` with `Authorization: Bearer <app key>`. The address is typed in the app's
**Background engine** settings, like `https://<pc-name>.<tailnet>.ts.net/feeds` (README, "Reading the feed on the iPad").

- **Key:** `ENGINE_APP_KEY` in `.env`, sent in the header only and only over HTTPS. Wrong or missing → `401` with
  `{"error": "app key", …}`. Reading from the PC itself needs no key. The engine listens on `127.0.0.1` only.
- **Only what's new:** every answer adds `cursor` and `full` to the envelope. Send the cursor back as `since`:
  - `"full": true` → `items` is the whole feed (no cursor yet, or the engine restarted). Replace what you have.
  - `"full": false` → `items` holds only new and changed items (replace by `id`), and `removed` lists ids to drop.
- Answers are gzip-compressed. The feed holds the last `publish.keep_hours` (24 h), newest first. `publish.max_items` never cuts a road closure. A listed post that's edited and now says something else about a road comes as a new item, with `#2` after its `id`.
- The same feeds are also written whole to `engine/data/feeds/<feed>.json` for other tools on the PC.

### B. The private ntfy topic (the backup)

The engine also posts **new and changed items** to the topic in `.env` → `NTFY_FEED_TOPIC` (a long random name; treat
it like a password). Each message's `message` text is **one complete envelope** (compact JSON, at most ~3,900 bytes),
without `cursor`. Long texts are trimmed with "…".

1. `GET <ntfy server>/<topic>/json?poll=1&since=<last message id, or 12h the first time>`: one JSON object per line;
   keep `"event": "message"`.
2. Parse `message` as an envelope; skip other formats, refuse a higher `version`.
3. Merge items by `id` within a feed. A later message replaces an earlier copy.
4. ntfy keeps messages 12 hours, so the app keeps its own copy.

On ntfy: `local-reports` (a batch a minute at most; urgent ones at once), `engine-pings`, and `engine-status` about
hourly, without anything about your position. `lightning`, `damage-events`, `plow-log` and `initiation-timing` are only on the PC.
When ntfy's daily allowance runs low (250 messages a day per internet address) the engine sends fewer, bigger
batches and stops these before pings are affected.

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
| `timeApproximate` | bool | no | `true` when the site only gave a rough time (Facebook: "2h", "March 4"). |
| `timeUnknown` | bool | no | `true` when no time could be read (a feed item with no date, a hidden Facebook label). `postedAt` is then only when the engine found it. Show "time unknown", never an age; never ping or speak it. |
| `fetchedAt` | date | yes | When the engine read it. |
| `url` | string | no | Link to the original post (email alerts have none). |
| `hasPhoto`, `hasVideo` | bool | yes | Attached media. |
| `place` | object | no | Where the post is about (see below). Missing when nothing could be placed. |
| `urgency` | int | yes | 3 = life safety (trapped, injuries, collapse, rollover, power lines down, tornado on the ground), 2 = damage and hazards (trees down, hail, flooding, roads closed, whiteout…), 1 = weather talk, 0 = other. Lists are in `config.yaml` (`urgency:`). "No injuries" / "non-injury" don't count. |
| `urgencyLabel` | string | yes | `top`, `high`, `weather`, `other` (same as `urgency`). |
| `keywordsMatched` | [string] | yes | The words that set the urgency. |
| `clusterId` | string | yes | Items with the same `clusterId` are the same event from different sources (close in time and place, similar words). Two road posts share one only when they name exactly the same road. The first item's `id`. |
| `trust` | string | yes | `official` (the agency itself), `known` (established scanner account or media), `unconfirmed`. |
| `independentSources` | int | yes | How many different sources in the cluster say so. Reposts, and two accounts of one agency, count once. |
| `sourceType` | string | no | From the source lists: `sheriff`, `emergency`, `police`, `fire`, `roads`, `patrol`, `nws`, `power`, `county`, `city`, `state`, `scanner`, `tv`, `radio`, `paper`. |
| `origin` | object | no | What the post quotes or mentions ("via @agency"): `kind` (`quotes`, `mentions`), `source`, `url`, `postedAt`. It lends no trust: `trust` is always the label of whoever posted the words. Someone not on the lists is "a post on X", never a name. |
| `repostedBy` | string | no | Who passed it on, when the site itself marks it as a repost. The rest of the item is then the original post, with its own label. |
| `old`, `oldWhy` | bool, string | no | The post, its text or its photo was around before; `oldWhy` says how that's known. A closure is never old because of its words or photo, only by its own date. Don't put it on the map or read it out. |
| `topics` | [string] | no | `road`, `damage`. |
| `road` | object | no | `status`: `closed`, `blocked`, `noTravel`, `water`, `lines` (power lines on it), `reopened`. Optional `route` ("I-29"), `routeKey` ("I29", for matching 511; `HWY2` when the post didn't say which kind), `alsoRoutes`, `from`, `to`, `partly` (`true`: part of it is open again, and `from`, `to` are the part that isn't). When a post says both open and closed, closed wins. `reopened` only means the post says so: it never replaces a closure in its group, whoever wrote it, and is never pinged or read out. Show "a post says it reopened, check 511". |
| `damage` | object | no | `kinds`: `buildings`, `trees`, `lines`, `crops`, `vehicles`, `injuries`, `other`; `survey`: `planned` or `result` for a Weather Service survey. |
| `stayClear` | bool | no | An active rescue or closed area. |
| `trackRecord` | object | no | `checked` and `right` counts for this source, only once at least 10 were checked. |
| `verdict` | string | no | `true` or `false` (your tap, about this post only, not about others in its group), `backed` (another source said it). Missing = not confirmed, which isn't "wrong". |
| `alsoFrom` | [object] | no | On the first item of a cluster: short entries (`id`, `source`, `sourceKind`, `postedAt`, `url`) for the later duplicates. The duplicates are still in the feed as their own items. |

`place`:

| Field | Type | Meaning |
|---|---|---|
| `name` | string | Ready to show: `3 mi SW of Larimore, ND`, `Fremont, NE`, `Cass County, ND`, `near Omaha, NE`. |
| `lat`, `lon` | number | Point (4 decimals). |
| `precision` | string | `offset` (distance and direction from a town), `town` (town centre), `county` (county centre), `area` (only the source's home area was known: treat as rough, don't draw it as a precise pin). |
| `town`, `county`, `countyFIPS`, `state` | string | When known. `countyFIPS` is 5 digits (`38035`). |

Place names are found offline from the US Census town and county lists (11 states: ND SD NE MN IA KS MO WI MT WY CO).

Before anything is published, phone numbers, house numbers, exact coordinates and names in the usual patterns are taken
out of `text`. Links that aren't `http` or `https` are dropped.

### `damage-events`: one entry per damaged place (PC only)

For the damage finder (spec 16, `research/damage-finder`), which reads `engine/data/feeds/damage-events.json` with
`--damage`. Posts about the same place within 24 hours are one event. Damage known only to the county is left out,
because a county's middle point would mislead.

```json
{"id": "damage:bluesky:…", "clusterId": "bluesky:…", "time": "2026-05-18T00:15:05Z", "postedAt": "2026-05-18T18:00:09Z",
 "text": "…", "source": "KTIV News 4", "trust": "known", "independentSources": 2, "posts": 2, "kinds": ["buildings"],
 "links": ["https://…", "https://…"], "isSurvey": false, "surveyPlanned": false,
 "place": {"name": "St. Libory, NE", "lat": 41.082, "lon": -98.359, "precision": "town"}}
```

`time` is the first post's time, `postedAt` and `text` are from the most trusted one.

### `engine-status`: is the engine alive? (one item)

```json
{"id": "engine-status", "engineVersion": "1.0.0", "startedAt": "…", "generated": "…",
 "chasing": true, "manualChasing": false,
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

`type`: `local-urgent`, `local-damage`, `trusted-urgent`, `trusted-damage`, `road-closed` (these three off by default), `nws-winter`, `nws-warning`, `nws-graphics`, `first-storm`, `lightning`, `module`, or
whatever another tool sent. `url`, `lat`, `lon` are optional. Engine-health and test pings aren't in the ntfy copy.

### `lightning`: GOES lightning mapper flashes near you (HTTP only)

Only while chasing with a position from the app (source kind `glm`). Flashes from the last 15 minutes within
`within_miles` (default 30) of the last position:

```json
{"id": "glm:2026-12-11T20:40:20Z:41.312:-96.210", "time": "2026-12-11T20:40:20Z", "lat": 41.312, "lon": -96.21,
 "distanceMiles": 8.4, "direction": "WNW"}
```

`time` is the start of the 20-second GLM file. Positions are good to a few miles.

### `plow-log`: when a plow last drove each mile of highway (HTTP only)

Not an envelope, and it has no `since` cursor: `GET <address>/plow-log.json`, same app key and gzip as the others.
`?near=<lat>,<lon>&miles=120` keeps the pieces near there (`miles` is 120 when left out), `?after=<unix seconds>` the
pieces with a pass newer than that. A filter that isn't a number → `400`.

```json
{"generatedAt": "2026-12-23T18:30:00Z",
 "recordingSince": {"IA": "2026-12-23T12:02:00Z"},
 "gaps": {"IA": [["2026-12-23T14:00:00Z", "2026-12-23T15:10:00Z"]]},
 "states": {"IA": {"okAt": "2026-12-23T18:28:00Z", "error": null, "trucks": 361},
            "SD": {"okAt": null, "error": "South Dakota doesn't publish where its plows are", "trucks": 0}},
 "pieces": [{"s": "IA", "r": "US 20", "l": [[-95.1, 42.47], [-95.08, 42.47]], "p": {"E": 1798048259, "W": 1798040000}}]}
```

- `pieces`: about a mile each. `s` state, `r` route (`I-29`, `US 20`, `ND 3`), `l` the line as `[lon, lat]`, `p` the unix time
  of the last pass per direction (`N`, `E`, `S`, `W`: the way the truck went on that piece). A divided highway is one
  piece with both directions. Passes older than 72 hours are gone. A pass is a plow truck driving by; no state says
  whether its blade was down.
- **A road without a piece isn't "not plowed"**, it's "not seen". Say so, above all inside a gap.
- `gaps`: times over 20 minutes with nothing recorded (PC off, the state's list down) in the last 72 hours. The last one
  can still be going on (it ends at `generatedAt`). A few passes can fall inside a gap or before `recordingSince`,
  filled in from what the state still had.
- `states`: `okAt` the last good answer (`null` = none yet), `error` in plain words or `null`, `trucks` seen in the past
  hour. South Dakota is always there with its `error`.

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

### Its position

Every 5 minutes while a chase is open, rounded to 2 decimals (~1 km): `POST <engine>/api/position` with
`{"lat": 47.91, "lon": -97.63, "chasing": true}` and the app key. `"chasing": false` ends chasing mode. The engine
keeps it in memory only and counts it as "chasing" for `chasing.position_max_age_minutes` (30). The older way, through
an ntfy topic, is off unless `position_via_ntfy: true` is set under `chasing:`.

### Your true / false answers

`POST <engine>/api/vote` with `{"id": "<report id>", "verdict": "true" | "false" | ""}` (empty takes it back) and the app
key. They feed the source's track record.

### Pings from other tools (spec 14's storm detector, scripts)

`POST http://127.0.0.1:8765/api/ping` with `Authorization: Bearer <ENGINE_API_TOKEN>`:

```json
{"type": "first-storm", "title": "Tower going up 12 mi W of you", "message": "Cooling −18 °C in 10 min…",
 "priority": 4, "url": "https://…", "key": "tower-2026-12-11-2041", "cooldownMinutes": 30, "lat": 41.2, "lon": -96.3}
```

The engine refuses anything sent by a web page other than its own (`403`). Scripts and tools aren't affected.

Only `title` is required. `key` + `cooldownMinutes` stop repeats. Answer: `{"sent": true|false, "reason": "…"}`
(quiet hours, type turned off, daily limit…). From the command line: `python -m stormengine ping --type first-storm
--title "…" --message "…" --priority 4`.

Priorities on the iPhone's ntfy app: 5 and 4 = Time Sensitive (5 only for life safety), 3 = normal, 1–2 = quiet.
