# Research — 04 Feed › Local: local reports, who-to-call, report formatter

> Spec: `docs/specs/04-local-reports.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Scope note: the "watching X / Facebook / email" half of local reports lives in spec 05 and is researched in
`docs/research/05-background-engine.md`. This file covers what the **app** reads itself, the **who-to-call** data, and
the **report formatter** targets.

## 1. Already exists

| Name | Link | What it does | License | What to copy / learn |
|---|---|---|---|---|
| Storm Radio (our base) | (private copy in this repo) | Already shows NWS LSRs, SpotterNetwork and mPING reports, damage-survey parsing | ours | Reuse its LSR parser and map pins; don't rebuild LSR fetching. The Storm Radio "local scanner news accounts" link list could not be read from here (the original repo isn't attached to this session) — the build session should copy it from `Brownie-5596/stormRadio` read-only. |
| IEM Local Storm Report app + GeoJSON | https://mesonet.agron.iastate.edu/lsr/ ✅ 200 on 2026-12-11 | Map/table of LSRs with filters; GeoJSON service | free, IEM (Iowa State) | Use `https://mesonet.agron.iastate.edu/geojson/lsr.geojson?states=ND,SD&hours=72` (✅ 200, returned 23 features with `wfo,type,magnitude,city,county,state,source,remark,valid,lat,lon,typetext`). Good fallback when api.weather.gov is slow. |
| IEMBot RSS per NWS office | https://weather.im/iembot-rss/wfo/fgfchat.xml ✅ 200 | Every text product an office issues (AFD, LSR, SPS, warnings) as RSS, minutes after issuance | free (IEM) | Cheap way to get "the office just issued an LSR/SPS" without NWWS. Room names are `<wfo>chat` (e.g. `oaxchat`, `fsdchat`). Project page: https://mesonet.agron.iastate.edu/projects/iembot/ ✅ |
| SPC storm reports | https://www.spc.noaa.gov/climo/reports/today.csv ✅ 200 | Preliminary filtered reports (torn/wind/hail) | US Gov, public domain | Already-deduped national list; lag is longer than LSRs. Optional source. |
| mPING app / API | https://mping.ou.edu/ ✅ 200 | Crowd reports; API v2 at `/mping/api/v2/reports` (401 without token) | licensed per tier (see §2) | Report formatter can submit only with an "App" or "Commercial" license key. |
| SpotterNetwork | https://www.spotternetwork.org/ ✅ 200 | Positions + storm reports for registered spotters | SN terms | The old public API was announced as discontinued in a 2020 newsletter (StormTrack thread, unverified exact date). No current public report-submission API found → formatter should open SN's web reporting page instead. |
| X / Facebook native notifications | (in the X and Facebook iPhone apps) | Per-account "bell" notifications in X; "All posts" notifications for a followed Facebook Page | free, inside ToS | **Makes the "ping me" part of local reports partly unnecessary**: the owner can turn on per-account notifications for Omaha Scanner, sheriff pages, etc. on the iPhone at zero account risk. Our feed is still needed for the map, merge, ranking and replay. (Feature exists in both apps; not tested here — needs a login.) |
| Commercial aggregators (Dataminr, X Pro/TweetDeck) | — | Real-time social alerting | paid (X Pro needs Premium) | Out of scope (free only). |

Nothing found that already combines NWS LSRs + local social posts + who-to-call for the Plains, so spec 04 is not redundant.

## 2. Data sources

