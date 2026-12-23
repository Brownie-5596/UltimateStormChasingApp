# Storm chase engine (runs on your PC)

A helper that runs on your Windows PC while you chase. It watches what the iPad can't watch well, and:

- **reads local reports**: your X List (Omaha Scanner, sheriffs…), Facebook Pages (county sheriffs, emergency
  management), Bluesky accounts, county alert emails (CodeRED, Everbridge, Alert Iowa…), and RSS feeds (NWS storm
  reports). It works out **where** each post is about ("3 mi SW of Larimore, ND"), ranks how **urgent** it is
  (trapped / injuries / power lines down at the top), and spots when several sources report the **same thing**;
- **follows trusted sources by itself**: a list of sheriffs, emergency managers, road departments, power companies and
  local media, each confirmed from the agency's own site, for the counties near you, ahead of you or under a warning;
- **labels what it finds**: Official, Known source or Not confirmed, who said it first, whether others back it up, and whether
  the post or photo is old. It also picks out **road closures** and **damage** and groups posts about the same place;
- **pings your iPhone** through the free **ntfy** app: urgent reports near you, blizzard and ground-blizzard alerts,
  close lightning, "first storm going up" from the storm detector, and problems with the engine itself;
- **remembers when roads were last plowed**, and pings you about **new Weather Service graphics** (both below);
- **publishes a feed** the iPad app reads (format: [FEED_FORMAT.md](FEED_FORMAT.md)), and a status page on the PC.

It runs on your own PC only. Nothing private goes into the GitHub repo: your settings are in `config.yaml` and
your passwords and private topic names in `.env`, and both stay on the PC.

> **About X and Facebook.** Both sites' rules forbid reading them with an automated browser. The engine reads them
> slowly and like a person (one page at a time, minutes apart, only while you're chasing or a warning is out,
> stopping at the first warning page), using the **separate X account** and the **gaming Facebook account**, so a
> lock never touches your main accounts. Nobody can promise it's safe; the risk is to those accounts.
> The zero-risk extra: in the X and Facebook phone apps, turn on notifications for the few accounts that matter
> most (X: the bell on the profile; Facebook: Page › Following › Notifications › All posts).

---

## Setup (once, about 30 minutes)

### Step 1: install Python and Google Chrome

1. Press the Windows key, type **cmd**, press Enter. A black Command Prompt window opens.
2. Type this and press Enter:
   ```
   winget install -e --id Python.Python.3.12
   ```
   (Or download Python 3.11 or newer from python.org and tick **"Add python.exe to PATH"** in the installer.)
3. If you don't have Google Chrome yet, type this and press Enter:
   ```
   winget install -e --id Google.Chrome
   ```
4. Close the Command Prompt window.

### Step 2: get this folder onto the PC

Clone the repository with GitHub Desktop, or on GitHub click **Code → Download ZIP** and unzip it. Copy the
`engine` folder somewhere simple, like `C:\ChaseTools\engine`.

### Step 3: run setup

Double-click **`setup.bat`** in the `engine` folder. It:

- makes a private Python environment (`.venv`) and installs what the engine needs;
- makes your own `config.yaml` (settings) and `.env` (private: passwords and topic names), and picks long random
  names for your private ntfy topics and an **app key** for the iPad;
- checks the connections and shows what to type into the ntfy app (next step).

It's safe to run again any time (for example after you download a newer version).

### Step 4: pings on your iPhone

1. Install **ntfy** from the App Store (free, by Philipp Heckel).
2. Double-click **`Phone Setup Info.bat`** to see your **pings topic** (it starts with `chase-pings-`).
3. In the ntfy app tap **+**, type the topic name exactly, leave the server as it is, tap Subscribe.
4. When iOS asks, allow notifications. Then in iPhone **Settings › Notifications › ntfy**, turn on
   **Time Sensitive Notifications**. In each Focus you use (Driving, Sleep), go to **Settings › Focus › (the Focus)
   › Apps** and allow **Time Sensitive** notifications, so urgent pings get through.
5. Double-click **`Send Test Ping.bat`**. Your phone should buzz within a few seconds.

Keep the topic names private: anyone who knows one can read it.

### Step 5: set up the watcher accounts

**X** (the separate watcher account):

