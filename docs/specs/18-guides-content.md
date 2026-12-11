# 18 — Guides content (writing, no app code)

**Goal:** offline reference guides the Chase tab shows (spec 06 builds the reader). Markdown in `docs/guides/`, with
simple diagrams (SVG) where they help.

**Owns:** `docs/guides/`.

## 1. Recovery hookup guide (built around the owner's gear)
Gear: kinetic recovery rope, tow strap, soft shackle, receiver-hitch shackle mount on the Titan, sand, shovel, two
traction boards.
- **First, try not to pull**: dig out, traction boards, sand; when that's enough.
- **Where to attach, by vehicle type**: pickups and body-on-frame SUVs (frame-mounted front tow hooks, a shackle block in
  their receiver; never the hitch ball); cars and crossovers (screw-in tow eye from the jack kit: where it's stored,
  how to thread it fully, reverse threads on some brands, never force it); what never to attach to (tie-down/shipping
  loops, suspension, axles, sway bars, steering parts, bumper covers, exhaust).
- **Rope vs. strap**: screw-in tow eyes aren't built for snatch loads; use the strap or a gentle, low-slack, walking-
  pace tug with the kinetic rope; real kinetic pulls only on rated points; size the rope to the vehicle; keep speed low.
- **Setup**: ask first, hazards on, straight-line pull, the stuck driver's steps (ignition on, wheels straight, neutral
  or gentle gas, brake as soon as free), clear snow from tires and tailpipe (carbon monoxide), dampener on the line,
  everyone clear and never between vehicles.
- **Walk away and call it in when**: vehicle on its side or tilted enough to roll, injuries, power lines, busy highway
  shoulder in bad visibility.
- **Tow eye lookup table**: common makes/models in the Midwest → where the tow eye is stored and the cover location.
  Mark anything unverified.
- Include a one-page "quick card" version.

## 2. Damage indicators and degrees of damage
- The Enhanced Fujita scale's damage indicators and degrees of damage (NWS/NOAA public-domain material), organized
  for field use: what to photograph, how to estimate DoD, common mistakes, which DIs are most common in rural ND/NE
  (farm outbuildings, homes, trees, power poles, grain bins).
- A one-page field checklist for documenting damage for the NWS (photos, direction, GPS, scale reference).

## Rules
Be accurate and conservative on safety. Use public-domain or original wording, cite sources at the bottom of each guide,
and mark anything that needs the owner's check.

## Status
**Done (first version, December 2026), on branch `feat/18-guides`.** Everything is in `docs/guides/` (see its README):
- recovery hookup guide, one-page quick card, and tow-eye lookup with a CSV copy for spec 06's search
- EF-scale damage field guide and one-page documentation checklist
- three SVG diagrams

Changes from this spec:
- **Grain bins and center pivots are not EF damage indicators** in the 28-DI scale the NWS still uses. They're
  covered as evidence to document, not rate. A revision in development (ASCE/SEI/AMS, "ASCE 83") would add them.
- **Many current cars have no tow eye at all**, and most car manuals say the tow eye isn't for pulling a car out of
  snow, mud or a ditch. The guide treats tow-eye pulls as steady, strap-only, owner's-choice pulls, and "no eye, no
  hooks" as a tow-truck job.

Items needing the owner's check are listed at the end of each guide.
