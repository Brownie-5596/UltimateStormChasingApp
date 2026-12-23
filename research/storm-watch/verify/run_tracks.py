"""Run the storm followers once per test day and keep the result.   python -m verify.run_tracks --cache work [--split tune]"""
from __future__ import annotations

import argparse
import pickle
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import geo, mrms, track  # noqa: E402
from verify.get_data import area, cases  # noqa: E402


def tracks_for(c, cache: Path, fresh=False) -> track.Tracks:
    f = cache / "tracks" / f"{c['id']}.pkl"
    if f.exists() and not fresh:
        return pickle.loads(f.read_bytes())
    w, s, e, n = area(c["office"], cache)
    tk = track.follow(mrms.steps(cache / "mrms" / c["id"]), geo.Flat((s + n) / 2, (w + e) / 2), mrms.DELAY)
    f.parent.mkdir(exist_ok=True)
    f.write_bytes(pickle.dumps(tk))
    return tk


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--split")
    ap.add_argument("--fresh", action="store_true")
    a = ap.parse_args()
    for c in cases():
        if (not a.split or c["split"] == a.split) and list((a.cache / "mrms" / c["id"]).glob("*.npz")):
            tk = tracks_for(c, a.cache, a.fresh)
            print(c["id"], tk.product, "missing", tk.missing, "tracks", len(tk.rotation), len(tk.echo), len(tk.outline),
                  flush=True)