Legend: ✅ covers · ⚠️ partial · ❌ no · ? unknown.

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Engine feed (spec 05) | ntfy topic JSON (see 05 research) | JSON lines | ~1–5 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ours | no | ntfy.sh anon: 250 msgs/day per IP, 12 h cache | cache last items | n/a |
| NWS LSR products | `https://api.weather.gov/products/types/LSR/locations/{WFO}` | JSON-LD + text | as issued | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain; User-Agent required | no | rate limit "not public… generous"; `cache-control: max-age=5` seen on alerts | cache | ✅ 200 on 2026-12-11 |
| IEM LSR GeoJSON | `https://mesonet.agron.iastate.edu/geojson/lsr.geojson?states=..&hours=..` | GeoJSON | ~1 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM free data | no | be polite (no published limit) | cache | ✅ 200 |
| IEMBot RSS | `https://weather.im/iembot-rss/wfo/{wfo}chat.xml` | RSS 2.0 | as issued | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM free | no | none published | cache | ✅ 200 |
| Bluesky AppView (no auth) | `https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed?actor=…` | JSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Bluesky dev terms | no | "generous", undocumented numbers | cache | ✅ 200 |
| Bluesky search (no auth) | `https://api.bsky.app/xrpc/app.bsky.feed.searchPosts?q=…` | JSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | as above | no | **cursor/paging returns 403 without auth**; `public.api.bsky.app` search returns **403** | no | ✅ 200 (api.bsky.app) / ❌ 403 (public.api) |
| mPING API v2 | `https://mping.ou.edu/mping/api/v2/reports` | GeoJSON | live | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Research licence: data minus last 48 h, no submit; App licence: submit + last 15 min within 250 km, display-only; Commercial: full | yes (`Authorization: Token …`) | per licence | no | ⚠️ 401 without key (expected); docs ✅ https://mping.ou.edu/license.html |
| NWS county ↔ office file | https://www.weather.gov/source/gis/Shapefiles/County/c_16ap26.zip | Shapefile (STATE, CWA, COUNTYNAME, FIPS, LAT, LON) | ~yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | — | ✅ bundle | ✅ 200, 18.9 MB |
| NWS office main numbers | `https://www.weather.gov/{wfo}/` page footer | HTML | rare | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | no | — | ✅ bundle | ✅ all 20 offices fetched |
| ND sheriffs list (ND POST Board) | https://post.nd.gov/LawEnforcementAgencies/SheriffsDepartments.html | HTML (name, address, phone, fax) | ad hoc | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | public gov page | no | — | ✅ bundle | ✅ 200 |
| NE PSAP contacts (NE Public Service Commission, 8/1/2025) | https://psc.nebraska.gov/sites/default/files/doc/PSAP%20Contacts%20-%20Web%20Version%208.1.2025.pdf | PDF table with a **Non-Emergency** column | ~yearly | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | public gov doc | no | — | ✅ bundle | ✅ 200 |
| MN / KS sheriffs' associations | https://www.mnsheriffs.org/current-sheriffs · https://www.kansassheriffs.org/county_map | HTML | ad hoc | ❌ | ❌ | ❌ | ⚠️ names only | ❌ | ? | association sites | no | — | — | MN ✅ 200 (no phone numbers on page) · KS ⚠️ connection reset from here |
| SD / IA sheriffs' associations | sdsheriffs.org · iowasheriffs.org | — | — | ❌ | ? | ❌ | ❌ | ? | ❌ | — | — | — | — | ❌ proxy 502 from here (unverified) |
| HIFLD Local Law Enforcement Locations (archived) | DataLumos project 239493 · NASA NCCS mirror `maps.nccs.nasa.gov/.../hifld_open/law_enforcement/FeatureServer/1` | GDB/GeoJSON/SHP | **frozen: data dated 2019-06-27** | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | public domain (HIFLD Open) | no | — | ✅ | ⚠️ DataLumos 403 to scripts; NCCS mirror 502 via proxy (both from search results) |
| EIA-861 Service Territory 2025 | https://www.eia.gov/electricity/data/eia861/zip/f8612025.zip (`Service_Territory_2025.xlsx`) | XLSX: utility × county | yearly (2025 data released Oct 2026) | ✅ 38 utilities | ✅ 72 | ✅ 150 | ✅ 170 | ✅ 182 | ✅ 150 | US Gov, public | no | — | ✅ bundle | ✅ 200, 4.8 MB |
| HIFLD Electric Retail Service Territories (archived) | DataLumos project 239091; Data Rescue Project https://portal.datarescueproject.org/datasets/hifld-open-electric-retail-service-territories/ | GeoJSON/SHP polygons | frozen (ORNL pub. 2024-09-30) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | — | ✅ | Data Rescue ✅ 200; DataLumos ⚠️ 403 to scripts |
| Utility outage pages | see table below | HTML/JS maps | live | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | each utility's ToS | no | — | numbers ✅ | mixed |
| CMS Hospital General Information | https://data.cms.gov/provider-data/dataset/xubh-q36u (CSV + JSON API) | CSV / JSON (name, address, phone, `emergency_services`) | quarterly (modified 2026-10-26) | ✅ (47 in ND) | ✅ | ✅ | ✅ | ✅ | ✅ | US Gov open data | no | — | ✅ bundle (needs geocoding) | ✅ 200 |
| Census Gazetteer places | https://www2.census.gov/geo/docs/maps-data/data/gazetteer/2025_Gazetteer/2025_Gaz_place_national.zip | TSV with lat/lon | yearly | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | — | ✅ bundle | ✅ 200 |
| Census Geocoder | https://geocoding.geo.census.gov/geocoder/ | REST | — | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | no | batch up to 10k (from docs, unverified here) | build-time only | ✅ 200 |
| State road-condition lines | https://www.weather.gov/oax/road | HTML list | rare | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public | no | — | ✅ bundle | ✅ 200 |

