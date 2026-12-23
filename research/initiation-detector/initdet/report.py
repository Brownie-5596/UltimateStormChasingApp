"""Makes results/REPORT.md and its charts from the saved summaries."""
from __future__ import annotations

import json
import math
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

from .evaluate import METHODS, TRUTHS

INK, SOFT, GRID = "#191919", "#666666", "#e4e4e4"
BLUE, ORANGE, GRAY = "#257de0", "#f47230", "#b9b9b9"
SETS = {"test": "Daytime test days", "night": "Night test days"}


def _style(ax):
    ax.spines[["top", "right", "left"]].set_visible(False)
    ax.spines["bottom"].set_color(GRID)
    ax.tick_params(colors=SOFT, length=0, labelsize=9)
    ax.set_axisbelow(True)


def pct(v: float) -> str:
    return "n/a" if v is None or math.isnan(v) else f"{100 * v:.0f}%"


def rng(m: dict, key: str) -> str:
    r = m["range"].get(key)
    return "" if not r else f" ({pct(r[0])} to {pct(r[1])})" if key != "median_lead" else f" ({r[0]:.0f} to {r[1]:.0f})"


def chart_leads(s: dict, path: Path) -> None:
    order = ["detector", "infrared", "cold", "prob25", "prob50"]
    fig, ax = plt.subplots(figsize=(8, 3.6), dpi=150)
    for y, m in enumerate(reversed(order)):
        leads = s["methods"]["radar"][m]["leads"]
        n: dict = {}
        for v in leads:                               # stack equal minutes so every start shows
            k = round(v / 2)
            n[k] = n.get(k, 0) + 1
            ax.plot(v, y + 0.13 * (n[k] - 1) - 0.1, "o", ms=6, color=BLUE if m in ("detector", "infrared") else GRAY, mec="white", mew=.8)
        ax.text(62, y, f"{len(leads)} of {s['methods']['radar'][m]['events']}", va="center", fontsize=9, color=INK)
    ax.set_yticks(range(len(order)), [METHODS[m] for m in reversed(order)], color=INK)
    ax.set_xlim(0, 70)
    ax.set_xticks(range(0, 61, 10))
    ax.set_ylim(-0.5, len(order) - 0.2)
    ax.grid(axis="x", color=GRID, lw=.8)
    ax.set_xlabel("Minutes from ping to first 35 dBZ. Each dot is one new storm caught ahead of time.", color=SOFT, fontsize=9)
    ax.set_title("How far ahead each method caught new storms", loc="left", color=INK, fontsize=12)
    _style(ax)
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def chart_days(s: dict, path: Path) -> None:
    ids = list(s["per_day"])
    fig, axes = plt.subplots(1, 2, figsize=(9.5, 0.36 * len(ids) + 1.7), dpi=150, sharey=True)
    names = [f"{s['per_day'][i]['day']}  {s['per_day'][i]['town']} ({s['per_day'][i]['group']})" for i in ids]
    d = [s["per_day"][i]["radar"]["infrared"] for i in ids]
    for ax, a, b, la, lb, title in ((axes[0], "hits", "misses", "caught ahead", "missed", "New storms"),
                                    (axes[1], "good", "false", "a storm followed", "false alarm", "Pings")):
        y = range(len(ids))
        first, second = [x[a] for x in d], [x[b] for x in d]
        ax.barh(y, first, height=.6, color=BLUE, label=la, edgecolor="white", lw=1)
        ax.barh(y, second, left=first, height=.6, color=ORANGE if b == "false" else GRAY, label=lb, edgecolor="white", lw=1)
        for i, (p, q) in enumerate(zip(first, second)):
            ax.text(p + q + .2, i, f"{p} of {p + q}" if p + q else "none", va="center", fontsize=8, color=SOFT)
        ax.set_title(title, loc="left", color=INK, fontsize=11)
        ax.legend(frameon=False, fontsize=8, loc="lower center", bbox_to_anchor=(.5, -0.02 - 1.0 / (len(ids) + 2)), ncol=2,
                  labelcolor=INK)
        ax.set_xlim(0, max([p + q for p, q in zip(first, second)] + [1]) * 1.25)
        ax.set_xticks([])
        _style(ax)
    axes[0].set_yticks(range(len(ids)), names, color=INK)
    axes[0].invert_yaxis()
    fig.tight_layout()
    fig.savefig(path, bbox_inches="tight")
    plt.close(fig)


