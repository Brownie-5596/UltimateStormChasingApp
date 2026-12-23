# Results on past days

Made by `python run.py cases report`. The rules, written before any data was read, are in [cases/PROTOCOL.md](../cases/PROTOCOL.md). Numbers in brackets are the 5 to 95% range when whole days are redrawn at random: with this few days they are wide, so small differences between methods mean little.

## Daytime test days (14 days)

### Against first 35 dBZ at -10 C

| Method | Starts caught ahead | Pings | False alarms | Late | Share caught (POD) | Share false (FAR) | CSI | Typical lead (min) |
|---|---|---|---|---|---|---|---|---|
| This detector, with visible light | 6 of 62 | 29 | 22 | 2 | 10% (4% to 17%) | 81% (63% to 94%) | 0.07 | 12 (9 to 52) |
| This detector, infrared only (in use) | 14 of 62 | 64 | 45 | 3 | 23% (5% to 37%) | 74% (60% to 93%) | 0.14 | 20 (9 to 25) |
| Plain rule: top colder than -20 C | 20 of 62 | 1422 | 1393 | 5 | 32% (11% to 54%) | 98% (96% to 100%) | 0.02 | 31 (7 to 34) |
| NSSL lightning chance reaches 25% | 1 of 62 | 3 | 2 | 0 | 2% (0% to 5%) | 67% (0% to 100%) | 0.02 | 5 (5 to 5) |
| NSSL lightning chance reaches 50% | 0 of 62 | 1 | 1 | 0 | 0% (0% to 0%) | 100% (100% to 100%) | 0.00 | n/a |
| NSSL 25%, also at storms radar already has | 1 of 62 | 10 | 6 | 2 | 2% (0% to 5%) | 75% (50% to 100%) | 0.02 | 5 (5 to 5) |
| Chance: same pings on random other towers | | | | | 1% | 97% | 0.01 | |

### Against first lightning

| Method | Starts caught ahead | Pings | False alarms | Late | Share caught (POD) | Share false (FAR) | CSI | Typical lead (min) |
|---|---|---|---|---|---|---|---|---|
| This detector, with visible light | 4 of 59 | 29 | 22 | 2 | 7% (2% to 11%) | 81% (62% to 94%) | 0.05 | 7 (2 to 31) |
| This detector, infrared only (in use) | 11 of 59 | 64 | 48 | 4 | 19% (6% to 29%) | 80% (70% to 93%) | 0.11 | 19 (3 to 29) |
| Plain rule: top colder than -20 C | 25 of 59 | 1422 | 1388 | 5 | 42% (16% to 69%) | 98% (95% to 99%) | 0.02 | 34 (16 to 35) |
| NSSL lightning chance reaches 25% | 0 of 59 | 3 | 3 | 0 | 0% (0% to 0%) | 100% (100% to 100%) | 0.00 | n/a |
| NSSL lightning chance reaches 50% | 0 of 59 | 1 | 1 | 0 | 0% (0% to 0%) | 100% (100% to 100%) | 0.00 | n/a |
| NSSL 25%, also at storms radar already has | 0 of 59 | 10 | 6 | 3 | 0% (0% to 0%) | 86% (67% to 100%) | 0.00 | n/a |
| Chance: same pings on random other towers | | | | | 2% | 96% | 0.01 | |

The day-by-day chart and table show the infrared-only version, which is the one live mode uses.

![Lead times](test-leads.png)

![Day by day](test-days.png)

| Day | Town | Forecast group | New storms | Caught | Missed | Pings | False | Late | First-lightning starts | Caught |
|---|---|---|---|---|---|---|---|---|---|---|
| 2025-07-07 | Omaha NE | A | 5 | 1 | 4 | 3 | 2 | 0 | 2 | 0 |
| 2024-05-25 | Omaha NE | A | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 2024-07-01 | Omaha NE | A | 2 | 0 | 2 | 0 | 0 | 0 | 2 | 0 |
| 2024-07-06 | Kearney NE | A | 7 | 1 | 6 | 4 | 3 | 0 | 15 | 2 |
| 2024-08-25 | Huron SD | A | 10 | 3 | 7 | 9 | 7 | 0 | 3 | 1 |
| 2026-07-03 | Huron SD | A | 3 | 0 | 3 | 2 | 1 | 1 | 1 | 0 |
| 2026-08-19 | Kearney NE | B | 0 | 0 | 0 | 2 | 2 | 0 | 0 | 0 |
| 2026-07-26 | Grand Forks ND | B | 6 | 0 | 6 | 2 | 2 | 0 | 8 | 0 |
| 2024-05-21 | Kearney NE | B | 0 | 0 | 0 | 1 | 0 | 0 | 2 | 1 |
| 2024-07-12 | Kearney NE | B | 1 | 0 | 1 | 11 | 11 | 0 | 1 | 0 |
| 2024-06-08 | Grand Forks ND | C | 9 | 0 | 9 | 3 | 3 | 0 | 4 | 0 |
| 2026-07-14 | Omaha NE | C | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 2024-05-07 | Omaha NE | C | 16 | 9 | 7 | 22 | 10 | 1 | 18 | 7 |
| 2025-08-15 | Kearney NE | C | 3 | 0 | 3 | 5 | 4 | 1 | 3 | 0 |

