"""Print the totals used in REPORT.md from the saved scores.   python -m verify.summary"""
import json
import statistics as st
from pathlib import Path

R = Path(__file__).resolve().parents[1] / "results"
LISTS = ("finder", "reports", "rotation", "radar_only", "chance")


def main():
    for split in ("held-out", "tuning"):
        days = json.loads((R / f"scores-{split}.json").read_text())["days"]
        tor, quiet = [d for d in days if d["kind"] == "tornado"], [d for d in days if d["kind"] != "tornado"]
        n, n1 = (sum(d["finder"][k] for d in tor) for k in ("tracks", "tracks_ef1"))
        print(f"\n{split}: {n} tracks, {n1} EF1+")
        for k in LISTS:
            t = lambda key: round(sum(d[k][key] for d in tor), 1)  # noqa: E731
            print(f"  {k:11s} top20 1/3/5 km {t('found_top20_1km')}/{t('found_top20_3km')}/{t('found_top20_5km')}  EF1+ {t('found_ef1_top20_3km')}"
                  f"  top10 {t('found_top10_3km')}  listed {t('listed')}  no survey {t('no_survey_top20')}, top10 {t('no_survey_top10')}")
            if k != "chance":
                km = [x for d in tor for x in d[k]["spot_to_survey_km"]]
                det = [r[k + "_km"] for d in tor for r in d["tracks_detail"]]
                ok = [x for x in det if x is not None and x <= 3]
                print(f"              spot to survey: median {st.median(km):.1f} km; found path to spot: median {st.median(ok):.1f} km")
        det = [r for d in tor for r in d["tracks_detail"]]
        f, q = [(r["finder_km"] or 99) <= 3 for r in det], [(r["reports_km"] or 99) <= 3 for r in det]
        print("  both", sum(a and b for a, b in zip(f, q)), "finder only", sum(a and not b for a, b in zip(f, q)),
              "reports only", sum(b and not a for a, b in zip(f, q)), "neither", sum(not a and not b for a, b in zip(f, q)))
        for d in days:
            print("  ", d["id"], d["kind"], {k: (d[k]["found_top20_3km"], d[k]["no_survey_top20"], d[k]["listed"]) for k in LISTS[:4]},
                  d["finder"]["tracks"], d["finder"]["found_median_km"], d["groups"], "strong tornado", d["strong_tornado"], d["survey"])
            print("     hail", {k: v for k, v in d["hail"].items() if k != "radar_vs_report_inches"})
        for g in ("strong", "fair", "long shot"):
            hit = tot = 0
            for d in tor:
                fs = [x["properties"] for x in json.loads((R / f"{d['id']}.geojson").read_text())["features"] if x["properties"]["kind"] == "damage-spot"]
                for p, x in zip(fs, d["finder"]["spot_to_survey_km"]):
                    if p["confidence"] == g:
                        tot, hit = tot + 1, hit + (x <= 3)
            print(f"  {g}: {hit} of {tot} within 3 km of surveyed damage (tornado days)")
        print("  strong tornado spots on quiet days:", sum(d["strong_tornado"] for d in quiet))
        f = R / f"satellite-{split}.json"
        if f.exists():
            rows = json.loads(f.read_text())
            for name, near in (("near surveyed tornado", True), ("not near", False)):
                s = [r["result"] for r in rows if (r["survey_km"] is not None and r["survey_km"] <= 3) == near]
                print("  satellite,", name, {k: s.count(k) for k in sorted(set(s))})


if __name__ == "__main__":
    main()
