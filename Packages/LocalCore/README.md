# LocalCore (spec 04)

Linux-testable logic for Feed › Local. The screens are in `App/Features/Local/`.

| File | What |
|---|---|
| `LocalReport.swift` | The report model (same shape as the engine's `local-reports` feed, see `LOCAL_REPORTS_FEED.md`), and conversion from Storm Radio's `StormReport` (NWS LSR, SpotterNetwork, mPING). |
| `Urgency.swift` | Urgency levels, editable keyword lists, the ranker, and text helpers (stemming, phrase match, similarity, speakable text). |
| `Merge.swift` | Duplicate merging into `LocalCluster`s and feed order. |
| `Mute.swift` | Mutes (source, word, county, single items) and county scopes (everywhere, near you, within X miles, under warnings). |
| `Places.swift` | Offline town list (`Resources/places.txt`), "3 mi SW of Larimore" wording, and a text geocoder. |
| `WhoToCall.swift` | Bundled who-to-call data (`Resources/whotocall_<ST>.json`), the owner's overrides, and the card. |
| `ReportFormatter.swift` | Phone script, X post, SpotterNetwork text and mPING report from what you saw. |
| `Sources.swift` | Bluesky (no login), RSS and IEMBot readers. |
| `Replay.swift` | On-disk history (one JSON-lines file per day) and replay. |
| `LocalModuleCore.swift` | Manifest, settings (`modules.local` in `chase-settings.json`), speech policy, map layer GeoJSON, example feed. |

Run the tests: `swift test` in this folder.

## Who-to-call data

`tools/build_whotocall.py` rebuilds `Sources/LocalCore/Resources/whotocall_*.json` and `places.txt` from public sources
(see the script's header and `docs/research/04-local-reports.md`):

```
cd Packages/LocalCore/tools
pip install -r requirements.txt     # needs poppler's pdftotext for the Nebraska PDF
python build_whotocall.py
python -m pytest -q
```

Coverage today (built 2026-12-11):

| State | NWS office | Sheriff / dispatch | Power companies | Roads | ERs |
|---|---|---|---|---|---|
| ND | all 53 counties | all 53 (ND POST Board) | EIA-861 2025 | ND 511 | 45 |
| NE | all 93 counties | 66 of 93 (NE PSC 911 list; 27 small counties aren't in it) | EIA-861 2025 | NE 511, NSP \*55 | 84 |
| SD, MN, IA, KS | all counties | not bundled (add by hand) | EIA-861 2025 | 511 lines | yes |

Outage numbers are bundled for OPPD, Otter Tail, MidAmerican, Black Hills, NorthWestern and Minnesota Power (checked on
their sites) and Montana-Dakota, Xcel and NPPD (marked "check"). Co-ops and city utilities are listed by name without a
number; the owner adds the ones he needs (long-press on the card) and stars his utility for each county.
