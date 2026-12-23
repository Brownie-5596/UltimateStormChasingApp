import ast
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from stormwatch import mrms, output
from stormwatch.rotation import Rule, Series, alerts, arrow
from verify import truth
from verify.select_cases import swing

HERE = Path(__file__).resolve().parents[1]


def one(probtor, **k):
    n = len(probtor)
    z = np.zeros(n)
    d = dict(outline=1, seen=np.arange(n) * 120.0, x=z, y=z, probtor=np.array(probtor, float), maxll=z, p98ll=z, shear=z,
             rise=z, vrot=z * np.nan, couplet=z, turned=np.zeros(n, bool))
    return Series(**{**d, **k})


def test_alert_needs_two_looks_and_stays_one_alert():
    assert alerts([one([0, 40, 0, 0, 40, 0])], Rule(30)) == []
    a = alerts([one([0, 40, 40, 0, 0, 40, 40, 40])], Rule(30))
    assert len(a) == 1 and a[0].start == 240


def test_extras_need_the_probtor_floor_and_missing_data_never_alerts():
    r = Rule(50, 10, "couplet", 18)
    assert alerts([one([20] * 5, vrot=np.full(5, 25.0))], r)
    assert not alerts([one([5] * 5, vrot=np.full(5, 25.0))], r)
    assert not alerts([one([20] * 5)], r)


def test_trend_words():
    assert arrow(one([5] * 6 + [30, 40]), 7) == "rising" and arrow(one([20] * 8), 7) == "steady"


def test_wording_never_says_warning_is_issued():
    t = output.rotation_text(42, -96, 35, "rising", 0, (42, -96.2))
    assert t.startswith("Rotation increasing.") and "not a warning" in t and "tornado warning" not in t.lower()


def test_detectors_never_read_truth():
    for f in (HERE / "stormwatch").glob("*.py"):
        for n in ast.walk(ast.parse(f.read_text(encoding="utf-8"))):
            if isinstance(n, (ast.Import, ast.ImportFrom)):
                names = [a.name for a in n.names] + [getattr(n, "module", None) or ""]
                assert not any(x.startswith("verify") for x in names), f


def test_typed_motion_is_turned_from_coming_from_to_going_toward():
    t = datetime(2024, 5, 21, 23, 58, tzinfo=timezone.utc)
    m = truth.parse_motion("TIME...MOT...LOC 0001Z 232DEG 38KT 4100 9461 \n\n", t)
    assert m["toward"] == 52 and m["kt"] == 38 and m["lon"] == -94.61 and m["time"] == t + timedelta(minutes=3)


def test_swing():
    t = datetime(2024, 5, 21, tzinfo=timezone.utc)
    c = [dict(time=t + timedelta(minutes=20 * k), toward=d, kt=30) for k, d in enumerate((350, 10, 25))]
    assert swing(c) == (35.0, 0.0)


def test_objects_from_both_probsevere_versions():
    import json
    ring = [[-96.1, 42.0], [-95.9, 42.0], [-95.9, 42.2], [-96.1, 42.2], [-96.1, 42.0]]
    base = dict(ID="5", MOTION_EAST="10", MOTION_SOUTH="-5", SIZE="100", MESH="1.0", MAXLLAZ="0.012")
    old = dict(product="ProbSevere", features=[dict(geometry=dict(coordinates=[ring]), properties=base,
                                                    models=dict(probtor=dict(PROB="44")))])
    new = dict(product="ProbSevere 3.0", features=[dict(geometry=dict(coordinates=[ring]),
                                                        properties=dict(base, ProbTor="44"), models={})])
    for d in (old, new):
        _, o = mrms.objects(json.dumps(d).encode(), (-98, 40, -94, 44))
        assert o[0]["probtor"] == 44 and o[0]["v"] == 5 and abs(o[0]["lat"] - 42.1) < 1e-6


def test_warning_update_text_keeps_the_part_still_in_force():
    from verify.truth import version
    text = ("NEC109-262044-\n/O.CAN.KOAX.TO.W.0020.000000T0000Z-240426T2115Z/\nLAT...LON 4106 9680 4144 9672 4143 9670\n$$\n"
            "NEC155-262115-\n/O.CON.KOAX.TO.W.0020.000000T0000Z-240426T2115Z/\nLAT...LON 4106 9680 4144 9672 4143 9670\n"
            "      4136 10042\nTIME...MOT...LOC 2034Z 198DEG 35KT 4108 9673\n\nTORNADO...OBSERVED\nMAX HAIL SIZE...1.75 IN\n$$\n")
    v = version(text, 20, "TO")
    assert v["tornadotag"] == "OBSERVED" and v["rings"][0][3] == [-100.42, 41.36]
    assert v["end"].hour == 21 and v["end"].minute == 15
    assert version(text.replace(".CON.", ".CAN."), 20, "TO") is None
    assert version(text, 21, "TO") is None


def test_a_run_started_on_an_odd_minute_still_lines_up_with_the_files(tmp_path, monkeypatch):
    from datetime import datetime, timedelta, timezone
    from stormwatch import mrms
    t = datetime(2026, 6, 1, 1, 43, 20, tzinfo=timezone.utc)
    monkeypatch.setattr(mrms, "files", lambda s, a, b: {mrms.even(a) + mrms.STEP * i: "key" for i in range(40)})
    monkeypatch.setattr(mrms, "fetch_step", lambda *a: [])
    share = mrms.fetch(t, t + timedelta(hours=1), (0, 0, 1, 1), tmp_path, log=lambda m: None)
    assert min(share.values()) == 1
