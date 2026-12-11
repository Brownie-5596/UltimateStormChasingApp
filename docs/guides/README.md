# Guides

Offline reference guides for the Chase tab (spec 18 writes them; spec 06 builds the reader and bundles this folder
into the app). Everything here is plain Markdown with simple SVG diagrams, so it reads fine on GitHub too.

| Guide | File | Use it when |
|---|---|---|
| Recovery hookup guide | [recovery/recovery-hookup-guide.md](recovery/recovery-hookup-guide.md) | Before and during any pull: full reasoning and details |
| Recovery quick card (1 page) | [recovery/recovery-quick-card.md](recovery/recovery-quick-card.md) | On the roadside, at a glance |
| Tow eye lookup | [recovery/tow-eye-lookup.md](recovery/tow-eye-lookup.md) | Finding the stuck car's tow eye and its bumper cover |
| EF-scale damage field guide | [damage/ef-scale-field-guide.md](damage/ef-scale-field-guide.md) | Estimating degree of damage, learning the indicators |
| Damage documentation checklist (1 page) | [damage/damage-field-checklist.md](damage/damage-field-checklist.md) | On site, documenting damage for the NWS |

## Conventions (for the reader in spec 06)

- One guide per `.md` file. The first `#` heading is the guide's title. `##` headings are its sections (good for a
  table of contents).
- Images are relative links to SVG files in the guide's `img/` folder.
- **⚠️ Check:** marks a fact that is not verified from a primary source, or that the owner should confirm before relying on
  it. Every guide ends with a **Sources** list and a **Needs the owner's check** list.
- The quick card and checklist are written to fit one iPad screen (or one printed page) in big-text mode. Keep them
  short: if something new goes on them, something else comes off.
- `recovery/tow-eye-lookup.csv` holds the same data as the tow eye table, for the Chase tab's make/model search
  (spec 06). **Keep the CSV and the Markdown table in step** when editing either. Columns:
  `make,model,years,front_tow_eye,stored,front_cover,thread,notes,confidence,source`.
  `confidence` is one of `manual` (read in the owner's manual), `secondary` (dealer, forum or how-to source), or
  `unverified`.

## Not advice from a professional

These guides are a careful summary of public sources for the owner's own use. They don't replace the vehicle owner's
manual, the recovery gear maker's instructions, or a professional tow operator. When in doubt, don't pull: call a tow.
