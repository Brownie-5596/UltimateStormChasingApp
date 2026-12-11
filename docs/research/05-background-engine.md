# Research — 05 Background engine + phone pings

> Spec: `docs/specs/05-background-engine.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| ntfy (server + iOS app) | https://docs.ntfy.sh/ ✅ 200 · App Store https://apps.apple.com/us/app/ntfy/id1625396347 ✅ 200 (Free, iOS/iPadOS 15+) | HTTP pub/sub push notifications; JSON polling API | Apache-2.0 / GPLv2 dual (server); app free | Use as-is for pings (spec decision stands). Server v2.38.4 (Dec 8 2026), iOS app v1.7.0 (May 30 2026). It is a normal App Store app, so it works next to our sideloaded app. |
| Playwright for Python | https://playwright.dev/python/docs/api/class-browsertype ✅ · PyPI `playwright` 1.66.0 | Browser automation with persistent profiles | Apache-2.0 | `launch_persistent_context(user_data_dir, channel="chrome", headless=False)`. |
| Bluesky Jetstream | https://bsky.network/docs/jetstream/ ✅ | Lightweight JSON firehose over WebSocket | MIT/Apache-2.0 | Optional real-time path for followed Bluesky accounts. |
| IEMBot | https://mesonet.agron.iastate.edu/projects/iembot/ ✅ · RSS `https://weather.im/iembot-rss/wfo/{wfo}chat.xml` ✅ | Relays every NWS text product per office (XMPP, RSS, social) | free | Replaces the need for an NWWS-OI account for our purposes. |
| Nitter | https://nitter.net ✅ 200 (notice page) | Was the free X-to-RSS front end | AGPL | **Dead end:** X Corp sent cease-and-desist letters on 24 Aug and 8 Sep 2026; as of 10 Oct 2026 the maintainer has no legal counsel. Don't build on it. |
| RSS-Bridge | https://raw.githubusercontent.com/RSS-Bridge/rss-bridge/master/bridges/TwitterBridge.php ✅ | Self-hosted RSS for sites without feeds | Unlicense | `FacebookBridge.php` is **gone from master (404)**. The Twitter bridge still uses guest tokens (`GUEST_TOKEN_USES = 100`) — likely broken (unverified; guest access was cut in 2023 per community reports). Its `BlueskyBridge` exists but we can call Bluesky directly. |
| Home Assistant / n8n style IMAP watchers | — | Email → automation | various | Pattern only; plain `imapclient` is enough. |

Nothing off-the-shelf does "watch sheriff pages + scanner accounts, geocode, rank, push to phone" for free, so the engine
is still needed — but see §5: native X/Facebook notifications already cover part of "ping me".

## 2. Data sources

