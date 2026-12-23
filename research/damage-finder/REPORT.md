# How well the damage finder matched N W S surveys

**Short answer:** it works, but it doesn't beat simply following the storm reports. On three tornado days it had never
been tuned on, its top 20 spots came within 3 km of **19 of 26** surveyed tornado paths. Storm reports alone also found
**19 of 26**, with shorter lists and fewer empty stops. Each found some the other missed: together, 22 of 26.

- **Trust the "strong" spots.** On held-out days 17 of 22 had surveyed damage within 3 km. "Fair" was 2 of 20 and "long
  shot" 0 of 12. But 18 of those 22 strong spots come from one big day.
- **It helps most where nobody reported anything.** With storm reports switched off it still found 16 of 26.
- **Weak, short tornadoes in squall lines are mostly missed.**
- **The satellite check doesn't work yet.** Don't use it to decide anything.
- **The hail list isn't proven.** See below.

A spot with no survey nearby isn't proof of no damage. Surveys follow known damage, so open country, weak tornadoes and
wind damage are often never surveyed. "No surveyed damage" below means exactly that, not "wrong".

## The test
Ten days, picked at random by a rule written first ([PROTOCOL.md](PROTOCOL.md)). Five were used for tuning. The other
five were held out and run only after the settings were frozen. Each list uses only what was known at 7 AM Central the
next morning (6 AM in winter). No survey reaches the ranking, and storm reports that came from or quoted a survey were removed.

"Found" means a listed spot, already moved to a road, within 3 km (about 2 miles) of the surveyed path.

## Held-out days: the numbers that count
Three tornado days, 26 surveyed tornado paths, 16 of them EF1 or stronger.

| List (up to 20 spots a day) | Found within 1 / 3 / 5 km | EF1+ found | Found by top 10 | Spots listed | Spots with no surveyed damage within 3 km |
|---|---|---|---|---|---|
| **Damage finder** | 10 / **19** / 21 | 14 of 16 | 14 | 54 | 35 |
| Storm reports alone | 12 / **19** / 21 | 12 of 16 | 13 | 34 | 13 |
| Finder without storm reports | 8 / 16 / 19 | 12 of 16 | 13 | 54 | 42 |
| Rotation tracks alone | 9 / 12 / 13 | 7 of 16 | 11 | 60 | 46 |
| Chance (random roads under rotation) | 1 / 3.4 / 5.8 | 2.3 of 16 | 1.6 | 60 | 57 |

Distance: for paths it found, the nearest spot was typically 1.0 km away (storm reports: 0.7 km). From any listed spot
to the nearest surveyed damage, the middle value was 6.8 km (storm reports: 1.5 km).

Of the 26 paths, 15 were found by both the finder and storm reports, 4 by the finder only, 3 by reports only, and 4 by
neither.

| Day | Paths | Finder found | Reports found | Finder spots, no survey | What happened |
|---|---|---|---|---|---|
| April 26, 2024, Des Moines | 16 | 13 | 12 | 5 of 20 | Its best day: long supercell tracks. Still missed an EF2 path by 11 km. |
| May 31, 2026, Sioux Falls | 5 | 5 | 3 | 11 of 14 | Found two short tornadoes that the report list missed. |
| May 9, 2022, Twin Cities | 5 | **1** | 4 | 19 of 20 | Its worst day. Three of the four misses were 3.6 to 5.1 km off. |
| July 22, 2023, Hastings (hail) | 0 | – | – | 1 of 1 | One long shot, correctly quiet. |
| August 11, 2026, North Platte (wind) | 0 | – | – | 15 of 15 | Three fair, twelve long shots. No survey to check wind against. |

**No tornado in the "strong" group on any of the four days without tornadoes.**

![April 26, 2024](results/2024-04-26-DMX.png)
![May 9, 2022](results/2022-05-09-MPX.png)

## Tuning days
These look better or worse than real life, because choices were made while looking at them. 43 paths, 23 EF1+.

