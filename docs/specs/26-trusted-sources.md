# 26 — Trusted sources and damage watch (background engine on the PC, read on the iPad)

**Goal:** while the owner chases, his PC watches a checked list of good local sources and sends the iPad what matters:
closed roads, damage, rescues, outages. Each item carries its link and how much to trust it.

**Owns:** `engine/`, `Packages/LocalCore/`, `App/Features/Local/`, and `RemoteFeedClient` in ChaseKit (smallest change).
**Already built, extend it, don't replace it:** the watchers (X, Facebook, Bluesky, email, RSS, N W S, GLM), placing,
urgency, duplicate grouping, pings and the feed. What's missing is real sources, trust, damage and the link to the iPad.

## 1. The source list
- `engine/sources/<STATE>.yaml`, shipped with the engine. For **every county** in ND, NE, SD, MN, IA and KS, look for:
  sheriff, emergency management, main police and fire. Statewide: DOT and 511, highway patrol, N W S offices, main
  power companies. Regional: scanner accounts such as Omaha Scanner, local TV weather.
- Order of work: counties around Grand Forks and Omaha, then the rest of ND and NE, then the other states. Coverage
  will have gaps. List counties with no source found; don't fill them with guesses.
- Each entry: name, platform, link, area covered, type, **where the link was confirmed** (the best proof is a link from
  the agency's own website), and the date checked. Anything not confirmed is `unverified` and off by default. Fake and
  abandoned pages are common, so never add an account from its name alone.
- Only agencies, businesses, media and public scanner accounts. No private people's profiles or private groups.
- **Scanner audio:** match counties to the radio feeds Storm Radio already plays, so an item can offer "Listen".
- A **Check sources** command tests every link and reports dead, renamed or long-silent ones.

## 2. How much to trust an item
- **Official** (the agency itself), **Known** (established scanner account or media), **Unconfirmed** (everyone else).
- Show who said it first. A repost counts as the original source, not as a second one: if Omaha Scanner reposts the
  Iowa DOT, that's one official source. Two *independent* sources raise confidence.
- Keep a local track record per source: how often its reports were later backed up by an official source, a storm
  report or the owner's own "true / false" tap. Show it only after about 10 checked reports, with the count. A report
  nobody else mentioned is "not confirmed", not "wrong".
- Always show the post's own time and the link. Catch old posts and photos shared again as new.

## 3. What to look for
- **Roads:** closed, no travel advised, crash blocking, water over the road, power lines across the road. When a state
  511 feed has the same closure, link the two. Post-only closures must say "not in 511". When it reopens, update it.
- **Damage watch:** buildings, trees, lines, crops, vehicles, injuries, N W S survey teams going out and survey
  results. Group posts into one event per place, with links, count, best source and time.
- Damage events go to the map and to a file spec 16 reads. Send **damage pings only by the owner's setting**.
- **Safety and respect:** no home addresses or names of private people (place it to the block or town). Mark active
  rescues and closed areas as "stay clear".

## 4. When it watches
- Chasing or warnings nearby: as now. **Storm day ahead** (SPC Slight or higher, or winter storm watch or warning, in his
  area): start the evening before, slowly, on those counties' official sources.
- Turn sources on by where he is and where he's heading, so hundreds of listed pages never means hundreds of page
  loads. Keep the existing slow pace, daily limits and stop-on-warning behavior. Never try to get around a block, a
  login check or a CAPTCHA. Prefer a free feed (RSS, Bluesky, 511, agency website) over X or Facebook for the same news.

## 5. Getting it to the iPad
- Make one feed format. `engine/FEED_FORMAT.md` and `Packages/LocalCore/LOCAL_REPORTS_FEED.md` disagree; merge them and
  test the app against the engine's real output.
- Main path: the app reads the engine directly over Tailscale, asking only for **what's new since last time**. Backup:
  the private ntfy topic, which the app must also be able to read.
- The app sends the engine its rounded position while chasing. On screen: "PC connected, 40 s ago" or a clear "PC not
  reachable". When it's unreachable, the app keeps using the sources it can read by itself.
- Target under 5 MB for an 8-hour chase, text only, photos on tap. Measure it.
- In Feed › Local: filters for Roads, Damage and Official only, trust label on every row, **Open the post**, and
  "true / false" buttons. Same items on the main map.

## Done when
ND and NE lists are confirmed and usable, a road closure and a damage post travel from the PC to the app in a test with
real past posts, and the setup guide covers Tailscale in plain steps. Say clearly what only the owner can test (his
logins, his PC, his iPad).

## Status
Built (lane 3G); passes its tests on Linux. Not yet tried on the PC, over Tailscale, or on an iPad.

- **Done:** source lists for ND (all 53 counties) and NE (all 93), each with a confirmed link or a reason why none was
  found; statewide sources for IA, MN, SD and KS; **Check Sources**; trust labels, first source, reposts, old posts and
  photos, track record; roads with 511 matching and reopenings; damage events and the file for spec 16; slow watching by
  position, heading, warnings and storm days; one feed format with "only what's new"; app key; backup topic; rounded
  position; Feed › Local filters, labels and buttons; map pins.
- **Tested end to end:** real past posts (an I-29 closure and reopening, tornado damage near St. Libory) go through the
  engine and the app's own reader, both from saved output and against a running engine. A simulated 8-hour chase with
  240 reports used 1.1 MB (limit 5 MB), lightning not counted.
- **No source found:** see `no_source_found` in `engine/sources/ND.yaml` and `NE.yaml`. The biggest gaps are Omaha police
  and fire, the Douglas County Sheriff, and the Grand Forks police and sheriff, because their sites refuse automated visits.
- **Changed from the spec:** scanner feeds are matched by county through the app's own scanner lists, so they aren't in the
  source files. Unconfirmed entries are kept out of use completely, not just off.
- **Only the owner can test:** the X and Facebook logins, the engine on the PC, Tailscale, and the iPad screens.
- Decisions: `docs/decisions/3G.md`.