def table(s: dict, truth: str) -> list[str]:
    out = ["| Method | New storms caught ahead | Pings | False alarms | Late | Share caught (POD) | Share false (FAR) | CSI | "
           "Typical lead (min) |".replace("New storms", "Starts"), "|---|---|---|---|---|---|---|---|---|"]
    for m, name in METHODS.items():
        t = s["methods"][truth][m]
        lead = "n/a" if math.isnan(t["median_lead"]) else f"{t['median_lead']:.0f}{rng(t, 'median_lead')}"
        out.append(f"| {name} | {t['hits']} of {t['events']} | {t['pings']} | {t['false']} | {t['late']} | {pct(t['pod'])}"
                   f"{rng(t, 'pod')} | {pct(t['far'])}{rng(t, 'far')} | {t['csi']:.2f} | {lead} |")
    c = s["chance"][truth]
    out.append(f"| Chance: same pings on random other towers | | | | | {pct(c['pod'])} | {pct(c['far'])} | {c['csi']:.2f} | |")
    return out


def build(folder: Path) -> None:
    md = ["# Results on past days", "",
          "Made by `python run.py cases report`. The rules, written before any data was read, are in "
          "[cases/PROTOCOL.md](../cases/PROTOCOL.md). Numbers in brackets are the 5 to 95% range when whole days are redrawn "
          "at random: with this few days they are wide, so small differences between methods mean little.", ""]
    for name, title in SETS.items():
        p = folder / name / "summary.json"
        if not p.exists():
            md += [f"## {title}", "", "Not run yet.", ""]
            continue
        s = json.loads(p.read_text(encoding="utf-8"))
        chart_leads(s, folder / f"{name}-leads.png")
        chart_days(s, folder / f"{name}-days.png")
        md += [f"## {title} ({s['days']} days)", ""]
        for truth, words in TRUTHS.items():
            md += [f"### Against {words}", "", *table(s, truth), ""]
        md += ["The day-by-day chart and table show the infrared-only version, which is the one live mode uses.", "",
               f"![Lead times]({name}-leads.png)", "", f"![Day by day]({name}-days.png)", "",
               "| Day | Town | Forecast group | New storms | Caught | Missed | Pings | False | Late | First-lightning starts | "
               "Caught |", "|---|---|---|---|---|---|---|---|---|---|---|"]
        for d in s["per_day"].values():
            r, g = d["radar"]["infrared"], d["lightning"]["infrared"]
            md.append(f"| {d['day']} | {d['town']} | {d['group']} | {r['events']} | {r['hits']} | {r['misses']} | {r['pings']} | "
                      f"{r['false']} | {r['late']} | {g['events']} | {g['hits']} |")
        gaps = [f"{d['day']}: {k} {v:.0%} missing" for d in s["per_day"].values() for k, v in d["missing"].items() if v > .02]
        md += ["", "Data gaps: " + ("; ".join(gaps) if gaps else "none over 2%.") , "",
               f"Every ping and every start: [{name}/pings.csv]({name}/pings.csv), [{name}/events.csv]({name}/events.csv).", ""]
    p = folder / "second-look.json"
    if p.exists():
        s = json.loads(p.read_text(encoding="utf-8"))
        md += ["## A second look, after the test", "",
               "Would more days to learn from help? Here the score was fitted again on all 23 days, and each day was scored by a "
               "version that never saw it. This was done after the test days had been opened, so it is a hint, not a fresh "
               "test. These settings are **not** the ones in use.", "",
               "| Version | Starts caught ahead | Pings | False alarms | Late | Share caught | Share false | CSI | "
               "Typical lead (min) |", "|---|---|---|---|---|---|---|---|---|"]
        for k, t in s["results"].items():
            md.append(f"| {k} | {t['hits']} of {t['events']} | {t['pings']} | {t['false']} | {t['late']} | {pct(t['pod'])}"
                      f"{rng(t, 'pod')} | {pct(t['far'])}{rng(t, 'far')} | {t['csi']:.2f} | {t['median_lead']:.0f} |")
        md.append("")
    (folder / "REPORT.md").write_text("\n".join(md), encoding="utf-8")
