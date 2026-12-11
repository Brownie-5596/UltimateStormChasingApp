import csv

import numpy as np

from chasemedia import external, sprites
from conftest import needs_ffmpeg


@needs_ffmpeg
def test_sprite_found_white_flash_and_tail_light_ignored(samples, settings, tmp_path):
    path = samples["sprites"]
    info = external.probe(path, settings)
    w, h = external.analysis_size(info, sprites.ANALYSIS_WIDTH)
    s = sprites.measure(external.read_frames(path, info, w, h, "rgb24", settings), info.fps)
    found = sprites.detect(s)
    good = [x for x in found if x.kind == "sprite"]
    assert len(good) == 1
    assert abs(good[0].peak - samples["sprites_truth"]["sprite"]) <= 1
    # Location: the patch was at x 296-312 of 480, y 30-62 of 272.
    assert 0.55 < (good[0].x + 0.5) * sprites.BLOCK / w < 0.7
    assert (good[0].y + 0.5) * sprites.BLOCK / h < 0.3
    assert not any(120 <= x.peak <= 122 and x.kind == "sprite" for x in found)

    res = sprites.write_outputs(path, info, s, found, tmp_path, settings)
    assert res["sprites"] == 1
    rows = list(csv.DictReader(open(tmp_path / "sprites.csv", encoding="utf-8-sig")))
    sprite_row = [r for r in rows if r["kind"] == "sprite"][0]
    assert (tmp_path / sprite_row["still"]).is_file()
    assert (tmp_path / sprite_row["crop"]).is_file()


def test_repeating_red_light_flagged():
    n = 900
    score = np.zeros(n, np.float32)
    for f in range(30, n, 45):  # blinks every 1.5 s in the same place
        score[f] = 20
    s = sprites.RedSeries(30.0, score, np.full(n, 3, np.int32), np.full(n, 7, np.int32),
                          np.zeros(n, np.float32), (30, 60), (480, 270))
    found = sprites.detect(s)
    assert found and all(x.kind == "not a sprite" for x in found)