Legend: ✅ covers · ⚠️ partial · ❌ no · ? unknown.

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| X web (logged-in browser) | x.com | HTML / internal GraphQL JSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **ToS (eff. 2026-10-09): "crawling or scraping the Services in any form, for any purpose without our prior written consent is expressly prohibited"**; liquidated damages $15,000 per 1M posts viewed in 24 h | login | none — account risk | no | ✅ 200 (x.com/en/tos via curl) |
| X API v2 (pay-per-use) | https://docs.x.com/x-api/getting-started/pricing | JSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | X developer terms | **paid** credits | Post read $0.005, user read $0.010; same post re-read within a UTC day billed once; cap 3M post reads/month; one-time $20 credit after first purchase (+ up to $50 auto-recharge match), credits expire in 3 months | no | ✅ 200 |
| Facebook web (logged-in browser) | facebook.com | HTML | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Terms (eff. 2025-01-01): "You may not access or collect data from our Products using automated means (without our prior permission)"; Automated Data Collection Terms (eff. 2024-10-07) require "express written permission" | login | none — account risk | no | ✅ 200 |
| Facebook Graph API — Page Public Content Access | https://developers.facebook.com/docs/features-reference/page-public-content-access | JSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | needs **App Review** and **business verification** | app token | — | no | ✅ 200 |
| Meta Content Library | https://transparency.meta.com/researchtools/meta-content-library | web UI / API in Meta's sandbox | not real-time | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | academic / non-profit researchers only | application | free | no | ✅ 200 |
| Bluesky AppView | `https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed` · search on `https://api.bsky.app/xrpc/app.bsky.feed.searchPosts` | JSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Bluesky dev guidelines | no | "generous" (no number); auth'd PDS calls 3000/5 min per IP; `createSession` 30/5 min, 300/day | no | getAuthorFeed ✅ 200 · search ✅ 200 on api.bsky.app, ❌ 403 on public.api, ❌ 403 with `cursor` |
| Bluesky Jetstream v2 | `wss://jetstream.us-east.bsky.network/xrpc/network.bsky.jetstream.subscribeEvents?collections=app.bsky.feed.post&dids=…` | JSON over WebSocket | real-time | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | free, no auth for live tail | no | ≤100 collections, ≤10,000 DIDs per subscription | no | docs ✅; v1 host `jetstream2.us-east.bsky.network` answered 426 (WebSocket upgrade required = alive) |
| County alert email (Everbridge, CodeRED, Rave/Smart911, Hyper-Reach, Civic Ready, Nixle) | per county, see table below | email / SMS / voice | as issued | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ✅ (Alert Iowa) | ⚠️ | per vendor | sign-up | free to residents | no | see below |
| Nixle public pages | `https://nixle.us/county/{st}/{county}/` | HTML | as issued | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ? | ? | Everbridge | no | — | no | ✅ 200 (Douglas NE page: "no active notifications"; no RSS link) |
| Gmail / IMAP mailbox | imap.gmail.com:993 | IMAP IDLE | push-ish | n/a | | | | | | Google ToS | app password (needs 2-Step Verification) or OAuth | — | — | (unverified: Google help pages not fetched; 3rd-party guides agree) |
| NWS API | https://api.weather.gov (docs https://www.weather.gov/documentation/services-web-api ✅) | GeoJSON / JSON-LD | live; `cache-control: max-age=5` on alerts | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | open data; **User-Agent required** | no (key "in the future") | "not public… generous"; over-limit clears ~5 s | no | ✅ 200 (`/alerts/active?area=…`, `/products/types/LSR/locations/FSD`) |
| NWWS-OI | https://www.weather.gov/nwws/nwws_oi_request ✅ | XMPP | real-time | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | account by email to NWWS.Issue@noaa.gov; "10 days or more" | account | one connection per system | no | ✅ 200 |
| IEM (LSR GeoJSON, IEMBot RSS, text archive API) | https://mesonet.agron.iastate.edu/api/ ✅ | GeoJSON / RSS / JSON | ~1 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | free | no | none published | no | ✅ 200 |
| mPING API | https://mping.ou.edu/license.html ✅ | GeoJSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | research licence has 48 h delay; app licence display-only | token | — | no | ✅ docs, 401 without key |
| SpotterNetwork feeds | https://www.spotternetwork.org/feeds/gr.txt ✅ | GR placefile | ~1 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | SN terms | no | — | no | ✅ 200 (already in Storm Radio) |
| ntfy.sh public server | https://ntfy.sh · limits `https://ntfy.sh/v1/account` | HTTP / JSON | instant | — | | | | | | ntfy terms: free use "subject to rate limits" | no (optional account) | **anonymous: 250 messages/day per IP, 12 h message cache, 4,096-byte messages, 5 emails/day, 0 phone calls, 2 MB attachments / 20 MB total, 3 h attachment expiry, 200 MB/day bandwidth; requests: 60 burst then 1 per 5 s; 30 open subscriptions** | no | ✅ live `/v1/account` JSON + docs/publish.md "Limitations" |
| Utility outage data (PowerOutage.us, EAGLE-I) | poweroutage.us · eagle-i.doe.gov | — | 15 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | PowerOutage.us: personal non-commercial site licence; API is paid. EAGLE-I: yearly archives only | — | — | — | ⚠️ 403 / 404 to scripts (terms from search snippets) — skip |

### County alert systems seen (not exhaustive; county pages, fetched or from search results)