### NWS offices covering the six states (computed from `c_16ap26` county file, counties per state)

Main numbers copied from each office's official page footer (✅ fetched 2026-12-11). Spotter lines are **not published**
on any office page we checked — they are given out at spotter training; leave a per-office "spotter line" field that
the owner fills in by hand.

| WFO | Office | Main number | Counties served |
|---|---|---|---|
| BIS | Bismarck, ND | 701-250-4224 | ND 36 |
| FGF | Grand Forks, ND | 701-772-0720 | ND 17, MN 18 |
| ABR | Aberdeen, SD | 605-225-0519 | SD 26, MN 2 |
| FSD | Sioux Falls, SD | 605-330-4247 | SD 24, IA 11, MN 8, NE 2 |
| UNR | Rapid City, SD | 605-341-9271 | SD 16 |
| OAX | Omaha/Valley, NE | 402-359-5166 | NE 30, IA 8 |
| GID | Hastings, NE | 402-462-4287 | NE 24, KS 6 |
| LBF | North Platte, NE | 308-532-4936 | NE 26 |
| CYS | Cheyenne, WY | 307-772-2468 | NE 8 |
| GLD | Goodland, KS | 785-899-7119 | KS 13, NE 3 |
| DDC | Dodge City, KS | 620-225-6514 | KS 27 |
| ICT | Wichita, KS | 316-942-3102 | KS 26 |
| TOP | Topeka, KS | 785-234-2592 | KS 23 |
| EAX | Kansas City/Pleasant Hill, MO | 816-540-6132 | KS 7 |
| SGF | Springfield, MO | 417-863-8028 (business) | KS 3 |
| DMX | Des Moines, IA | 515-270-2614 | IA 51 |
| DVN | Quad Cities, IA/IL | 563-386-3976 | IA 21 |
| ARX | La Crosse, WI | 608-784-7294 | IA 8, MN 7 |
| MPX | Twin Cities, MN | 952-361-6670 | MN 42 |
| DLH | Duluth, MN | 218-729-6697 | MN 10 |

Note: CWA field can hold more than one office for split counties — handle multi-valued `CWA`.

### Utility outage lines (checked on the utility's own page unless noted)

