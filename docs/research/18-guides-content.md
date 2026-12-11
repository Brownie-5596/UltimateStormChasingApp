# Research — 18 Guides content (recovery hookups, damage indicators)

> Spec: `docs/specs/18-guides-content.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

Finds authoritative, citable sources for the two guides. Guide 1 is vehicle recovery: recovery strap vs kinetic rope,
rated recovery points, the 2008 Nissan Titan, tow eyes and strap ratings. Guide 2 is EF-scale damage indicators and
degrees of damage, the status of the new ASCE standard, and the NWS Damage Assessment Toolkit. It also records the
licence of everything we'd summarize.

## 1. Already exists

**Recovery**

| Name | Link | What it says | License | Use |
|---|---|---|---|---|
| **2008 Nissan Titan Owner's Manual**, §6-14 "Vehicle recovery (freeing a stuck vehicle)" | https://owners.nissanusa.com/content/techpub/ManualsAndGuides/Titan/2008/2008-Titan-owner-manual.pdf ✅ 200 (5.8 MB) | Quoted text: "use a tow strap or other device designed specifically for vehicle recovery. Always follow the recovery device manufacturer's instructions. Attach the tow strap to the towing hook (if so equipped)." "Tow chains or cables must be attached only to the main structural members of the vehicle or the towing hooks (if so equipped)." "Use the towing hook … only to free a vehicle stuck in sand, snow, mud, etc. Never tow the vehicle for a long distance using only the towing hook." "The towing hook is under tremendous force … Never pull the hook at an angle. Always pull the cable straight out from the front or rear." "Pulling devices should be routed so they do not touch any part of the suspension, steering, brake or cooling systems." "**Pulling devices such as ropes or canvas straps are not recommended for use in vehicle towing or recovery.**" "Stand clear of a stuck vehicle." Rocking procedure: VDC off, E-Lock on, rock between R and D, **don't spin tires above 35 mph (12 mph with E-Lock)**. Front "Tow hooks (if so equipped)" are listed at P. 6-14 | © Nissan. Summarize and cite; quote short lines only | Titan section of the guide. **Note the conflict:** Nissan discourages "ropes or canvas straps" in general wording while recommending purpose-built recovery devices. Flag for the owner (§6) |
| **TRED "Guidelines for Safe Use of Kinetic Recovery Ropes"** (PDF) | https://cdn.shopify.com/s/files/1/0662/1809/files/TRED_Kinetic_Rope_Guidelines_WEB.pdf ✅ 200 | NEVER attach to tow balls, tow bars, tie-down points or tow hooks; only to rated recovery points or devices. **Rope MBS 2–3× the GVM of the lighter vehicle.** Wet rope may be ~20 % under strength. Damper or blanket midway on the rope. Bystanders ≥ 1.5× unstretched rope length, to the side, never in line. Vehicles in line (≤ 10° off). Gap 2–3 m less than rope length. Load-rated bow shackles (pin seated then backed off ¼–1 turn); soft shackles "a safer, lighter solution"; never join ropes with metal | © TRED (Australian). Paraphrase | Core of "Rope vs strap" and "Setup" |
| **Yankum Ropes Q&A** | https://yankum.com/pages/recovery-qanda ✅ 200 | At ~5 mph a vehicle applies roughly its own weight in pull force (half at 2.5 mph). **Don't exceed 5 mph.** Example 30,000 lb MBS rope → 7,500 lb vehicle at 4:1. Screw-in bumper tow hooks on most cars/SUVs "are not meant for yanking… can pop out". **A hitch pin is weaker in shear** than a square tube receiver mount. Never loop over the hitch ball. After ~5 back-to-back pulls the rope is warm and stretched, so wait ~5 min. If no movement after 2 full pulls, rethink. Soft shackles to join two ropes | © Yankum. Paraphrase | Speed and pull-count guidance; receiver-mount caveat for the Titan |
| Southern Ropes kinetic rope page | https://www.southernropes.com/pages/kinetic-tow-rope (search result) | Kinetic ropes stretch > 20 %; forces can exceed anchor or shackle limits; never on a winch, no knots, don't combine with chains or cables | © | Supporting |
| Factor 55 | https://www.factor55.com/ ✅ 200 (sizing page URL guessed 404) | Size rope to the GVWR of the lighter vehicle (search snippet) | © | Supporting (unverified page) |
| Australian Govt Product Safety, "Motor vehicle recovery straps" | https://productsafety.gov.au/products/transport/cars/parts-accessories/motor-vehicle-recovery-straps ⚠️ 403 to scripts | (search snippet) "The force of the strap is likely to break or snap off normal attachment points such as tie-down eyes, tow balls, towbars, bull bars and suspension components." Deaths recorded | Govt (Australia), reuse terms not checked | Best "why never the tow ball" citation |
| Queensland Govt, "Recovery straps" | https://www.qld.gov.au/…/vehicle-products/recovery-straps ⚠️ redirect loop to scripts | By law straps must carry MBS and safety instructions; "a number of deaths in Queensland" (search snippet) | Govt | Supporting |
| RACQ snatch strap guide | https://www.racq.com.au/articles/driving-tips/how-to-use-snatch-straps-for-vehicle-recovery ✅ 200 | Motoring-club how-to | © | Supporting |
| Fiat 500X owner's manual (tow eye) | manualslib page 178 (⚠️ 403 to scripts; search snippet) | "the tow eye must be used exclusively for roadside assistance… must not be used to tow vehicles off the road or where there are obstacles… do not use a tow strap with a tow eye" | © FCA | Example that **crossover tow eyes are not recovery points** |
| Reverse-thread tow eyes | manualslib excerpts via search (Ford Ka: "left-hand thread… anticlockwise"; Seat Ateca/Mii, Skoda Superb: screw in anticlockwise / "to the left"; Saab: left-hand thread) | Several European brands use **left-hand threads** | © | Supports the "reverse threads on some brands" warning. **No VW-branded page confirmed** (unverified) |

**Damage indicators**

| Name | Link | What it is | License | Use |
|---|---|---|---|---|
| **SPC Enhanced F-Scale page** | https://www.spc.noaa.gov/efscale/ef-scale.html ✅ 200 | The 28 operational DIs (1 SBO small barns/farm outbuildings … 28 TS softwood tree), operational EF wind ranges (EF0 65–85, EF1 86–110, EF2 111–135, EF3 136–165, EF4 166–200, EF5 > 200 mph, 3-s gust). Each DI number links to `/efscale/N.html`, which is **just a JPG of the DOD table** (e.g. `SBO.jpg` ✅ 200) | NWS public domain (https://www.weather.gov/disclaimer ✅: "public domain, unless specifically noted otherwise") | DI list and DOD tables. The DOD tables must be **retyped** from the JPGs or the TTU report |
| **TTU/WSEC "A Recommendation for an Enhanced Fujita Scale" (2006, Rev. 2)** | https://www.spc.noaa.gov/efscale/ef-ttu.pdf ✅ 200 (also https://www.depts.ttu.edu/nwi/Pubs/FScale/EFScale.pdf ✅ 200) | The source report: DI descriptions, DOD tables with expected/lower/upper speeds | Texas Tech University report (NIST-funded). **No copyright notice found in the text; status unclear.** Treat as copyrighted: summarize, cite, don't paste photos | Canonical DOD numbers |
| **NWS "A Guide to F-Scale Damage Assessment" (April 2003)** | https://training.weather.gov/wdtd/courses/EF-scale/lesson2/FinalNWSF-scaleAssessmentGuide.pdf ✅ 200; NOAA IR record https://repository.library.noaa.gov/view/noaa/26750 (⚠️ 403 to scripts) | 94-page NWS survey guide: what to photograph, construction details, common mistakes | Text public domain (NOAA IR lists it so). The training copy notes some **images are protected**, so don't reuse photos | Field-method and "common mistakes" section |
| NWS WDTD Damage Surveying course | https://training.weather.gov/wdtd/courses/damage-surveying/ ✅ 200 | Official NWS training modules | Public domain (NWS) | Cite as further reading |
| NWS OUN EF-scale page | https://www.weather.gov/oun/efscale ✅ 200 | Explainer | Public domain | Supporting |
| **Canadian EF-Scale DI/DOD guide, Revision 3d (2026)** (Northern Tornadoes Project, Western University; based on ECCC 2013) | https://www.uwo.ca/ntp/docs/EFscale_DI-DOD-Guide_Revision3d.pdf ✅ 200 | Same US DIs 1–23, 25–26 plus Canadian DIs: **C-1 Electrical Transmission Lines, C-2 Trees, C-3 Heritage Churches, C-4 Solid Masonry Houses, C-5 Farm Silos or Grain Bins (C-FSGB), C-6 Sheds, Fences or Outdoor Furniture**. Includes a **tree "scalable box" method** appendix and glossary. SBO and C-FSGB are revised from the draft ASCE standard | Western University doc; reuse terms not stated (unverified). ECCC originals: canada.ca non-commercial reproduction allowed with attribution (canada.ca terms ✅ fetched) | **Best field reference for grain bins and rural damage.** ND/NE farms are exactly its use case. Mark that NWS doesn't officially use C-DIs |
| **Marshall et al. 2022, "On the Current Revision of the EF Scale"** (30th AMS SLS) | https://studio.m-anage.com/ams/30SLS/mediafile/Manuscript/Paper407207/AMS-EFscale-FINAL%20(4).pdf ✅ 200 (ams.confex.com redirects there) | Proposed DIs for the ASCE/SEI/AMS standard (30): Barns & Farm Outbuildings, Wood-Framed Residences, Manufactured Homes (single and double merged), **Passenger Vehicles, Farm Silos & Grain Bins**, Religious Buildings, Electrical Transmission Systems, Free-Standing Poles & Signs, **Single Tree, Multi-Tree, Center Pivot Irrigation Systems, Wind Turbines**, and others | © authors/AMS | "What's coming" box in the guide; rural DIs |
| **ASCE 83 status**: "Standard to Estimate Wind Speed for Tornadoes and …" (ASCE/SEI with AMS) | Committee page https://www.asce.org/…/asce-83---standard-to-estimate-wind-speed-for-tornadoes-and ✅ fetched (chair James LaDue, co-chair Marc Levitan); NIST NCST FY2025 annual report https://www.nist.gov/system/files/documents/2026/03/19/NIST_NCST_FY25_Annual_Report%202-25-26.pdf ✅ 200 | NIST (Mar 2026): "During FY 2025, the treefall method and remote-sensing method chapters had their second Main Committee ballot. **Four additional Damage Indicators in the EF Scale chapter had their first ballot**…" The draft goes to public comment (≥ 45 days) only after full committee approval | – | **Not published as of 2026-12-11** (no ASCE catalog or public-comment notice found). The operational US scale is still the 2007 EF scale with 28 DIs. It's ASCE 83, not ASCE 7 or 49 |
| **NWS Damage Assessment Toolkit (DAT)** viewer and service | Viewer https://apps.dat.noaa.gov/StormDamage/DamageViewer/ ✅ 200; REST `https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/DamageViewer/FeatureServer` ✅ (0 Damage Points, 1 Damage Lines, 2 Damage Polygons; max 2000 records) | Survey points with DI/DOD/EF, tracks with `efscale, maxwind, width, length` | Public domain | Real local examples (FGF/OAX surveys) to cite. Spec 16 uses the archive |

## 2. Data sources

There are no live feeds for this spec. These are the documents we cite. Coverage is national; "✅" means it applies
in that state.

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| SPC EF scale DI list + DOD JPGs | https://www.spc.noaa.gov/efscale/ef-scale.html | HTML + JPG | Static (2007) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | – | ✅ (bundle text) | ✅ 200 |
| TTU EF report 2006 | https://www.spc.noaa.gov/efscale/ef-ttu.pdf | PDF | Static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Unclear (TTU); cite + paraphrase | No | – | ✅ | ✅ 200 |
| NWS F-scale assessment guide 2003 | https://training.weather.gov/wdtd/courses/EF-scale/lesson2/FinalNWSF-scaleAssessmentGuide.pdf | PDF | Static | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Text PD; some images protected | No | – | ✅ | ✅ 200 |
| Canadian EF DI/DOD guide rev 3d | https://www.uwo.ca/ntp/docs/EFscale_DI-DOD-Guide_Revision3d.pdf | PDF | Revised 2023, 2026 | ✅* | ✅* | ✅* | ✅* | ✅* | ✅* | Not stated; cite + paraphrase | No | – | ✅ | ✅ 200 |
| Draft ASCE DI list (Marshall 2022) | studio.m-anage.com link above | PDF | Static | ✅* | ✅* | ✅* | ✅* | ✅* | ✅* | © AMS/authors | No | – | ✅ | ✅ 200 |
| NWS DAT | apps.dat.noaa.gov / services.dat.noaa.gov | Web map / ArcGIS REST | As surveys are entered | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | Public domain | No | 2000/query | ❌ | ✅ 200 |
| 2008 Titan owner's manual | owners.nissanusa.com (above) | PDF | Static | – | – | – | – | – | – | © Nissan | No | – | ✅ | ✅ 200 |
| Kinetic rope guidance (TRED, Yankum) | above | PDF / HTML | Static | – | – | – | – | – | – | © vendors | No | – | ✅ | ✅ 200 |
| Owner-manual portals for the tow eye table | Nissan https://owners.nissanusa.com/ ✅; Chevrolet https://www.chevrolet.com/support/vehicle/manuals-guides ✅; Toyota https://www.toyota.com/owners/warranty-owners-manuals/ ✅; Honda https://owners.honda.com/vehicle-information/manuals ✅; Subaru https://www.subaru.com/owners/vehicle-resources.html ✅; Hyundai https://owners.hyundaiusa.com/us/en/resources/manuals-warranties.html ✅; Ford https://www.ford.com/support/owner-manuals/ ⚠️ 403 to scripts; Mopar (Ram/Jeep/Dodge) ⚠️ 403; Kia ❌ 404 at guessed URL | PDF / HTML | Per model year | – | – | – | – | – | – | © manufacturers: facts (location, thread direction) may be summarized and cited | No | – | ✅ | as listed |

\* Applies in the US only as reference; NWS rates with the 28 US DIs.

## 3. Gaps and blockers

- **No single US authority on civilian vehicle recovery.** There's no NHTSA/SAE consumer standard for kinetic
  recoveries (none found). The best authorities are (1) the **vehicle owner's manual** (attachment points), (2) the
  **rope/strap maker's instructions** (MBS, sizing, speed), and (3) Australian government product-safety pages, which
  are the only government sources found on snatch-strap deaths. → Write conservative guidance and cite all three. Mark
  numeric rules (2–3× GVM, ≤ 5 mph, 1.5× rope length) as manufacturer guidance, not law.
- **WSTDA** (Web Sling & Tiedown Association) recovery-strap standard: site 403 to scripts, not verified. Don't cite
  a standard number we haven't seen.
- **Titan receiver mount rating:** the manual gives trailer hitch ratings, not recovery ratings for the receiver.
  Yankum notes the **hitch pin in shear is the weak link**. → The guide says to use a rated receiver shackle block with
  a grade-rated pin, pull straight, and treat the receiver as a strap/gentle-tug point unless the owner confirms the
  mount's rating. Is the Titan fitted with front tow hooks? The manual says "if so equipped". Check his truck (§6).
- **Tow eye lookup table:** manufacturer portals vary; Ford and Mopar block scripts. The build session should fill
  the table from owner's manuals (search "\<model\> \<year\> owner's manual towing eye") and **mark each row
  verified/unverified with the manual year**. Facts may be paraphrased; don't copy manual diagrams.
- **DOD tables are images on SPC.** Retype from the JPGs or the TTU PDF (expected/lower/upper mph), and check twice.
- **Rural DIs not in the US scale:** grain bins, center pivots, vehicles and power poles (wood distribution poles
  aren't a US DI; only transmission towers TLT and free-standing poles FSP are). → Use the Canadian guide (C-FSGB)
  and the draft ASCE list as "for documentation, not for rating", and tell the owner the NWS surveyor decides.
- **Licences:** NWS/SPC text is public domain. Canadian government text is free for non-commercial reproduction with
  title, author and source URL. Western University's PDF and vendor/manual text are copyrighted, so paraphrase with
  citation (fine for a personal, public repo; no images).

## 4. Recommendation

- **Recovery guide** (`docs/guides/recovery-hookups.md` + `recovery-quick-card.md`):
  - "Try not to pull" section: rocking procedure and tire-speed limit straight from the Titan manual (35 mph,
    12 mph with E-Lock), dig, boards, sand.
  - Attachment by vehicle type: frame tow hooks / rated shackle mounts ✅; receiver shackle block ✅ (straight pull);
    hitch ball ❌; tie-downs, suspension, axles, sway bars, steering, bumper covers, exhaust ❌ (Titan manual +
    TRED + Aus product safety). Cars/crossovers: screw-in tow eye = **strap or gentle walking-pace tug only**, thread
    fully by hand, some are left-hand thread, never force (Fiat 500X, Ford Ka, Seat/Skoda excerpts).
  - Rope vs strap table: rope MBS 2–3× lighter vehicle's GVWR (TRED), ≤ 5 mph (Yankum), damper midway, bystanders
    ≥ 1.5× rope length to the side, soft shackles preferred, no metal joining, wet rope ~20 % weaker, rest after ~5
    pulls, rethink after 2 failed pulls.
  - Stuck driver's steps, CO warning (clear the tailpipe), "walk away and call" list; cite NWS winter-safety pages if
    used.
  - **Tow eye lookup table** as CSV-backed Markdown (`docs/guides/tow-eyes.csv`) so spec 06 can search it. Columns:
    make, model, years, eye stored, socket location, thread (RH/LH/unknown), source, verified (Y/N).
- **Damage guide** (`docs/guides/damage-indicators.md` + `damage-field-checklist.md`):
  - EF ranges and 28 DIs from SPC. Retyped DOD tables for the rural-relevant DIs: **1 SBO, 2 FR12, 3 MHSW, 4 MHDW,
    21 MBS (metal machine sheds), 24 TLT, 26 FSP, 27 TH, 28 TS**.
  - "Rural extras (reference only)": C-FSGB grain bins, center pivots, vehicles, from the Canadian guide and Marshall
    2022.
  - Photo checklist from the NWS 2003 guide: wide plus close, connection details (anchor bolts, nails, straps), debris
    direction, GPS, scale reference, the time.
  - "How to send to NWS": the office's report page (`weather.gov/crh/stormreports?sid=<wfo>`) and the online form
    (see `docs/research/06-chase-tab.md`).
  - Status box: "The ASCE 83 tornado wind-speed standard is still in committee ballots (NIST, Mar 2026). When it's
    published, DIs will change (new grain bin, pivot, vehicle, tree DIs)."
- Every guide ends with a Sources list (URLs above) and ⚠️ marks on anything the owner must check.

## 5. Decisions that change the plan

- **Spec 18:** the "new EF standard" is **ASCE 83 (ASCE/SEI with AMS), still unpublished** (in committee ballot as of
  NIST's Mar 2026 report). The guide must use the **2007 EF scale (28 DIs)** as the rating authority and present the
  new or Canadian rural DIs as reference only.
- **Spec 18:** the DOD tables have to be **retyped**; SPC only has them as images.
- **Spec 18 / 06:** the Titan manual's own text discourages "ropes or canvas straps" in general while telling owners
  to use purpose-built recovery devices on the tow hooks. The guide should state this honestly and recommend kinetic
  pulls **only on frame-mounted rated points**, never the hitch ball.

## 6. Open questions for the owner

- Does your **2008 Titan have the factory front tow hooks** (frame-mounted, "if so equipped")? Is it 4x4 with E-Lock?
- What's the **rated capacity of your receiver shackle mount and its pin** (stamped WLL)? What are your **kinetic
  rope's MBS** and **tow strap's rating**? They go into the quick card.
- Which vehicles do you most often pull out (so the tow-eye table starts with those)?
- Do you want the Canadian grain-bin and tree methods included as "reference only", or keep strictly to the NWS
  28 DIs?