1. On x.com, log in with the watcher account. Open **Lists › Create a new List** (call it anything, make it private).
2. Double-click **`X Accounts For My List.bat`**: it shows every confirmed X account from the source lists. Add those
   to the List, plus any others you want. (The engine reads your List; it can't read these accounts one by one.)
3. Open the List and copy its address from the address bar (like `https://x.com/i/lists/1234567890`).

**Facebook** (the gaming account): the confirmed Pages in the source lists are watched by themselves when you're near
them (`trusted_pages: true` in Step 6), so you only need to add extra ones. For those, find each Page you want watched (county sheriffs, emergency management) and
copy its address (like `https://www.facebook.com/DouglasCountySheriff`).

### Step 6: tell the engine what to watch

Double-click **`Start Engine.bat`**. A window opens (leave it open) and your browser shows the engine's
**status page**. Click **Settings**. This is your `config.yaml`; the lines starting with `#` explain each part.

1. Under `kind: x`, paste your List address after `url:` and change `enabled: false` to `enabled: true`.
2. Under `kind: facebook`, put each Page under `pages:` (a name, its address, and where it reports from, like
   `area: {near: "Omaha, NE"}` or `area: {counties: ["Grand Forks, ND"]}`), and change `enabled: false` to
   `enabled: true`.
   Keep `trusted_pages: true` there to also watch the source lists' Pages near you.
3. Under `kind: bluesky`, add accounts you like (handles like `someone.bsky.social`).
4. Under `home:`, check your bases (`places: ["Grand Forks, ND", "Omaha, NE"]`, town names only).
5. Click **Save and reload**. If something's wrong it tells you the line and keeps your text.

You can also edit `config.yaml` with Notepad (then click **Reload settings** on the status page).

### Step 7: log in to X and Facebook in the engine's browser (once)

The engine has its own browser profile (in the `.profile` folder), separate from your normal Chrome.

1. Stop the engine: close its window (or double-click **`Stop Engine.bat`**).
2. Double-click **`Log In To X and Facebook.bat`**. A Chrome window opens with two tabs.
3. In the **X** tab, log in with the **watcher** account. In the **Facebook** tab, log in with the **gaming**
   account. Tick "remember me" / "trust this browser" if asked.
4. When both show their home page, go back to the black window and press **Enter**.

Only repeat this if a site logs you out (the engine pings you when that happens).

### Step 8 (optional): county alert emails

1. Make a new Gmail account just for alerts. Turn on **2-Step Verification** (Google Account › Security), then
   make an **App password** (Google Account › Security › App passwords; name it "storm engine"). Copy the
   16-letter password.
2. Open the `.env` file in the `engine` folder with Notepad and fill in:
   ```
   EMAIL_USER=your.alerts.address@gmail.com
   EMAIL_PASSWORD=the16letterapppassword
   ```
3. Sign that address up for email alerts from the counties you chase most. Ones found so far: Grand Forks County /
   city **CodeRED**, Cass–Clay **"Cass Clay Alerts"** (Everbridge), Douglas County NE **CodeRED / ReachWell**,
   Nebraska State Patrol **AMBER/EMA email alerts** (statepatrol.nebraska.gov), **Alert Iowa** (alert.iowa.gov;
   covers ~92 Iowa counties), Johnson County KS **NotifyJoCo**, Sedgwick County KS **Civic Ready**. On each sign-up
   form choose **email** as a way to be alerted.
4. In Settings, under `kind: email`, change `enabled: false` to `enabled: true`, then Save.
5. Double-click **`Check Setup.bat`**: it should say "mailbox login OK".

Optionally put your email in `.env` as `NWS_CONTACT=` (the Weather Service asks apps to say who they are).

### Step 9: start it with Windows

Double-click **`Start With Windows.bat`**. From now on the engine starts quietly when you log in to Windows: no
window, just a small round icon by the clock (green = fine, yellow = waiting or paused, red = a problem).
Right-click the icon to open the status page, turn chasing mode on or off, pause, or quit.
To undo: **`Don't Start With Windows.bat`**. To start it quietly right now: **`Start Engine Quietly.bat`**.

The PC has to stay on (and not asleep) while you chase: **Settings › System › Power › Screen and sleep** → "When
plugged in, put my device to sleep after: **Never**".

---

## Every day

- **Chasing mode** decides when X and Facebook are read. It turns on by itself when the iPad app sends its position
  (while a chase is open on the Chase tab), when a warning covers a watched area, or when you press **Turn chasing mode on** on the
  status page (or the tray icon). You can also type a town into **I'm near…** to tell it where you are.
  Bluesky, email, RSS and NWS alerts are read all the time (they're free and safe).
- **What the pings mean** (ntfy priority):
  - **5 (Time Sensitive, rotating light)**: life safety near you: trapped, injuries, collapse, rollover, power lines
    down, tornado on the ground, within 30 mi (`pings › types › local-urgent › near_miles`).
  - **4 (Time Sensitive)**: the same kind of report near one of your bases when the app hasn't sent a position,
    blizzard and snow squall warnings near you or home, close lightning (within 10 mi), "first storm going up".
  - **3 (normal)**: winter alerts that mention a ground blizzard or blowing snow; new Weather Service graphics; engine
    problems.
  - Tap a ping to open the original post.
- **Quiet hours**: in Settings under `pings:` set `quiet_hours: {start: "23:00", end: "07:00",
  let_through_priority: 5}`; only priority 5 gets through then. Turn any ping type off with `on: false`.
- **What it found**: the status page lists the last 24 hours, urgent first by colour (red = life safety,
  orange = damage, blue = weather talk), with where it is and a link to the post.

## Keeping the watcher accounts safe (what the engine does)

- One page load at a time, at least 75 seconds apart (plus random extra), across X and Facebook together.
- The X List reloads every 4–6 minutes at most; each Facebook Page at most every 25 minutes, one Page every ~3
  minutes; no scrolling beyond the first screen; at most 150 page loads a day per site.
- Only while chasing or when a warning covers the area (and only inside `browser › active_hours` if you set them).
- At the first warning ("rate limit", "unusual activity", a checkpoint, "temporarily blocked", "going too fast", a
  login page) it **stops that site for 2 hours** (12 hours if logged out), closes the browser and pings you. The
  status page shows **Resume X now** / **Resume Facebook now** if you want it back sooner.
- Don't use the watcher accounts for anything else at the same time from another browser, and keep the browser on
  this PC (logging in from a server or VPN looks suspicious to both sites).

## Trusted sources

The lists are in the `sources` folder, one file per state, readable in Notepad. Each entry has a name, a link, what it
covers, the page that proves it's real, and the date that was checked. North Dakota and Nebraska are done county by
county; Iowa, Minnesota, South Dakota and Kansas have the statewide ones and the neighbors of your two bases. Under
`no_source_found` each file names the counties where nothing could be confirmed, and why.

- **Which are followed:** those within 45 miles of you, up to 100 miles ahead the way you're driving, or under a
  warning near you or home. The evening before a storm day (SPC slight risk or higher, or a winter storm watch or
  warning) the official ones near home are followed too, slowly.
- **How:** RSS feeds and Bluesky directly, X through your List, Facebook Pages through the engine's browser, all at the
  slow pace described above. Nothing is read around a block or a login page.
- **If you already had a `config.yaml`:** add these lines under `sources:`, and `trusted_pages: true` under
  `kind: facebook`:
  ```
    - kind: trusted
      name: Trusted sources
  ```
- **Add one:** copy an entry, change it, and set `status: verified` once you've seen the link on the agency's own site.
  Please don't add private people's accounts.
- **Check them:** double-click **`Check Sources.bat`** every few months. It opens each link's proof page slowly (one
  every 15 seconds per site, so allow half an hour or more) and lists the dead, renamed and long-silent ones.
- **Pings about what the lists find** are off. To get them, turn on `trusted-urgent`, `trusted-damage` or
  `road-closed` in Settings under `pings:`.

What the labels mean: **Official** is the agency itself. **Known source** is an established scanner account or news
outlet. **Not confirmed** is everyone else: nobody official has said it yet, which doesn't mean it's wrong.

## When was this road last plowed?

The states show where their plows are right now, but not where they've been. So the engine looks every 3 to 4 minutes
(every 18 or so when no plow is moving) and writes down which mile of highway a plow drove, which way, and when. The app
shows it. It keeps the last 72 hours, also after a restart. It's on by itself; there's nothing to set up or log in to.

- **Which states:** North Dakota, Minnesota, Iowa, Nebraska and Kansas. South Dakota doesn't publish its plows.
- **Only while the PC runs.** It can't look back, except a little when it starts: about half an hour in Minnesota, a
  quarter of an hour in North Dakota, and up to an hour of plow photos in Iowa. Leave the PC on before and during a
  storm. The app is told about the times nothing was recorded.
- **It runs a little behind:** the states' lists are 5 to 20 minutes old when they arrive. The time shown is when the plow
  was there, not when the engine heard about it.
- **"A plow drove here" isn't "this road is clear".** No state says if the blade was down or if it was spreading salt, and
  snow can blow right back.
- **No time shown doesn't mean it wasn't plowed.** When it isn't sure which road a plow was on (two roads side by side, a
  turn, more than 15 minutes between two positions) it writes down nothing. Only state highways are covered, no county
  roads or city streets, and plows without a tracker aren't seen.
