"""The timeline picture: one line per run, marks where its first storm, rotation and weak cap show up."""
from __future__ import annotations

import io
from datetime import datetime, timedelta, timezone

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

from .forecast import CENTRAL, span  # noqa: E402

INK, SOFT, GRID = "#191919", "#666666", "#e4e4e4"
STORM, ROTATION, COLD_MARK, CAP, WINDOW = "#257de0", "#f47230", "#00b894", "#e9e6dc", "#dceafb"


def parse(s: str | None) -> datetime | None:
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc) if s else None


def png(item: dict, dpi: int = 110) -> bytes:
    rows = item["models"]
    start, end = parse(item["window_start"]), parse(item["window_end"])
    x = lambda t: (t - start).total_seconds() / 3600
    width = x(end)
    fig, ax = plt.subplots(figsize=(9, 2.6 + 0.34 * max(1, len(rows))), facecolor="white")
    f = item["forecast"]
    handles = {}
    if f["storm"]:
        a, b, mid = (parse(f[k]) for k in ("early", "late", "time"))
        ax.axvspan(max(0, x(a)), min(width, x(b)), color=WINDOW, lw=0, zorder=0)
        ax.axvline(x(mid), color=STORM, lw=1.5, ls=(0, (4, 3)), zorder=1)
    for k, r in enumerate(rows):
        ax.axhline(k, color=GRID, lw=1, zorder=1)
        if r["cap_break_time"]:
            t = x(parse(r["cap_break_time"]))
            handles["Cap weak from here on"] = ax.barh(k, width - t, left=t, height=0.3, color=CAP, zorder=1.5)
        for key, mark, color, size, label in [("ci_time_40dbz", "o", STORM, 90, "First storm (40 dBZ)"),
                                              ("ci_time_kain", "|", COLD_MARK, 190, "First storm at -10 C (35 dBZ)"),
                                              ("uh_time", "^", ROTATION, 80, "First rotation")]:
            if r[key]:
                handles[label] = ax.scatter(x(parse(r[key])), k, marker=mark, s=size, color=color, zorder=3,
                                            linewidths=3 if mark == "|" else 1.5, **({} if mark == "|" else {"edgecolors": "white"}))
        if r["status"] == "missing":
            ax.text(0.1, k, "couldn't be read", va="center", color=SOFT, fontsize=9, backgroundcolor="white")
        elif r["status"] == "quiet" and not r["ci_time_40dbz"]:
            ax.text(width - 0.1, k, "no storm", va="center", ha="right", color=SOFT, fontsize=9, zorder=4,
                    bbox={"facecolor": "white", "edgecolor": "none", "pad": 1.5})
    ax.set_yticks(range(len(rows)), [f"{r['model']} {r['run']}" for r in rows])
    ax.set_ylim(max(len(rows), 1) - 0.4, -0.6)
    step = 1 if width <= 8 else 2
    ticks = [start + timedelta(hours=h) for h in range(0, int(width) + 1, step)]
    local = [t.astimezone(CENTRAL) for t in ticks]
    ax.set_xticks([x(t) for t in ticks], [f"{t:%H}Z\n{u:%I %p}".replace("\n0", "\n") for t, u in zip(ticks, local)])
    ax.set_xlim(-0.2, width + 0.2)
    ax.tick_params(length=0, colors=INK, labelsize=10)
    ax.grid(axis="x", color=GRID, lw=0.8)
    ax.set_axisbelow(True)
    for side in ax.spines.values():
        side.set_visible(False)
    made = parse(item["generated_at"]).astimezone(CENTRAL)
    head = f"First storms over {item['target']['name']}, {start.astimezone(CENTRAL):%a %b} {start.astimezone(CENTRAL).day}"
    if item["replay"]:
        head += "  (REPLAY of a past day)"
    if f["storm"]:
        sub = f"Likely {span(parse(f['early']), parse(f['late']))}, from the HRRR runs (shaded)"
    elif f["runs"]:
        sub = f"{f['runs_with_storm']} of {f['runs']} HRRR runs have a storm"
    else:
        sub = "No HRRR run could be used"
    at = dict(xy=(0, 1), xycoords="axes fraction", textcoords="offset points", va="bottom", annotation_clip=False)
    ax.annotate(head, xytext=(0, 30), fontsize=14, fontweight="bold", color=INK, **at)
    ax.annotate(f"{sub}. Checked {made:%a} {made.hour % 12 or 12}:{made:%M %p %Z}.", xytext=(0, 11), fontsize=10.5, color=SOFT, **at)
    if handles:
        ax.legend(handles.values(), handles.keys(), loc="upper center", bbox_to_anchor=(0.5, -0.45 / (fig.get_figheight() * 0.62)),
                  ncol=len(handles), frameon=False, fontsize=9.5, labelcolor=INK)
    buf = io.BytesIO()
    fig.savefig(buf, dpi=dpi, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    return buf.getvalue()