| List | Found within 1 / 3 / 5 km | EF1+ | Top 10 | Listed | No surveyed damage |
|---|---|---|---|---|---|
| **Damage finder** | 6 / **15** / 22 | 11 | 12 | 60 | 41 |
| Storm reports alone | 11 / **14** / 17 | 9 | 11 | 50 | 32 |
| Finder without storm reports | 6 / 12 / 15 | 9 | 9 | 49 | 33 |
| Rotation tracks alone | 4 / 9 / 14 | 7 | 5 | 60 | 48 |
| Chance | 1.4 / 4.6 / 7.7 | 3.0 | 2.2 | 60 | 55 |

By day, finder and reports: December 15, 2021, Hastings 5 and 3 of 10; May 12, 2023, Omaha 7 and 8 of 19; April 20,
2025, Quad Cities 3 and 3 of 14. The hail day (June 4, 2024, Wichita) listed 6 spots and the wind day (June 21, 2022,
Topeka) 11, none strong.

About twenty variations of the points were tried. Most changed the result by only one or two paths, which is no more than luck
with three days, so the settings are round numbers rather than the best score. The change that mattered was
taking off the surrounding shear, which cleaned up a large area of false tracks northwest of the Quad Cities radar.
It cost two paths overall and was kept because it makes physical sense.

## Worst failures, and why
- **Moved off the right place.** A storm report is moved to the strongest rotation within 3 km. On May 9, 2022 the
  reports themselves were 1.2 to 1.7 km from three paths, and the finder's spots ended up 3.6 to 5.1 km away. Keeping
  the report's own place is the first thing to try next. It was *not* changed here, because that would be tuning on the
  held-out days. It needs new days to test on.
- **Squall lines.** On April 20, 2025 it found 3 of 14. Those tornadoes were short and weak, and rotation along the line
  looked much the same everywhere.
- **Two storms side by side.** On April 26, 2024 it missed an EF2 path between stronger tracks.

## Biggest hail, checked against hail reports
The list is made from radar alone; reports were only used to check it (within 8 km and 45 minutes).
- Held-out days: 16 of 43 listed places had a report of 1 inch or more nearby. Random places in the same hail
  areas would have had about 19. **So the list doesn't pick better places than chance on that measure.**
- It did cover 17 of the 40 reports of 1.75 inches or more, against about 13 by chance.
- Few people live under most hail swaths, so reports are a weak check. Measuring stones yourself would settle it.
- How much hail is left on the ground was never checked against anything.

## Satellite streaks, checked against surveys
| Spots | Streak seen | Nothing | No clear picture |
|---|---|---|---|
| Held-out, near a surveyed tornado | 1 of 18 | 17 | 0 |
| Held-out, not near one | 4 of 52 | 48 | 0 |
| Tuning, near a surveyed tornado | 5 of 20 | 15 | 0 |
| Tuning, not near one | 9 of 57 | 46 | 2 |

No useful difference. Most of these days were in December, April or May, when fields are bare or barely green, so there
was little to lose. It might do better on a June to August tornado over crops, which this test didn't include.

## Checks on the data
- **Times:** everything is UTC inside. Report times are turned from each bulletin's own time zone, tested around noon and
  midnight. The list shows Central and UTC.
- **Units:** the file reader matched the standard GRIB library on three real files (rotation, hail, temperature), and
  the radar wind reader matched a standard radar library exactly on one file.
- **Roads:** 40 random spots were looked up in OpenStreetMap, a separate source. 37 had a mapped road within 100 m. The
  other 3 were all roads without a name (3 of the 7 unnamed ones), so the list now warns about those.
- **Maps:** the output maps were looked at by eye.
- **Not checked:** running on Windows, a debris file or damage posts file from real storms, a live day with
  thunderstorms (a live run on a quiet December night worked and correctly listed nothing).

## What this can't tell you
Three held-out tornado days is a small test, and the days were chosen because they had surveys. The exact scores could
easily be several paths higher or lower on other days.

## Suggested use
Go to storm reports of damage first, then "strong" spots, especially ones with no report. Skip "long shots" unless
you're passing by.
