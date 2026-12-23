# How the test was set up (written before any result was looked at)

Committed before the ranking code existed and before the test days were known. Anything changed later is listed at the
bottom with the reason.

## Which days
A "day" is a convective day: 12:00 UTC to 12:00 UTC the next day, for one N W S office's area.
Offices within roughly five hours of Grand Forks or Omaha: FGF BIS ABR FSD MPX DLH OAX LBF GID DMX ARX DVN TOP ICT EAX.
Years 2021 to 2026 (the MRMS archive starts in October 2020).

- **Tornado days, six:** for each year, list every office-day with at least 3 surveyed tornado tracks in the Damage
  Assessment Toolkit (DAT), at least one of them EF1 or stronger. Shuffle the list with a fixed random seed and take
  the first. No office twice (take the next one).
- **Hail days without a tornado, two:** March to October office-days with at least 5 hail reports of 1.75 inches or
  more, no tornado report and no DAT tornado track. Same shuffle over all years together, no office twice among the
  four days without tornadoes.
- **Wind days without a tornado, two:** at least 10 thunderstorm wind reports (damage, or 58 mph or more), no
  tornado report and no DAT tornado track, and not already picked as a hail day.
- A day is only replaced (by the next in the shuffled list) if more than 10% of its MRMS files are missing.

The survey data is used to *choose* days, so days with no survey at all can't be tornado days here. That makes this a
test of "how well does it find what got surveyed", not of every tornado.

## Tuning days and held-out days
- Tuning: tornado days of 2021, 2023 and 2025, the first hail day and the first wind day.
- **Held out:** tornado days of 2022, 2024 and 2026, the second hail day and the second wind day. Not run or looked at
  until the settings are frozen in a commit. Then run once. Their scores are reported whatever they are.

## What the ranking may use
Only what existed at 12:00 UTC at the end of the day (about 7 AM Central, when he would leave to look):
MRMS files up to then, storm reports **issued** by then, radar volumes, roads. Never the DAT. Storm reports from an
"NWS Storm Survey", or that quote a survey or an EF rating, are dropped even if they were issued in time.

## Scores
Main list length: the top 20 spots of a day. Also given for the top 10.
- **Paths found:** a surveyed tornado track (from the office that day) with a listed spot within 3 km. Also at 1 and
  5 km, and for EF1+ tracks alone.
- **Spots with no surveyed damage:** listed spots with no DAT track, point or polygon of any kind, from any office,
  within 3 km that day. This is *not* the same as wrong: open country, weak damage and wind damage often go unsurveyed.
- **Distance errors:** from each found path to its nearest spot, and from each spot to the nearest surveyed damage.
- **Days without tornadoes:** how many spots the finder labels as a likely tornado in its top confidence group.

Compared, on the same days, list length, spacing between spots and road rule, with:
1. **Storm reports alone** (the main baseline): the same reports, tornado reports first, then by number of reports
   nearby.
2. **Rotation tracks alone:** the strongest low-level rotation, nothing else.
3. **Chance:** random road spots inside areas with some rotation, averaged over many draws.

## Changes after this was written
Made on tuning days, before any held-out day was downloaded, run or looked at:
- **Storm reports are read from the original bulletins**, not the ready-made report feed. That feed stamps a report
  with the issue time of the *last* bulletin that repeated it, so 103 of 115 reports on May 12, 2023 looked "too late".
  This made the storm-report baseline much stronger, and fair.
- **"UNKNOWN" tracks count as tornadoes.** It is the DAT's older word for EFU. The day-picking script did not count
  them, which only makes its "at least 3 tracks" rule a little stricter.
- **Fewer than 20 spots may be listed** when nothing else reaches the minimum score.
- **Hail check added** (not in the original plan): the ten biggest radar-hail places against hail reports of 1 inch or
  more within 8 km and 45 minutes. Hail reports are never used to make that list.
- **Satellite check added**: only a second opinion, never part of the ranking.

The settings and code were frozen in the commit named "Damage finder: settings frozen before held-out days".

After the held-out days were run (settings and ranking code unchanged; the first run's scores and the rerun's match):
- **"Radar only" comparison added:** the finder with storm reports switched off, to see what each part brings.
- Distances per track are now kept for every list, and the maps draw the survey on top of the spots so it can be seen.
- A debris area now counts for its whole time span, and roads without a name carry a warning. Neither touches the
  scores: no debris file was used.
