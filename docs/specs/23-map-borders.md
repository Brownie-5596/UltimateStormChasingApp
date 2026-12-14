# 23 — State and county borders you can always see

**Goal:** state and county lines show everywhere in the U.S. at every zoom, stay visible over satellite imagery, and
the owner can set how they look.

**Owns:** `App/Map/`, `Packages/MapCore/`, and a new `data/pipelines/borders/` if you build the border files with the
data factory. List any change to `data/factory/` under "Shared files touched".

## What's wrong now (checked in the code, December 13)
- **State lines** come from the base map style. In Liberty (the default) they're thin, light-gray dotted lines at 75%
  opacity that only appear from zoom 5 (Positron: zoom 8). On satellite imagery they nearly disappear, and zoomed out
  they're gone.
- **County lines** are the app's own layer (`CountyLinesLayer`, `MapResources/data/counties.geojson`), but that file
  only has 12 states: CO, IA, KS, MN, MO, MT, ND, NE, OK, SD, WI and WY. They also only start at zoom 5. That's why
  Texas, Illinois, Indiana and Michigan had no county lines in his screenshots.
- The only control is the **County lines** switch in Layers. There's no thickness, opacity or color.

## What to build
1. **All 50 states and every county,** from the Census cartographic boundary files (public domain; 1:5,000,000 or
   finer for counties, so lines stay accurate when zoomed in). Bundle them in the app: they're needed offline and in
   every region.
   - Pick the format that stays smooth when panning the whole U.S.: vector tiles (PMTiles) from the data factory, or
     simplified GeoJSON if it measures fine. Keep the app's size increase under about 10 MB.
   - Keep the county features the app already uses (tap a county for its card and NWS offices, county labels,
     "Entering Clay County in 1 mile"), now for every state.
2. **Always visible:** state lines at every zoom level. County lines at every zoom by default, with a "Show county
   lines from zoom" setting (default: always) if the zoomed-out view gets too busy.
3. **Visible on any background:** each line gets an optional dark casing under a light line (or the reverse on the
   street map), so it reads over bright fields, dark forest and snow. Draw borders above imagery and roads but below
   alerts, reports and your position.
4. **A "Borders" section in Layers** with these for **State lines**, **County lines** and **Country lines**:
   - on/off switch
   - **Thickness** slider (thin to bold, with a live preview line)
   - **Opacity** slider
   - **Color** (white, black, yellow, gray, or any color from the color picker)
   - **Solid or dashed**
   - **Outline for contrast** switch (the casing from item 3)

   Also an optional **NWS office areas** line layer (County Warning Areas), off by default, with the same controls.
   Defaults: state lines white, bold, solid, with casing; county lines white, thin, 60% opacity; country lines on.
5. **No double lines:** when your State lines layer is on, hide the base map's own dotted state lines.
6. **Reusable controls:** build the thickness, opacity, color and dash controls so other layers can use them later.
   Use them now for the **NWS alerts** layer too (fill opacity and outline thickness), since a statewide advisory can
   cover the whole screen.
7. Settings are Codable with defaults and decode through the lenient `SettingsIO` path, like every other setting.

## Test steps
Write them per `docs/TEST_STEPS.md`: zoomed all the way out over the U.S., over Texas and Michigan (no county lines
before), on satellite and on the street map, each slider and switch, and the base map's dotted state lines gone.

## Status
Done (feat/23-map-borders).
- **Data:** `Packages/MapCore/tools/borders/make_borders.py` builds `MapResources/data/borders.pmtiles` (4.5 MB:
  state, county, NWS office and country lines plus county and office labels, zooms 0–10, full detail at 10) and
  `counties.json` (5 MB, every county's outline for taps and "Entering Clay County", replacing the 12-state
  `counties.geojson`). The app grows about 7.5 MB. Built with the script, not the data factory, because the files are
  bundled in the app rather than downloaded (no `data/` changes).
- **Lines without coastlines:** state and county lines are the edges two Census counties share, so coasts and lake
  shores aren't drawn as borders. NWS office lines are county edges between counties of two offices (the NWS file's
  own outlines don't line up with the Census lines); the few counties two offices split are drawn as one office's.
  Country lines are Natural Earth's 1:10 million land borders (U.S.–Canada and U.S.–Mexico).
- **Look:** `MapLineStyle` / `BorderSettings` / `MapAlertLook` in MapCore; controls in `App/Map/MapStyleControls.swift`.
  On the light street map a light line is drawn dark with a light outline. Line ends are always round, so switching
  solid and dashed (and every slider) restyles the map live without reloading it.
- **No double lines:** the base map's state lines (and country lines, when Country lines is on) are hidden while the
  layer is on, in every base style and in Imagery + labels.
- **Taps:** there's no invisible county fill any more; county lines answer a tap with the county you tapped inside
  (zoom 5 and closer), for every state.
- **Presets** never turn border layers off (the Chase preset used to turn County lines off).
