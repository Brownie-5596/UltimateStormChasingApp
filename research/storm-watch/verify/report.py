"""Numbers and pictures for REPORT.md, from the settings in stormwatch/settings.py.

    python -m verify.report --cache work          writes results/scores.json and results/*.png
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from collections import Counter
from dataclasses import asdict, replace
from datetime import datetime, timezone
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import debris, geo, level2, radars  # noqa: E402
from stormwatch.rotation import Rule  # noqa: E402
from stormwatch.settings import DEBRIS, DEBRIS_KEY, RISE, TURN  # noqa: E402
from stormwatch.turns import simple_calls  # noqa: E402
from verify import score_debris as sd, score_rotation as sr, score_turns as st  # noqa: E402
from verify.get_data import cases  # noqa: E402

HERE = Path(__file__).resolve().parents[1]
OUT = HERE / "results"
BLUE, ORANGE, AQUA, YELLOW, MAGENTA = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"
INK, SOFT, GRID, BASE = "#191919", "#666666", "#e7e7e7", "#c2c2c2"
plt.rcParams.update({"font.size": 10, "text.color": INK, "axes.labelcolor": SOFT, "xtick.color": SOFT, "ytick.color": SOFT,
                     "axes.edgecolor": BASE, "axes.grid": True, "grid.color": GRID, "grid.linewidth": .7,
                     "axes.axisbelow": True, "axes.spines.top": False, "axes.spines.right": False, "axes.titlelocation": "left",
                     "axes.titlesize": 12, "axes.titleweight": "bold", "legend.frameon": False, "savefig.dpi": 110})


def hhmm(t):
    return datetime.fromtimestamp(t, timezone.utc).strftime("%H:%M")


def save(fig, name, rect=(0, 0, 1, 1)):
    fig.tight_layout(rect=rect)
    fig.savefig(OUT / name, bbox_inches="tight", facecolor="white")
    plt.close(fig)


# ---------------------------------------------------------------- turns

def turn_tradeoff(groups):
    """Caught against false alarms while the required turn goes from 10 to 35 degrees."""
    fig, axs = plt.subplots(1, 2, figsize=(10, 4.3), sharey=True)
    table = {}
    for ax, (name, cs) in zip(axs, groups.items()):
        for label, color, make in (("two sources agree (ours)", BLUE, lambda d: lambda c: c.calls(replace(TURN, degrees=d, each=min(TURN.each, d)))),
                                   ("ProbSevere motion alone", ORANGE, lambda d: lambda c: simple_calls(c.tk, c.start, c.end + 1800, d))):
            rows = [(d, st.total(cs, make(d))) for d in (10, 15, 20, 25, 30, 35)]
            table[f"{name} {label}"] = {d: r for d, r in rows}
            x, y = [r["false_per_100_storm_hours"] for _, r in rows], [100 * r["share_caught"] for _, r in rows]
            ax.plot(x, y, "-o", color=color, lw=2, ms=6, label=label, markeredgecolor="white")
            for i in ((0, 5) if color == BLUE else (0, 2, 5)):
                ax.annotate(f"{rows[i][0]}°", (x[i], y[i]), textcoords="offset points", xytext=(6, 5), color=SOFT, fontsize=9)
            if color == BLUE:
                ax.annotate("20°, in use", (x[2], y[2]), textcoords="offset points", xytext=(12, -14), color=SOFT, fontsize=9)
        n = st.total(cs, lambda c: [])["turns"]
        ax.set_title(f"{name} days ({n} true right turns)")
        ax.set_xlabel("False right-turn calls per 100 storm-hours")
        ax.set_ylim(-3, 103)
        ax.set_xlim(left=-1)
    axs[0].set_ylabel("True right turns caught, %")
    axs[0].legend(loc="lower right")
    save(fig, "turns-tradeoff.png")
    return table


def turn_map(items, name, title):
    """Where the storm really went, and what the call said."""
    fig, axs = plt.subplots(1, len(items), figsize=(4.6 * len(items), 4.9), squeeze=False)
    for ax, (case, c, kind, real) in zip(axs[0], items):
        for k, p in enumerate(case.truth.paths):
            m = np.abs(p["t"] - c.time) <= 3600
            if m.sum() < 4 or np.hypot(p["x"][m] - c.x, p["y"][m] - c.y).min() > 25:
                continue
            color = {"rotation": BLUE, "echo core": AQUA, "outline": BASE}[p["kind"]]
            past = m & (p["t"] <= c.time)
            ax.plot(p["x"][past] - c.x, p["y"][past] - c.y, color=color, lw=2)
            ax.plot(p["x"][m & ~past] - c.x, p["y"][m & ~past] - c.y, color=color, lw=2, ls=(0, (1.5, 1.5)))
        for m, col, lab in ((c.before, SOFT, "old motion"), (c.after, ORANGE, "called motion")):
            ax.annotate("", (m.u * 1.8, m.v * 1.8), (0, 0), arrowprops=dict(arrowstyle="-|>", color=col, lw=1.8))
            ax.text(m.u * 1.8, m.v * 1.8, " " + lab, color=INK, fontsize=9)
        ax.plot(0, 0, "o", color=INK, ms=7)
        lim = 55
        ax.set(xlim=(-lim, lim), ylim=(-lim, lim), aspect="equal", xlabel="km east")
        said = "cannot tell" if real is None else f"really {real:.0f}°"
        ax.set_title(f"{case.c['id']}  {hhmm(c.time)} UTC\ncalled {c.turn:+.0f}°, {said}", fontsize=10)
    axs[0][0].set_ylabel("km north")
    h = [plt.Line2D([], [], color=BLUE, lw=2), plt.Line2D([], [], color=AQUA, lw=2), plt.Line2D([], [], color=BASE, lw=2),
         plt.Line2D([], [], color=SOFT, lw=2, ls=(0, (1.5, 1.5)))]
    fig.legend(h, ["rotation path", "echo core path", "outline path", "dotted: after the call"], loc="upper center",
               ncol=4, bbox_to_anchor=(0.5, 0.06))
    fig.suptitle(title, x=0.01, ha="left", fontweight="bold")
    save(fig, name, (0, 0.06, 1, 0.97))


def missed_turn_map(items, name, title):
    fig, axs = plt.subplots(1, len(items), figsize=(4.6 * len(items), 4.9), squeeze=False)
    for ax, (case, e) in zip(axs[0], items):
        for p in case.truth.paths:
            m = np.abs(p["t"] - e["time"]) <= 2400
            if m.sum() < 4 or np.hypot(p["x"][m] - e["x"], p["y"][m] - e["y"]).min() > 25:
                continue
            color = {"rotation": BLUE, "echo core": AQUA, "outline": BASE}[p["kind"]]
            ax.plot(p["x"][m] - e["x"], p["y"][m] - e["y"], "-", color=color, lw=2)
        ax.plot(0, 0, "o", color=INK, ms=7)
        ax.set(xlim=(-55, 55), ylim=(-55, 55), aspect="equal", xlabel="km east")
        ax.set_title(f"{case.c['id']}  {hhmm(e['time'])} UTC\nreally turned {e['turn']:+.0f}°", fontsize=10)
    axs[0][0].set_ylabel("km north")
    h = [plt.Line2D([], [], color=c, lw=2) for c in (BLUE, AQUA, BASE)]
    fig.legend(h, ["rotation path", "echo core path", "outline path"], loc="upper center", ncol=3, bbox_to_anchor=(0.5, 0.06))
    fig.suptitle(title, x=0.01, ha="left", fontweight="bold")
    save(fig, name, (0, 0.06, 1, 0.97))


def turns_part(cache, out):
    groups = {"Tuning": [st.Case(c, cache) for c in cases() if c["split"] == "tune"],
              "Scoring": [st.Case(c, cache) for c in cases() if c["split"] == "score"]}
    mine, simple = (lambda c: c.calls(TURN)), (lambda c: simple_calls(c.tk, c.start, c.end + 1800))
    res = {}
    for g, cs in groups.items():
        res[g] = dict(right=st.total(cs, mine), left=st.total(cs, mine, -1), yardstick_right=st.total(cs, simple),
                      yardstick_left=st.total(cs, simple, -1), storm_hours=round(sum(c.hours for c in cs)))
        by = {}
        for c in cs:
            ev, found, rows = st.match(c, mine(c))
            by[c.c["id"]] = dict(group=c.c["group"], true_turns=len(ev), caught=len(found), **Counter(k for _, k, _ in rows))
        res[g]["by_day"] = by
        fc = {}
        for lab, make in (("ours", mine), ("yardstick", simple)):
            rows = st.forecast_check(cs, make)
            fc[lab] = dict(n=len(rows), new_better=sum(r[3] < r[2] for r in rows),
                           old_miss_km=round(float(np.median([r[2] for r in rows])), 1) if rows else None,
                           new_miss_km=round(float(np.median([r[3] for r in rows])), 1) if rows else None)
        res[g]["forecast_30min"] = fc
        typed = [q for c in cs for q in st.typed_check(c, mine(c))]
        res[g]["forecasters"] = dict(n=len(typed), same_way_10=sum(d * c.turn > 0 and abs(d) >= 10 for c, d in typed),
                                     opposite_10=sum(d * c.turn < 0 and abs(d) >= 10 for c, d in typed),
                                     pairs=[[round(c.turn), round(d)] for c, d in typed])
        judged = [(k, q) for c in cs for _, k, q in st.match(c, mine(c))[2] if k != "cannot tell"]
        res[g]["strict_share_true"] = round(sum(q is not None and q >= 20 for _, q in judged) / max(len(judged), 1), 2)
        conf = Counter()
        for c in cs:
            for side in (1, -1):
                for call, kind, _ in st.match(c, mine(c), side)[2]:
                    conf[f"{call.confidence} {kind}"] += 1
        res[g]["by_confidence"] = dict(conf)
    res["tradeoff"] = turn_tradeoff(groups)
    cs = groups["Scoring"]
    rows = [(c, call, kind, real) for c in cs for call, kind, real in st.match(c, mine(c))[2]]
    good = sorted((r for r in rows if r[2] == "true"), key=lambda r: -r[1].turn)[:3]
    bad = sorted((r for r in rows if r[2] in ("false", "small")), key=lambda r: r[3])[:3]
    if good:
        turn_map(good, "turns-hits.png", "The three biggest right-turn calls that counted as caught, scoring days")
    if bad:
        turn_map(bad, "turns-worst-false.png", "Worst right-turn calls on scoring days")
    miss = [(c, e) for c in cs for ev, found, _ in [st.match(c, mine(c))] for i, e in enumerate(ev) if i not in found]
    miss.sort(key=lambda q: -q[1]["turn"])
    if miss:
        missed_turn_map(miss[:3], "turns-worst-missed.png", "Biggest right turns that were missed on scoring days")
    out["turns"] = res


# ---------------------------------------------------------------- rotation

def rotation_part(cache, out):
    groups = {"Tuning": [sr.RotCase(c, cache, TURN) for c in cases() if c["split"] == "tune"],
              "Scoring": [sr.RotCase(c, cache, TURN) for c in cases() if c["split"] == "score"]}
    picks = {"ProbTor alone": sr.BASE, **sr.CHOSEN}
    res = {}
    fig, axs = plt.subplots(1, 2, figsize=(10, 4.4), sharey=True)
    for ax, (g, cs) in zip(axs, groups.items()):
        res[g] = {k: sr.summary(cs, r) for k, r in picks.items()}
        res[g]["verdict"] = {k: sr.verdict(cs, r) for k, r in sr.CHOSEN.items()}
        line = [(x, sr.summary(cs, Rule(x))) for x in sr.ALONE]
        res[g]["sweep"] = {x: s for x, s in line}
        ax.plot([s["false"] for _, s in line], [s["mean_lead_all"] for _, s in line], "-o", color=BLUE, lw=2, ms=6,
                markeredgecolor="white", label="ProbTor alone, at different limits")
        for x, s in line:
            if x in (3, 10, 20, 30, 50):
                ax.annotate(f"{x}%", (s["false"], s["mean_lead_all"]), textcoords="offset points", xytext=(6, -12), color=SOFT, fontsize=9)
        for (k, r), col, mk in zip(sr.CHOSEN.items(), (ORANGE, AQUA, YELLOW), "sD^"):
            s = res[g][k]
            ax.plot(s["false"], s["mean_lead_all"], mk, color=col, ms=9, markeredgecolor="white", label=k)
        ax.set_title(f"{g} days ({line[0][1]['tornadoes']} surveyed tornadoes)")
        ax.set_xlabel("False alerts")
        by_v = {}
        for v in ("ProbSevere", "ProbSevere 3.0"):
            sub = [c for c in cs if c.tk.product == v]
            if sub:
                by_v[v] = sr.summary(sub, picks["ProbTor alone"])
        res[g]["by_version"] = by_v
    axs[0].set_ylim(0, 1.08 * max(q["mean_lead_all"] for g in groups for q in res[g]["sweep"].values()))
    axs[0].set_ylabel("Average lead over all tornadoes, minutes\n(0 when missed)")
    axs[1].legend(loc="lower right", fontsize=9)
    save(fig, "rotation-tradeoff.png")

    cs = groups["Scoring"]
    found, alerts, _ = sr.score(cs, sr.BASE)
    found.sort(key=lambda f: (f["case"], f["t"]["t0"]))
    fig, ax = plt.subplots(figsize=(9, 1.3 + .27 * len(found)))
    for i, f in enumerate(found):
        y = len(found) - 1 - i
        a, w = f["lead"], f["warn"]
        if a is not None and w is not None:
            ax.plot([-a, -max(min(w, 60), -30)], [y + .16, y - .16], color=BASE, lw=2, zorder=1)
        if a is not None:
            ax.plot(-a, y + .16, "o", color=BLUE, ms=7, markeredgecolor="white")
        if w is not None:
            ax.plot(-max(min(w, 60), -30), y - .16, "s", color=ORANGE, ms=7, markeredgecolor="white")
    ax.axvline(0, color=INK, lw=1)
    ax.set_yticks(range(len(found)))
    ax.set_yticklabels([f"{f['case'][:10]} {f['case'][11:]} {hhmm(f['t']['t0'])} {f['t']['ef']}" for f in found][::-1], fontsize=8)
    ax.set_xlim(-63, 32)
    ax.set_ylim(-.8, len(found) - .2)
    ax.set_xlabel("Minutes from the start of the tornado (left = before). 60 means 60 or more.")
    ax.set_title("Each surveyed tornado on the scoring days: our alert and the N W S warning")
    ax.legend([plt.Line2D([], [], marker="o", ls="", color=BLUE, ms=7), plt.Line2D([], [], marker="s", ls="", color=ORANGE, ms=7)],
              ["ProbTor alert at 40%", "N W S tornado warning"], loc="upper center", ncol=2,
              bbox_to_anchor=(0.4, -0.05))
    save(fig, "rotation-leads.png")
    res["false_by_day"] = dict(Counter(c.c["id"] for c, _, ok in alerts if not ok))
    res["alerts_by_day"] = dict(Counter(c.c["id"] for c, _, ok in alerts))
    res["tornadoes"] = [dict(day=f["case"], start=hhmm(f["t"]["t0"]), ef=f["t"]["ef"],
                             lead=None if f["lead"] is None else round(f["lead"]),
                             warning_lead=None if f["warn"] is None else round(f["warn"])) for f in found]
    out["rotation"] = res


# ---------------------------------------------------------------- debris

def panel(cache, items, name, title):
    """Reflectivity, velocity and CC around each spot, from the saved sweeps."""
    fig, axs = plt.subplots(len(items), 3, figsize=(11.5, 3.6 * len(items)), squeeze=False)
    for row, (cid, s, label) in zip(axs, items):
        p = radars.unpack(cache / "radar" / cid / f"{s.site}-{int(s.time)}-{s.elev:.1f}.npz")
        v = debris.unfold(p)
        ray, gate = np.meshgrid(np.arange(level2.RAYS + 1), np.arange(level2.GATES + 1), indexing="ij")
        x, y = p.ground(ray - .5, gate - .5)
        g0, g1 = max(0, int(s.range_km * 4) - 60), min(level2.GATES, int(s.range_km * 4) + 60)
        half = min(90, int(math.degrees(15 / s.range_km) * 2) + 2)
        r0 = int((math.degrees(math.atan2(s.x, s.y)) % 360) * 2)
        rows_ = np.arange(r0 - half, r0 + half + 1)
        for ax, f, cm, lo, hi, lab in zip(row, (p.dbz, v, p.cc), ("turbo", "RdBu_r", "viridis"), (0, -40, .5), (70, 40, 1.0),
                                          ("reflectivity, dBZ", "velocity, m/s", "correlation coefficient")):
            rr = rows_ % level2.RAYS
            X = x[np.append(rr, (rr[-1] + 1) % level2.RAYS)][:, g0:g1 + 1] - s.x
            Y = y[np.append(rr, (rr[-1] + 1) % level2.RAYS)][:, g0:g1 + 1] - s.y
            m = ax.pcolormesh(X, Y, f[rr][:, g0:g1], cmap=cm, vmin=lo, vmax=hi, shading="flat")
            ax.add_patch(plt.Circle((0, 0), 2.5, fill=False, color=INK, lw=1.3))
            ax.set(xlim=(-12, 12), ylim=(-12, 12), aspect="equal")
            ax.grid(False)
            fig.colorbar(m, ax=ax, shrink=.8, label=lab)
        row[0].set_title(f"{label}, {cid}\n{hhmm(s.time)} UTC, {s.site}, beam {s.beam_agl_km:.1f} km up", fontsize=9)
        row[0].set_ylabel("km")
    fig.suptitle(title, x=0.01, ha="left", fontweight="bold")
    save(fig, name, (0, 0, 1, 0.98))


def debris_part(cache, out):
    groups = {"Tuning": [sd.DebrisCase(c, cache) for c in cases() if c["split"] == "tune"],
              "Scoring": [sd.DebrisCase(c, cache) for c in cases() if c["split"] == "score"]}
    res = {}
    for g, cs in groups.items():
        res[g] = {}
        for least in sd.ORDER:
            n, rows, found = sd.score(cs, DEBRIS_KEY, DEBRIS, least)
            res[g][least] = sd.summary(n, found, cs)
        res[g]["low_false_by_day"] = dict(Counter(r[0] for r in sd.score(cs, DEBRIS_KEY, DEBRIS, "low")[1] if r[2] == "false"))
        why = Counter(s.reject for c in cs for s in c.paths(DEBRIS_KEY, DEBRIS)[1] if s.reject)
        res[g]["refused"] = dict(why.most_common())
    cs = groups["Scoring"]
    n, rows, found = sd.score(cs, DEBRIS_KEY, DEBRIS, "medium")
    delay, against = [], []
    res["tornadoes"] = []
    for case, t, s in found:
        obs = case.day.warning(t, observed=True)
        row = dict(day=case.c["id"], start=hhmm(t["t0"]), ef=t["ef"], beam_km=round(sd.beam_at(t, case)[0], 1), found=s is not None)
        if s is not None:
            row["after_start_min"] = round((s.ready - t["t0"]) / 60)
            delay.append(row["after_start_min"])
            if obs:
                row["after_observed_min"] = round((s.ready - obs) / 60)
                against.append(row["after_observed_min"])
        res["tornadoes"].append(row)
    res["known_after_start_min"] = float(np.median(delay)) if delay else None
    res["known_after_observed_min"] = float(np.median(against)) if against else None

    fig, axs = plt.subplots(1, 2, figsize=(10, 4.2), sharey=True)
    for ax, (g, gcs) in zip(axs, groups.items()):
        rng = np.random.default_rng(1)
        for case, t, s in sd.score(gcs, DEBRIS_KEY, DEBRIS, "medium")[2]:
            h = sd.beam_at(t, case)[0]
            y = t["n"] + rng.uniform(-.22, .22)
            ax.plot(h, y, "o" if s else "o", color=BLUE if s else "white", markeredgecolor="white" if s else ORANGE,
                    markeredgewidth=1 if s else 1.8, ms=8, zorder=4 if s else 3)
        ax.axvline(2, color=BASE, lw=1.2)
        ax.text(2.04, -1.35, "2 km", color=SOFT, fontsize=9)
        ax.set_title(f"{g} days")
        ax.set_xlabel("Lowest beam height at the tornado, km above the radar's ground")
        ax.set_yticks(range(-1, 6), ["EFU", "EF0", "EF1", "EF2", "EF3", "EF4", "EF5"])
        ax.set_ylim(-1.5, 5.5)
        ax.set_xlim(left=0)
    axs[0].legend([plt.Line2D([], [], marker="o", ls="", color=BLUE, ms=8),
                   plt.Line2D([], [], marker="o", ls="", color="white", markeredgecolor=ORANGE, markeredgewidth=1.8, ms=8)],
                  ["debris seen (medium or high)", "not seen"], loc="upper right")
    save(fig, "debris-found.png")

    good = sorted((r for r in rows if r[2] == "true"), key=lambda r: -r[1].shear)[:2]
    if good:
        panel(cache, [(r[0], r[1], "real tornado") for r in good], "debris-hits.png", "Debris at surveyed tornadoes, scoring days")
    bad = sorted((r for r in rows if r[2] == "false"), key=lambda r: (-sd.ORDER.index(r[3].confidence), -len(r[3].spots)))[:3]
    if bad:
        panel(cache, [(r[0], r[1], "false alarm") for r in bad], "debris-worst-false.png", "Worst false debris detections, scoring days")
    res["false_list"] = [dict(day=r[0], time=hhmm(r[1].time), radar=r[1].site, looks=len(r[3].spots), rating=r[3].confidence,
                              cc=round(r[1].cc_min, 2), beam_km=round(r[1].beam_agl_km, 1)) for r in rows if r[2] == "false"]
    out["debris"] = res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--part", choices=["turns", "rotation", "debris"])
    a = ap.parse_args()
    f = OUT / "scores.json"
    out = json.loads(f.read_text()) if f.exists() else {}
    out["settings"] = dict(turn=asdict(TURN), rotation=asdict(RISE), debris=asdict(DEBRIS))
    for name, fn in (("turns", turns_part), ("rotation", rotation_part), ("debris", debris_part)):
        if a.part in (None, name):
            fn(a.cache, out)
            print(name, "done", flush=True)
    f.write_text(json.dumps(out, indent=1, default=str) + "\n")


if __name__ == "__main__":
    main()