- One thing it can't rule out: in North Dakota, where the list doesn't name the road, a plow on a frontage road
  right beside a highway can count as being on the highway.
- **Check on it:** the status page has a **Plow recorder** table with the trucks seen, since when it's recording and the
  last check for each state.
- **To turn it off,** or watch fewer states, add this under `sources:` in Settings (with `enabled: true` for fewer states):
  ```
    - kind: plows
      name: Plow recorder
      states: [ND, MN, IA, NE, KS]
      enabled: false
  ```

## New Weather Service graphics

NWS offices make graphics during a storm (snow totals, timing, wind chill) and put them on X, but many also go on their
own site as "weather stories". The engine checks those every 5 minutes and pings you when there's a new or updated one,
with the picture. Tap it to open the office's page. No X account is needed. Quick posts that an office only puts on X
aren't in there.

- **Which offices:** the 4 nearest to you while the app sends your position, otherwise the 4 nearest to your bases.
- **How many:** at most one ping per office every 10 minutes (several new graphics come as one) and 12 a day. They're
  counted on their own, so they never use up the daily limit your warnings share.
  They're normal priority, so quiet hours hold them back. What was already up when it first looks doesn't ping.
- **To turn it off:** in Settings under `pings:` › `types:`, set `nws-graphics: {on: false}`.

