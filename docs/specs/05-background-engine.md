# 05 — Background engine + phone pings

**Goal:** a helper that runs on the owner's PC (or a small cloud server) while he chases. It watches sources the iPad
can't watch well, and pushes pings to his phone and data to the app. Free only.

**Owns:** `engine/`.

## Why it exists
- The sideloaded app can't receive push notifications (free Apple ID), and can't keep logged-in browsers running.
- X's API costs money and Facebook's page API needs app review, so local posts are read the way a person reads them:
  a logged-in browser on the PC, refreshing slowly.

## Pieces
1. **Reports watcher**
   - A Playwright-driven Chrome with a saved, logged-in profile on the PC (the owner logs in once by hand).
   - Watches a list of X accounts/lists (e.g. Omaha Scanner) and Facebook pages (county sheriffs, emergency
     management) for the counties he picks or that are near his phone's last position.
   - Slow and human-like: refresh each page every few minutes at most, random jitter, stop when idle; back off on
     any warning page. It breaks X's and Meta's terms, so keep it private and gentle; the risk is to his account.
   - Also: Bluesky (API, free), email alerts (e.g. Nixle or county alert emails, read from a dedicated mailbox via IMAP),
     RSS. Each source is a plugin.
   - Extracts text, time, link, photos flag; geocodes place names; dedupes; ranks urgency (same rules as spec 04).
2. **Publisher**
   - Publishes a small JSON feed the app reads (format documented in `engine/FEED_FORMAT.md` and matched by ChaseKit's
     `RemoteFeedClient`). Default transport: a private **ntfy** topic (the app polls the topic's JSON endpoint); the
     research sweep may pick another free option (e.g. a Cloudflare tunnel).
3. **Pings** through **ntfy** (the owner installs the free ntfy iOS app): urgent local reports, ground blizzard alerts,
   first-storm alerts from spec 14, close lightning, anything a module asks for. Each ping type on/off with quiet hours.
4. **Where's the owner:** the app posts its position (rounded) to the engine every few minutes when chasing mode is on,
   so the watcher knows which counties to watch. Never stored in the repo.

## Running it
- Windows first (his PC), Linux too (cloud). One-click start script, a tray icon or console window showing status,
  and a simple local web page (localhost) to edit sources and see what it found.
- Config in `.env` / `config.yaml` (git-ignored); an example file is committed.
- Setup guide for the owner in `engine/README.md`, in plain steps (install Python, run setup, log in to X and Facebook in
  the window that opens, install ntfy on the phone, subscribe to the topic).

## Done when
- Engine runs on Windows, watches at least one X account and one Facebook page plus Bluesky, publishes the feed, and
  sends a test ntfy ping.
- The feed format is documented and the app (spec 04) can read it.

## Status
**Built** in `engine/` (wave 1), with the phone and iPad link and trusted sources added by spec 26. How to set it up is in
`engine/README.md`. The parts that need a login (X, Facebook) can only be tried on the owner's PC.