| State | What we found | Feed? |
|---|---|---|
| ND | County by county: Grand Forks County & city **CodeRED**; Cass + Clay (MN) **"Cass Clay Alerts" (Everbridge)**, replaced CodeRED 2020; LaMoure **Everbridge**; Morton **Hyper-Reach** (replaced CodeRED) ✅ mortonnd.gov/hyperreach; Divide CodeRED; Barnes/Ransom own systems | none public found |
| SD | Pennington **PubWarn** + 888777 text ✅ pennco.org/pubwarnmsg; Nixle page exists for Pennington (old); Minnehaha unknown | none found |
| NE | Douglas County: **CodeRED** + new **ReachWell** app ("Douglas-Omaha Alerts", WOWT Mar 2026; county site 403 to scripts); NE State Patrol email subscription for AMBER/EMA alerts ✅ statepatrol.nebraska.gov/services/subscribe-amber-ema-alerts | NSP email |
| MN | Trend CodeRED → **Everbridge** (Clay, Beltrami, Goodhue, Steele, Dakota); Olmsted **CodeRED** ✅; Minneapolis Smart911 | none found |
| IA | **Alert Iowa** statewide (Rave / Smart911), free to counties, 92–93 of 99 counties; text `COUNTYNAMEIA` to 67283 or alert.iowa.gov ✅; Route Fifty (2022) says Rave can push to RSS, but no public RSS URL found | (unverified) |
| KS | Johnson **NotifyJoCo** ✅; Sedgwick **Civic Ready** (CivicPlus) ✅; Douglas KS "Northeast Kansas Regional Notification System" | none found |

