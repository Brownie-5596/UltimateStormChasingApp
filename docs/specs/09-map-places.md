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
_Not started._
