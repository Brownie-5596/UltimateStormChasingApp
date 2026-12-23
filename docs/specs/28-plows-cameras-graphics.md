# Spec 28: Cameras in one tap, snow plows, last plowed, and NWS graphics

Asked for by the owner on December 23, 2026, during the storm. Owned folders: the files listed under "Where it is".

## What it does
1. **Traffic cameras.** Tapping a camera shows its latest picture right in the card, with its age ("OLD picture" after
   30 minutes) and arrows for the site's other views. All views a site has are kept (Nebraska and Iowa sites lost
   some). Cameras show from farther out, and every state's list loads, nearby ones first.
2. **Snow plows** (map layer, on in Winter): state plows in ND, MN, IA, NE and KS, where each was in the past hour, and
   its latest pictures where the state shares them. No list was found for SD.
3. **Last plowed (as seen)** (map layer, on in Winter): highways colored by how long ago a plow was seen on them, with
   the last pass by direction in the card.
4. **NWS graphics** (Weather Stories) at the top of Feed › NWS offices, offices near you first, with a "New" mark and a
   notification while monitoring.

## Rules for "last plowed"
No state publishes it, so it's worked out from plow positions. A missed pass is better than one that never happened.
- Highways come from the 511 winter road reports, cut into pieces of about a mile.
- Two positions of a truck count when they're at most 15 minutes apart, it moved at least 0.15 miles at 3 to 80 mph,
  and both are within 0.1 mile of the same highway. If two highways fit and the feed doesn't name one, nothing counts.
- When the state names the truck's road, it has to be that one. Under 12 mph for more than 5 minutes doesn't count: the
  truck could have left the road and come back.
- No color means "no plow seen", never "not plowed". The card says the blade may have been up, and that wind can drift
  the road shut again.
- The colors are drawn beside the road, so closures and 511 conditions stay visible. None is green.
- The app sees plows only while the map is open or you drive with a plow layer on. The PC engine records all storm and
  serves `feeds/plow-log.json`; the app merges both, newest per direction.

## Feed facts (checked December 23, 2026)
- ND: `messageTime` is UTC; the number beside it is 6 hours off. IA: use `MODIFIEDDT` (`LOGDT` is 6 hours off).
- NE and KS: ask for `views(plowType:"plowCameras")`, or nearby fixed cameras come back as the plow's pictures.
- Cameras: about 5,600 pictures outside SD, most 2 to 8 minutes old, a few hours old.

## Where it is
`Packages/HazardsCore/.../Plows.swift`, `App/Map/LatestPicture.swift`, `App/Services/WeatherStoryCenter.swift`,
`App/Views/WeatherStoryViews.swift`, `Packages/StormRadioCore/.../WeatherStories.swift`, and `engine/` for the recorder.

## Status
App side built. Package tests pass, and the plow feeds were read live from all five states. Nothing has been tried on
an iPad yet.

The PC recorder and graphics pings are merged (#70). Checked live during the storm: 27 of 27 passes checked by hand had
the right road and direction. No graphics ping has gone out for real yet.