## Reading the feed on the iPad

### A. Through Tailscale (the main way)

Tailscale is a free app that joins your PC and iPad into a private network of your own. Nothing is opened to the
internet: only devices signed in to your Tailscale account can reach the PC.

1. On the PC, open a Command Prompt and type this, then press Enter:
   ```
   winget install -e --id tailscale.tailscale
   ```
2. Click the Tailscale icon by the clock › **Log in**, and sign in (a Google or Apple account works).
3. On the iPad, install **Tailscale** from the App Store, open it, sign in with **the same account**, and allow the VPN
   when iOS asks. Do the same on the iPhone if you want the feed there.
4. On any browser, go to login.tailscale.com › **DNS**. Make sure **MagicDNS** is on, and click **Enable HTTPS** at the
   bottom. (The PC's Tailscale name then appears in a public list of web certificates. If your PC is named after you,
   rename it first under **Machines** › the three dots › **Edit machine name**.)
5. On the PC, in the Command Prompt, type:
   ```
   tailscale serve --bg 8765
   ```
   It prints an address like `https://your-pc.tail1234.ts.net`. It keeps working after a restart.
6. Open the engine's status page on the PC and scroll to **Phone and iPad setup**. It shows the **app key** and the
   **backup topic**.
7. In the iPad app: tap **Radio** (tab bar) › the gear (top left) › **Background engine** (under Chasing). Type the
   address in **Feed address**, the key in **App key**, and the topic in **Backup topic**. Tap **Check the connection**.
   You should see "PC connected" and how many seconds ago.

**Never type `tailscale funnel`.** That one puts the page on the open internet. `tailscale serve` doesn't.

### How it's protected

- The engine only listens on the PC itself (`127.0.0.1`), so other devices on the same Wi-Fi can't reach it. Tailscale
  is the only way in from outside, and only for devices signed in to your account.
- On top of that, the feed, your position and the true / false buttons need the **app key**. Without it the answer is
  "The app key is missing or wrong". The key is in `.env` on the PC and in the iPad's keychain, never in the address,
  in GitHub or in a settings export.
- Another web page open in the PC's browser can't send pings, a position or answers to the engine: it refuses them.
- The status page doesn't open over Tailscale unless you set `ENGINE_WEB_PASSWORD=` in `.env`.
- If you lose the iPad: remove it under **Machines** at login.tailscale.com, then delete what's after
  `ENGINE_APP_KEY=` in `.env`, run `setup.bat` again for a new key, restart the engine, and do step 7 on your other
  devices.
- Your position is sent only while a chase is open, rounded to about half a mile, only to your PC. The engine
  keeps it in memory and doesn't save it.