Data gaps: 2024-05-21: lightning 7% missing

Every ping and every start: [test/pings.csv](test/pings.csv), [test/events.csv](test/events.csv).

## Night test days (3 days)

### Against first 35 dBZ at -10 C

| Method | Starts caught ahead | Pings | False alarms | Late | Share caught (POD) | Share false (FAR) | CSI | Typical lead (min) |
|---|---|---|---|---|---|---|---|---|
| This detector, with visible light | 5 of 32 | 6 | 1 | 0 | 16% (0% to 59%) | 17% (0% to 100%) | 0.15 | 18 (18 to 18) |
| This detector, infrared only (in use) | 5 of 32 | 6 | 1 | 0 | 16% (0% to 59%) | 17% (0% to 100%) | 0.15 | 18 (18 to 18) |
| Plain rule: top colder than -20 C | 9 of 32 | 389 | 369 | 3 | 28% (17% to 62%) | 96% (96% to 96%) | 0.04 | 17 (17 to 17) |
| NSSL lightning chance reaches 25% | 0 of 32 | 0 | 0 | 0 | 0% (0% to 0%) | n/a | 0.00 | n/a |
| NSSL lightning chance reaches 50% | 0 of 32 | 0 | 0 | 0 | 0% (0% to 0%) | n/a | 0.00 | n/a |
| NSSL 25%, also at storms radar already has | 0 of 32 | 4 | 3 | 1 | 0% (0% to 0%) | 100% (100% to 100%) | 0.00 | n/a |
| Chance: same pings on random other towers | | | | | 1% | 93% | 0.01 | |

### Against first lightning

| Method | Starts caught ahead | Pings | False alarms | Late | Share caught (POD) | Share false (FAR) | CSI | Typical lead (min) |
|---|---|---|---|---|---|---|---|---|
| This detector, with visible light | 3 of 35 | 6 | 3 | 0 | 9% (0% to 55%) | 50% (40% to 100%) | 0.08 | 28 (28 to 28) |
| This detector, infrared only (in use) | 3 of 35 | 6 | 3 | 0 | 9% (0% to 55%) | 50% (40% to 100%) | 0.08 | 28 (28 to 28) |
| Plain rule: top colder than -20 C | 6 of 35 | 389 | 370 | 5 | 17% (11% to 40%) | 96% (96% to 97%) | 0.03 | 42 (36 to 43) |
| NSSL lightning chance reaches 25% | 0 of 35 | 0 | 0 | 0 | 0% (0% to 0%) | n/a | 0.00 | n/a |
| NSSL lightning chance reaches 50% | 0 of 35 | 0 | 0 | 0 | 0% (0% to 0%) | n/a | 0.00 | n/a |
| NSSL 25%, also at storms radar already has | 0 of 35 | 4 | 2 | 2 | 0% (0% to 0%) | 100% (100% to 100%) | 0.00 | n/a |
| Chance: same pings on random other towers | | | | | 1% | 94% | 0.01 | |

The day-by-day chart and table show the infrared-only version, which is the one live mode uses.

![Lead times](night-leads.png)

![Day by day](night-days.png)

| Day | Town | Forecast group | New storms | Caught | Missed | Pings | False | Late | First-lightning starts | Caught |
|---|---|---|---|---|---|---|---|---|---|---|
| 2026-05-25 | Kearney NE | B | 5 | 0 | 5 | 1 | 1 | 0 | 3 | 0 |
| 2026-06-23 | Grand Forks ND | B | 6 | 5 | 1 | 5 | 0 | 0 | 4 | 3 |
| 2024-08-07 | Kearney NE | B | 21 | 0 | 21 | 0 | 0 | 0 | 28 | 0 |

Data gaps: none over 2%.

Every ping and every start: [night/pings.csv](night/pings.csv), [night/events.csv](night/events.csv).

## A second look, after the test

Would more days to learn from help? Here the score was fitted again on all 23 days, and each day was scored by a version that never saw it. This was done after the test days had been opened, so it is a hint, not a fresh test. These settings are **not** the ones in use.

| Version | Starts caught ahead | Pings | False alarms | Late | Share caught | Share false | CSI | Typical lead (min) |
|---|---|---|---|---|---|---|---|---|
| visible, test days | 27 of 62 | 181 | 150 | 2 | 44% (21% to 59%) | 84% (74% to 94%) | 0.13 | 22 |
| infrared, test days | 16 of 62 | 116 | 92 | 4 | 26% (10% to 38%) | 82% (72% to 95%) | 0.12 | 28 |
| infrared, night days | 6 of 32 | 11 | 3 | 1 | 19% (0% to 71%) | 30% (12% to 100%) | 0.17 | 21 |
