# Storm chase engine (runs on your PC)

A helper that runs on your Windows PC while you chase. It watches what the iPad can't watch well, and:

- **reads local reports**: your X List (Omaha Scanner, sheriffs…), Facebook Pages (county sheriffs, emergency
  management), Bluesky accounts, county alert emails (CodeRED, Everbridge, Alert Iowa…), and RSS feeds (NWS storm
  reports). It works out **where** each post is about ("3 mi SW of Larimore, ND"), ranks how **urgent** it is
  (trapped / injuries / power lines down at the top), and spots when several sources report the **same thing**;
- **pings your iPhone** through the free **ntfy** app: urgent reports near you, blizzard and ground-blizzard alerts,
  close lightning, "first storm going up" from the storm detector, and problems with the engine itself;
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
  names for your private ntfy topics;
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
2. Add every account you want watched (Omaha Scanner, county sheriffs, local TV, storm spotters…).
3. Open the List and copy its address from the address bar (like `https://x.com/i/lists/1234567890`).

**Facebook** (the gaming account): find each Page you want watched (county sheriffs, emergency management) and
copy its address (like `https://www.facebook.com/DouglasCountySheriff`).

### Step 6: tell the engine what to watch

Double-click **`Start Engine.bat`**. A window opens (leave it open) and your browser shows the engine's
**status page**. Click **Settings**. This is your `config.yaml`; the lines starting with `#` explain each part.

1. Under `kind: x`, paste your List address after `url:` and change `enabled: false` to `enabled: true`.
2. Under `kind: facebook`, put each Page under `pages:` (a name, its address, and where it reports from, like
   `area: {near: "Omaha, NE"}` or `area: {counties: ["Grand Forks, ND"]}`), and change `enabled: false` to
   `enabled: true`.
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
  (once the app supports it), when a warning covers a watched area, or when you press **Turn chasing mode on** on the
  status page (or the tray icon). You can also type a town into **I'm near…** to tell it where you are.
  Bluesky, email, RSS and NWS alerts are read all the time (they're free and safe).
- **What the pings mean** (ntfy priority):
  - **5 (Time Sensitive, rotating light)**: life safety near you: trapped, injuries, collapse, rollover, power lines
    down, tornado on the ground, within 30 mi (`pings › types › local-urgent › near_miles`).
  - **4 (Time Sensitive)**: the same kind of report near one of your bases when the app hasn't sent a position,
    blizzard and snow squall warnings near you or home, close lightning (within 10 mi), "first storm going up".
  - **3 (normal)**: winter alerts that mention a ground blizzard or blowing snow; engine problems.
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

## Reading the feed on the iPad

The app reads the engine's feed in one of two ways (details in [FEED_FORMAT.md](FEED_FORMAT.md)):

**A. Through Tailscale (works with the app today).** Free; puts the iPad and the PC on a private network.

1. Install **Tailscale** on the PC (`winget install -e --id tailscale.tailscale`) and on the iPad (App Store), and
   log in to both with the same account.
2. In the Tailscale admin page (login.tailscale.com › **DNS**), make sure **MagicDNS** is on and click **Enable
   HTTPS**.
3. On the PC, open a Command Prompt and type:
   ```
   tailscale serve --bg 8765
   ```
   It prints an address like `https://your-pc.tail1234.ts.net`.
4. In the iPad app: **Settings › Chasing › Background engine**, enter that address followed by `/feeds`
   (like `https://your-pc.tail1234.ts.net/feeds`).

Only the feed files open without a password over Tailscale. To open the status page from the iPad too, set
`ENGINE_WEB_PASSWORD=` in `.env` (any user name works).

**B. Through ntfy (no Tailscale needed).** The engine already posts new reports to your private **feed topic**
(`chase-feed-…`, shown by `Phone Setup Info.bat`). The app needs a small addition to read it (see FEED_FORMAT.md,
"For the app"); until then use A. The app's position goes to your **position topic** the same way.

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
                          glm_lightning, x_api (optional, paid)
    browser.py            the shared, slow, logged-in Chrome (Playwright, persistent profile in .profile/)
    geocode.py            offline place finder (Census towns and counties in stormengine/data/)
    urgency.py, dedupe.py ranking and duplicate merging (same rules as spec 04)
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