### B. The backup: ntfy

When the PC doesn't answer, the app reads your private **backup topic** on ntfy instead (new reports only, no
lightning, up to 12 hours back). Anyone who knows the topic name can read those reports, so treat it like a password.
Leave **Backup topic** empty in the app to not use it. To stop the PC from posting there, set `ntfy_feed: false` under
`publish:`. Your position never goes there, though a ping
can say how far a report is from you.

### Data use

The app asks only for what's new. A simulated 8-hour chase with 240 reports, checking every 2 minutes, used 1.1 MB.
Close lightning, if it's on, comes on top of that and wasn't part of the test. Photos aren't in the feed; they load
only when you open a post.

---

## Troubleshooting

| What you see | What to do |
|---|---|
| "Python is not installed" | Step 1, then close the window and run `setup.bat` again. |
| The engine window closes right away | Open a Command Prompt in the `engine` folder and type `.venv\Scripts\python -m stormengine run` to read the error. |
| "The engine's web page couldn't start on port 8765" | It's already running (look for the icon by the clock). |
| No test ping on the phone | Check the topic name in the ntfy app matches `Phone Setup Info.bat` exactly, and that ntfy notifications are allowed. |
| X or Facebook shows **paused** | It saw a warning page. Wait it out, or log in again (Step 7) and press Resume on the status page. |
| X shows **needs setup** | Its `url:` still says `PUT-YOUR-LIST-NUMBER-HERE`. |
| Email **problem**: refused the login | Use an **app password**, not the normal Gmail password (Step 8). |
| A post is placed in the wrong town | Give the source an `area:` (like `{near: "Omaha, NE"}`): names are then matched near there first. |
| Too many pings | Raise priorities you care about, set quiet hours, or turn types off in Settings › `pings:`. |
| The app says **PC not reachable** | Is the PC on and awake? Is Tailscale on (VPN symbol at the top of the iPad)? Does the engine's icon by the clock look green? |
| The app says the **app key** is missing or wrong | Type it again from the status page, **Phone and iPad setup**. |
| "ntfy messages left today" is low | ntfy.sh allows 250 messages a day per internet address. Feed messages pause before pings are affected; it resets daily. |
| Something else | The log is in `engine\data\logs\engine.log`. |

## On Linux (a home server)

```bash
./setup.sh
```

```bash
./run.sh login
```

```bash
./run.sh
```

Without a desktop, set `browser: {headless: true}` (X and Facebook are likelier to notice a hidden browser) and
`tray: false`.

---

## For developers

```
engine/
  stormengine/            the engine (Python 3.11+)
    engine.py             runs sources, turns finds into items (place, urgency, duplicates), pings, feeds
    sources/              one file per source kind: x_web, facebook_web, bluesky, email_imap, rss, nws_alerts,
                          glm_lightning, plows, nws_graphics, x_api (optional, paid)
    plowlog.py            plow positions + highway pieces -> when each mile was last driven (sources/plows.py asks)
    browser.py            the shared, slow, logged-in Chrome (Playwright, persistent profile in .profile/)
    geocode.py            offline place finder (Census towns and counties in stormengine/data/)
    urgency.py, dedupe.py ranking and duplicate merging (same rules as spec 04)
    registry.py, sources/trusted.py  the confirmed lists in sources/*.yaml, and the source that follows them
    trust.py, extract.py, events.py  labels, reposts, old posts, track record; roads and damage; one event per place
    privacy.py            takes phone numbers, house numbers and names out before anything is published
    feedlog.py            "only what's new" for the app
    publish.py, ntfy.py   feed files + ntfy feed topic, with the ntfy daily budget
    pings.py              ping types, quiet hours, limits
    position.py           the app's position (memory only)
    web.py, tray.py       status page / settings editor / feed server; tray icon
  tests/                  pytest (no network; one test drives a real headless browser against fake pages)
  tools/build_gazetteer.py rebuilds stormengine/data/*.csv from the Census (needs `pip install wordfreq`)
  FEED_FORMAT.md          the feed and API contract with the app
```

Run the tests:

```bash
python -m pytest
```

Add a source kind: a file in `stormengine/sources/` with a `@register("kind")` class whose `async def poll()`
returns `Item`s, plus its module name in `SOURCE_MODULES` (`sources/__init__.py`). See `sources/base.py`.
Other tools send pings with `POST /api/ping` (FEED_FORMAT.md §4).