| Utility | States (of ours) | Outage line | Source / check |
|---|---|---|---|
| OPPD | NE (Omaha) | 1-800-554-6773 | oppd.com/outages ✅ 200 |
| Otter Tail Power | ND, MN, SD | 800-257-4044 | otpco.com/outages ✅ 200 |
| MidAmerican Energy | IA, NE, SD | 1-800-799-4443 (electric) | midamericanenergy.com (page text) ✅ |
| Black Hills Energy | SD, NE, IA, KS | 888-890-5554 | blackhillsenergy.com/outages ✅ 200 |
| NorthWestern Energy | SD, NE | 800-245-6977 | northwesternenergy.com/outages ✅ 200 |
| Minnesota Power | MN | 1-800-228-4966 | mnpower.com ✅ (404 page footer) |
| Montana-Dakota Utilities | ND, SD | 800-638-3278 | montana-dakota.com (footer of a 404 page) ⚠️ |
| Xcel Energy | ND, SD, MN | 1-800-895-1999 | ⚠️ from news/third-party search results; Xcel page is JS-only |
| NPPD | NE | 1-877-ASK-NPPD (1-877-275-6773) | ⚠️ nppd.com 403 to scripts; number from search snippet of nppd.com/contact-us |
| LES (Lincoln) | NE | unknown | ❌ les.com 403 to scripts — fill by hand |
| Alliant, Evergy | IA, MN / KS | unknown | pages load but numbers are JS-rendered — fill by hand |
| Rural electric co-ops | all | per co-op | EIA-861 lists them per county; numbers must be collected by hand (e.g. Nodak Electric for Grand Forks County) |

PowerOutage.us: personal/non-commercial website licence; the API is a separate paid product (`poweroutage.us/legal/apitermsofuse`,
⚠️ 403 to scripts; terms from search snippets). Not used. ORNL EAGLE-I publishes county outage data only as yearly
archives (no free live feed found).

### Other who-to-call numbers

- Road conditions (NWS OAX list, ✅): NE 511 / 800-906-9069 out of state; IA 511 / 800-288-1047; SD 511 / 866-697-3511;
  MN 511 / 800-542-0220 (also on 511mn.org help page ✅); KS 800-585-7623 (⚠️ older number, KanDrive page doesn't list
  an out-of-state number); ND 511 / 1-866-696-3511 (from dot.nd.gov search snippet, page ✅ 200 but number not re-found).
- Highway patrol: Nebraska State Patrol Highway Helpline **\*55** ✅ (statepatrol.nebraska.gov/contact). Iowa's \*55 was
  retired in 2003 (Radio Iowa). ND, SD, MN: no star code found — use 911. KS \*47 only in a 1996 NHTSA list (unverified now).

## 3. Gaps and blockers

- **No push into the sideloaded app.** The app can only see engine items while it is running. Workaround: the app
  already runs in the background with the radio's audio session, so it can poll the engine feed and Bluesky every
  1–2 min and fire **local** notifications; urgent items also go to the separate ntfy app (spec 05).
- **Bluesky search quirks.** Unauthenticated search works only on `api.bsky.app`, not the cached `public.api.bsky.app`
  (403), and paging with `cursor` returns 403. Workaround: poll `searchPosts?q=…&since=<ISO time>&limit=25` (no cursor)
  or, better, follow a curated list of accounts with `getAuthorFeed`. Bluesky's own docs: AppView "direct endpoints do
  not support authentication… generous rate-limits" (raw docs on GitHub ✅).
- **Sheriff non-emergency numbers have no national live dataset.** HIFLD Open was switched off on 2025-08-26; the
  archived Law Enforcement Locations is a 2019 snapshot. Workaround: ND from ND POST list, NE from the PSC PSAP list
  (it has a real "Non-Emergency" column, best of all), MN/SD/IA/KS seeded from the HIFLD 2019 archive and marked
  "verify", then hand-edited. Ship as editable per-state JSON.
- **Utility polygons are coarse.** HIFLD retail territories fall back to whole counties where ORNL lacked geometry.
  Workaround: show *all* utilities EIA-861 lists for the county (usually 2–6) and let the owner star the right one.
- **Spotter lines aren't public.** Leave a hand-filled field.
- **Geocoding place names offline.** Census Gazetteer places + the county file give a free offline gazetteer; "3 mi SW of
  Larimore" style text needs a small parser. Nominatim's public server (usage policy ✅ 200) allows max 1 request/s and
  forbids heavy use — use it only in the engine, never as the main path.
- **mPING submission needs an App/Commercial key**; SpotterNetwork has no current public submit API we could find.
  Workaround: formatter copies text and opens the mPING app / SN web form.
