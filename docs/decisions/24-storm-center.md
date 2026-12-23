# Storm positions fix: decisions

## SC-1: Where the middle of a storm is
- **Question:** The storm file (ProbSevere, from NOAA) gives each storm a middle, but its longitude is cut to whole degrees: -92.6 comes as -92. What should the app use?
- **Options:** (a) the average of the outline's corners; (b) the middle of the outline's area; (c) the edge nearest to you.
- **What I picked, and why:** (b). Corners bunch up along ragged edges, so (a) drifts toward those. (c) would change what "closest storm" means. A strongly bent storm's middle can fall outside it (about 1 in 100); then the nearest place on its edge is used.
- **Measured:** every 12th file of 14 days in 2026 (5,914 storms). Before: half of the storms were more than about 25 miles off, the worst 55, and 5,498 (93%) of the middles were outside the storm's own outline. For someone 20 miles south, the direction was at least 45 degrees off for 3,524 (60%). After: none are outside. The most any bent storm's middle was moved to reach its edge is 2.5 miles.
- **Assumptions:** the outlines themselves are right. The file's latitude agrees with them, which was checked.
- **How sure:** high.
- **What I did:** one place in the app's code (`ProbSevere.parse`), which the Dashboard's storms, the wall and night-photo screens, and the radio's storm-track messages all read. Wording, limits and rules for speaking are the same. Because positions and arrival times are now right, a storm that really comes toward you is announced where it wasn't before, and the other way around.
- **To change it:** small fix.

## SC-2: Other uses of the same numbers
Searched the app, the background engine and the research folders. The damage finder uses the outlines only. The core check (pull request #55) has its own copy of this mistake, fixed there.
