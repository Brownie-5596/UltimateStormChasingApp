# 09 — Map: places, viewpoints and chaseability

**Goal:** where to get gas, where to hide from hail, where to stop, where you can see far, and which areas are good
or bad to chase in.

**Owns:** `App/Features/MapPlaces/`, `Packages/PlacesCore/`, `data/pipelines/places/`.

## Layers
- **Gas stations**: brand, 24-hour flag, open-now; **pay-at-pump** (assume yes for big chains, unknown for others);
  the owner can mark stations "pay at pump ✓", "inside only", "old pumps", "closed". "Last gas for X miles" warning
  on rural routes, using the road network ahead.
- **Hail shelters**: gas station canopies, parking garages, car washes, covered parking, big overhangs; **clearance**
  checked against the truck's height (setting, default 6 ft 6 in); open-now filter; nearest **sturdy building** as a
  tornado fallback. Note on every card: never park under an overpass.
- **Bridges and overpasses** (from spec 03) shown here too, so the owner can check for people sheltering under them and
  call it in.
- **Pull-off spots**: the owner's saved safe places to stop (wide shoulder, field approach), with notes and photos.
- **Viewpoint finder**: hilltops and rises along roads with a long, open view, using elevation (USGS 3DEP) and
  **tree cover** (NLCD tree canopy). Each spot gets a view score per direction ("great view to the west, 25 mi").
  Pick a direction (where the storm is) to filter.
- **Chaseability map**: a score grid (e.g. hexagons) combining road density and grid pattern, paved/gravel share,
  minimum-maintenance share, tree cover, terrain, river barriers, cell signal (from spec 10's logs), and where the owner has
  driven. Legend explains each part; tap a hexagon for the breakdown.

## Data
Heavy steps (viewshed, canopy) run in `data/pipelines/places/` on the PC or Google Cloud if Actions is too slow;
outputs are per-state PMTiles in the `layers-places` release.

## Done when
All layers for ND and NE at least, with filters, cards and the last-gas warning.

## Status
**Built (first version) for ND, NE, SD, MN, IA and KS. Not tried on an iPad yet.** Files are made by `data/pipelines/places/` in the
"Data layers" workflow and go in the release `layers-places`: per state `places-<st>.pmtiles` (viewpoints and
chaseability hexagons), `-points.json` (gas, cover, buildings, rest areas), `-fuelgraph.json` (main roads with the
stations on them, for the last-gas warning) and `-views.json` (viewpoints for the nearby list).

Done: gas stations with open-now, 24 hours, diesel and pay-at-pump filters and your marks; the last-gas warning by road,
with a tank-range warning if you set one; hail cover with truck clearance and the nearest sturdy building; overpasses to
check for people (from the Roads files); pull-off spots with notes and photos; viewpoints with a view distance in 16
directions and a direction filter; the chaseability map with changeable weights and a breakdown; Chase › Places.

Decisions changed or added (details in `docs/decisions/2B.md`):
- **Tree heights (Meta and World Resources Institute, 1 m) instead of NLCD canopy**: a view is blocked by how tall trees are.
- **The app's own hexagon grid instead of H3** (no Swift library): `HexGrid.swift` and `hexgrid.py` must stay the same.
- **Anything unknown stays unknown** and stays on the map in gray: hours, clearance, pay at the pump.
- **Tank range starts unset**, so nothing is assumed about the truck.
- Driven roads and cell signal are added on the iPad; they are never in the published files.

- **Last gas counts a station down any road ahead**, not only the road you're on, so it stays quiet when you could turn
  off for gas. It claims nothing past where the roads in the files end, and stays quiet where they just stop.
  `DriveCheckTests` drives real routes on the files, across state lines too, and fails on any false "no gas" warning
  (set `PLACES_FILES`; use `-c release -Xswiftc -enable-testing`, or it takes over 10 minutes).
- Airport, propane, natural-gas, truck-only and on-base pumps, and border, tent and bleacher roofs, are left out.

Not done, or thin:
- Clearances are almost never in the free map data (one place in NE, none in ND), so most cover says "Unknown".
- Opening hours are known for about a third of the stations; the rest say so.
- Overpasses need the Roads download.
- Load the neighbor states too: with ND and NE alone, drives near a state line get fewer last-gas warnings.
- US-385 south from Maverick Junction (SD) to Chadron has 49 miles without gas on the road itself and gets no warning:
  the app counts gas in Hot Springs and Edgemont, which can be reached by side roads, as ahead.
- MN has no tree heights for one tile over Lake Superior, so views there are unknown.
- Rest areas don't show whether they're open. Marking a viewpoint "blocked" isn't there yet.