All these vendors offer **email delivery** in their sign-up forms per the county pages and search results (CodeRED
confirmed on Grand Forks' FAQ via search; others unverified one by one). So one dedicated mailbox subscribed to every
county near both bases is the universal ingestion path.

## 3. Gaps and blockers

- **X and Facebook automation breaks their terms.** Both ToS forbid automated collection without written permission;
  the risk is suspension of the logged-in account (not legal action at this tiny scale — X's liquidated-damages clause
  starts at >1,000,000 posts per 24 h). There is **no documented "safe" polling rate**. Anecdotal reports (marked
  anecdotal): StormTrack-style and scraping-community posts (twscrape GitHub issue #175, Indie Hackers post) describe
  stealth Playwright accounts suspended within ~36 h to 3–14 days at *scraper* volumes, and one user locked after
  ~49 requests then a 15-min cooldown. A person-like pattern (one list page every few minutes) is far below that, but
  nobody can promise it's safe. Facebook shows "You're temporarily blocked / going too fast" and checkpoints; logged-out
  Page viewing hits a login wall after a few posts (Apify issue threads, anecdotal).
- **Free X alternatives are gone:** API free tier replaced by pay-per-use; Nitter under C&D; RSS-Bridge Facebook bridge
  removed. **Facebook Graph API** needs App Review + business verification — not realistic for a personal app.
- **Windows services can't show a browser or tray icon.** Microsoft: "Services cannot directly interact with a user as
  of Windows Vista" (learn.microsoft.com interactive-services ✅). A headed, logged-in Chrome must run in the user's
  session → use Task Scheduler "At log on" (or the Startup folder), not a service.
- **Browser profile can't be Chrome's default profile.** Playwright docs: "automating the default Chrome user profile
  is not supported" and two instances can't share one `user_data_dir`. Use `engine/.profile/` (git-ignored).
- **Datacenter IPs + logged-in social accounts** draw extra checks (anecdotal). Keep the browser on the home PC.
- **ntfy.sh limits.** 250 messages/day per IP anonymous, 12 h retention, topics are public to anyone who knows the name,
  `auth-default-access` deny-all only on a self-hosted server. Reserved/protected topics need a paid ntfy.sh tier.
  If exceeded repeatedly, IPs can be temporarily banned (docs tip).
- **Self-hosted ntfy + iOS:** iOS instant delivery needs `upstream-base-url: "https://ntfy.sh"`; the self-hosted server
  then forwards only a poll request (message ID + SHA-256 of the topic URL) and the phone fetches the text from our
  server. Without it, "delivery can take hours". The phone must be able to reach our server (else it shows "New message").
- **iOS ntfy priorities** (source `ntfy-ios` `NotificationContent.swift` ✅): 1–2 = passive, 3 = active, **4 = Time
  Sensitive**, **5 = Time Sensitive, or Critical Alert** if the user enabled critical alerts for the topic and iOS
  granted it. Critical-alert support is in the **unreleased v1.8.0** notes ("bypass silent mode and Do Not Disturb");
  the App Store v1.7.0 gives Time Sensitive (breaks through Focus if the owner allows ntfy's Time Sensitive notifications in
  that Focus). The ntfy FAQ still calls the iOS app "bare bones and… a little buggy".
- **SMS-only county alerts** can't be read by the engine. Workaround (untested): an iPhone Shortcuts "Message"
  automation that forwards texts from the alert short code to an ntfy topic or email.
- **Gmail:** regular passwords no longer work for IMAP; need 2-Step Verification + app password (or OAuth). Gmail API
  push (`users.watch`) needs a Google Cloud Pub/Sub topic — more setup than IMAP IDLE for no benefit here.
- **Always-on free cloud:** Oracle Always Free gives 2 × E2.1.Micro (1/8 OCPU, 1 GB) and A1 Flex **1,500 OCPU-h +
  9,000 GB-h/month (= 2 OCPU / 12 GB)**, 200 GB block storage, 10 TB egress; but **idle instances are reclaimed**
  (7 days with p95 CPU < 20 % and network < 20 % — a light engine qualifies) and idle accounts (30 days) can be
  suspended. Google Cloud free tier: 1 e2-micro in us-west1/us-central1/us-east1, 30 GB disk, **1 GB egress/month**.
  Card required for both (Oracle page; GCP unverified here).

## 4. Recommendation

- **Stack (Python 3.11+, Windows first):** `playwright` 1.66, `httpx` 0.29, `feedparser` 6.0.14, `imapclient` 4.3,
  `apscheduler` 3.11, `fastapi` 0.167 + `uvicorn` for the localhost page, `pystray` 0.19.5 for the tray, `geopy`
  2.5 only as a fallback geocoder, `websockets` for Jetstream (optional), `atproto` 0.0.75 only if auth'd Bluesky is ever
  needed (not now). Plain `requests`/`httpx` to ntfy — the PyPI package named `ntfy` is an unrelated GPL CLI, skip it.
- **Process model:** one asyncio process; each source is a plugin `async def poll() -> list[Item]` with its own
  interval, jitter, and backoff; start with Task Scheduler "At log on" running `start_engine.bat` (venv + `pythonw`);
  console window or tray shows status; localhost page on `127.0.0.1:8765`.
- **X watcher:** one dedicated **X List** holding all watched accounts → refresh one page instead of N profiles.
  `launch_persistent_context("engine/.profile", channel="chrome", headless=False, viewport≈1280×900)`; read posts by
  listening to the page's own timeline JSON responses (`page.on("response")`, URL contains `ListLatestTweetsTimeline`
  / `UserTweets`) with DOM `article[data-testid="tweet"]` as fallback (both are community-documented, change often —
  unverified). Cadence (judgment, not a documented safe rate): only while chasing mode is on or a watch/warning covers
  a watched county; reload every 4–6 min ±30 % jitter; no scrolling beyond the first screen; pause 2 h on any
  "Something went wrong / rate limit / verify" page and ping the owner; daily cap ~150 loads.
- **Facebook watcher:** rotate pages; one page load every ~3 min, each Page no more than every 20–30 min; first screen
  only (`[role="article"]`); hard stop + ping on checkpoint / "temporarily blocked" / login wall. Note Meta allows one
  personal account per person, so a "burner" account itself breaks Meta's rules; X allows multiple accounts.
- **Bluesky:** `getAuthorFeed` per followed account every 2 min (cheap), plus optional keyword `searchPosts` on
  `api.bsky.app` with `since=` (no cursor). Jetstream (`dids=` filter) is the upgrade if near-instant matters.
- **Email:** dedicated Gmail (or any IMAP) with app password; `imapclient` IDLE on INBOX; vendor-specific parsers keyed
  on From/subject (Everbridge, CodeRED, Rave/Smart911, Nixle, Hyper-Reach, Civic Ready); unknown senders → raw text item.
- **NWS:** api.weather.gov alerts (`User-Agent: (UltimateStormChasingApp, contact-email)` from `.env`), IEMBot RSS for
  LSR/SPS text, IEM `lsr.geojson`. Skip NWWS-OI (account, single connection, no gain over IEMBot for this use).
- **Pings:** ntfy.sh with a long random topic name (≥ 24 chars) per ping class, `X-Priority` 5 for "trapped / injuries /
  tornado on ground near you", 4 for other urgent, 3 for info; `X-Tags`, `X-Click` to the original post; quiet hours
  in the engine. Keep a daily budget counter and read `GET https://ntfy.sh/v1/account` (`stats.messages_remaining`).
- **Feed transport (default):** same ntfy.sh, separate `…-feed` topic: one JSON item per message (≤ 4 KB, text trimmed),
  app polls `GET /<topic>/json?poll=1&since=<last id>` every 60 s (well under 1 request/5 s) and keeps its own history.
  Batch several items into one message when `messages_remaining < 80`. Document in `engine/FEED_FORMAT.md` as
  GeoJSON-ish `Item` objects (same model as spec 04).
- **Upgrade path when limits bite:** run ntfy server on the PC (`ntfy.exe` from the v2.38.4 Windows zip, `sc create ntfy
  binPath="C:\path\ntfy.exe serve" start=auto`, `auth-default-access: deny-all`, `upstream-base-url: "https://ntfy.sh"`)
  and expose it with **Tailscale Funnel** (free on all plans, ports 443/8443/10000, beta, unspecified bandwidth limits) —
  no domain needed. Cloudflare named Tunnel needs your own domain; Quick Tunnels are "for testing and development".
- **Where's the owner:** app publishes a rounded position (2 decimals ≈ 1 km) to a random `…-pos` ntfy topic every 5 min
  in chasing mode (~120 msgs/day from the hotspot IP, under 250); engine subscribes. Never logged to the repo.
- **Optional cloud half:** if the PC can't stay on, run everything **except** the X/Facebook browser on an Oracle A1
  or GCP e2-micro VM (systemd). Expect Oracle idle-reclaim risk; GCP's 1 GB egress is fine for ntfy-based transport.
- **Skip:** Nitter, RSS-Bridge for X/Facebook, Graph API, Meta Content Library, PowerOutage.us, NWWS-OI, GitHub Pages /
  gists for a minute-by-minute feed (Pages: 10 builds/hour soft limit, 100 GB/month; R2's `r2.dev` URL is "rate-limited
  … development only").

## 5. Decisions that change the plan

- **Critical / Time-Sensitive pings are possible after all — through the ntfy app, not ours.** RULES says "no critical
  alerts" (true for our sideloaded app). ntfy iOS maps priority 4–5 to Time Sensitive today and priority 5 to real
  Critical Alerts in the upcoming v1.8.0. Specs 05 and 12 should use priority 5 only for life-safety items.
- **Feed transport:** keep ntfy as default, but design for its anonymous limits (250 msgs/day/IP, 12 h, 4 KB); add the
  self-hosted-ntfy + Tailscale Funnel option. Cloudflare tunnel needs a paid domain; quick tunnels are test-only.
- **X has no free read path left** (no free API tier, Nitter under C&D). Browser automation stays, with an X *List* as
  the single watched page. Add an "optional key" X API plugin (pay-per-use, ~$0.005 per new post read; a few dozen
  accounts over a season is likely tens of dollars — estimate, not quoted).
- **Facebook:** Graph API is out (App Review + business verification); browser automation only, slower than X.
- **Windows: Task Scheduler at log-on, not a Windows service** (services can't show the browser/tray).
- **Split engine option:** browser on the home PC, everything else may run on a free VM.
- **Mention native app notifications** (X bell, Facebook Page "All posts") in `engine/README.md` as the zero-risk first
  step; the engine adds the map feed, dedupe and ranking.
- **Iowa is easy:** Alert Iowa covers ~92 counties with one Rave/Smart911 sign-up → email ingestion.

## 6. Open questions for the owner

- ~~Main accounts or separate ones?~~ **Answered 2026-12-11:** use a **separate X account** for the watcher. The owner
  already has two Facebook accounts (personal and gaming) and doesn't mind which one is used. Use the **gaming** account,
  so a lock never touches the personal one. Meta's rules allow one personal account per person, so that account carries
  a lock risk either way. The engine must stay slow and logged-in-human-like (see section 3).
- ~~Will the PC stay on at home while you chase?~~ **Answered 2026-12-11: the owner is fine with local reports as long as
  the engine runs on his own computer.** Build the engine for the home PC only; the free-cloud-VM half is not needed.
- Create a dedicated mailbox (e.g. a new Gmail with 2-Step Verification + app password) and subscribe it by email to:
  Grand Forks CodeRED, Cass Clay Alerts, Douglas County CodeRED/ReachWell, NSP AMBER/EMA, Alert Iowa counties, etc.
- Pay for the X API as an optional plugin, yes or no?
- Install the ntfy app on the iPhone and allow its **Time Sensitive** notifications in your Focus modes.
- Want a free Tailscale account later (for the self-hosted feed option)?