- **Calling from the iPad**: a Wi-Fi iPad can't place cell calls itself; `tel:` links hand off to the iPhone via
  Continuity only if both are on the same Apple ID with "Calls on Other Devices" enabled (iOS feature, not tested here).

## 4. Recommendation

- **Feed › Local sources (app-side):** engine feed (spec 05), NWS LSRs via the existing StormRadioCore path with IEM
  `lsr.geojson` as fallback, IEMBot RSS for the offices near you (new LSR/SPS within minutes), Bluesky `getAuthorFeed`
  for a curated account list (+ optional `searchPosts` on `api.bsky.app` with `since=`), any RSS the user adds.
  Poll every 60–120 s while chasing; never slow alerts in Data Saver.
- **Item model (LocalCore):** `id, source, sourceKind, postedAt, fetchedAt, text, url, hasPhoto, hasVideo, place
  {name, county FIPS, lat, lon, precision}, urgency, keywordsMatched, clusterId`. Same schema the engine publishes.
- **Urgency:** keyword tiers from the spec, editable, matched case-insensitively with simple stemming; LSR `typetext`
  maps directly (TORNADO, FUNNEL CLOUD, HAIL with `magnitude`, TSTM WND DMG, FLASH FLOOD…).
- **Merge:** same county (or ≤ 8 km) + ≤ 30 min apart + token-set similarity ≥ 0.5 → one cluster; keep all sources.
- **County choice:** use `c_16ap26` county polygons; "under warnings near you" = intersect active alert `geocode.SAME`
  (FIPS) from `api.weather.gov/alerts/active?area=ND,SD,NE,MN,IA,KS` (✅ 200).
- **Who-to-call data:** a build script in `Packages/LocalCore` resources (or `data/pipelines/local/` if spec 03's
  framework exists) that outputs `whotocall_<ST>.json` keyed by county FIPS: `{wfo:[…], sheriff:{name, phone,
  verified:bool, source}, utilities:[{name, outagePhone?}], roadLine, patrolShortcut, hospitals:[{name, phone, lat,
  lon}]}`. Sources: NWS county file (CWA), the WFO table above, ND POST + NE PSC PSAP lists, HIFLD 2019 archive as
  seed for other states, EIA-861 `Service_Territory_2025.xlsx` (sheet `Counties_States`), the outage table above,
  CMS hospitals with `emergency_services == "Yes"` geocoded once with the Census batch geocoder. Ship ND and NE fully
  checked first (spec's "done when").
- **Report formatter:** NWS/sheriff phone script (TTS-friendly, spell "N W S"), X post text to the share sheet, mPING
  only if the owner has a key (POST `/mping/api/v2/reports` with `description_id`, `obtime`, GeoJSON point), otherwise
  copy + open; SpotterNetwork = copy + open web reporting page.
- **Skip:** PowerOutage.us scraping, Nitter, building our own LSR fetcher.

## 5. Decisions that change the plan

- **Who-to-call sources (spec 04 said "research says where"):** HIFLD Open no longer exists (deactivated 2025-08-26);
  use ND POST (ND), NE PSC PSAP list (NE, has non-emergency numbers), EIA-861 2025 (utilities) and CMS hospitals; other
  states seeded from the frozen 2019 HIFLD archive and flagged unverified.
- **Bluesky:** spec says "public posts (no key)" — true for author feeds; search must use `api.bsky.app` and can't page.
- **Spotter phone lines are not public**; the card shows the office main number unless the owner enters the spotter line.
- **Native X/Facebook app notifications** can cover "ping me when Omaha Scanner posts" with no ToS risk; the app/engine
  focus should be map, merge, ranking and replay.

## 6. Open questions for the owner

- Which X accounts, Facebook pages and Bluesky accounts to start with (the Storm Radio scanner-account list is a start).
- The spotter phone numbers from your training cards for FGF, OAX and any other offices.
- Your electric co-ops near both bases (EIA lists several per county; pick the right one).
- Do you have (or want to request) an mPING API key, and do you use SpotterNetwork reporting?
- Is "Calls on Other Devices" on, so iPad call buttons ring through your iPhone?
