import struct

from pipelines.hazards.bridges_file import MAGIC, bridge, pack

ROW = {"FACILITY_CARRIED_007": "'US 77           '", "STRUCTURE_TYPE_043B": "02", "RECORD_TYPE_005A": "1",
       "OPEN_CLOSED_POSTED_041": "A", "LATDD": 41.7, "LONGDD": -96.5}


def test_keeps_real_bridges_only():
    assert bridge(ROW) == (41.7, -96.5, "Us 77")
    assert bridge({**ROW, "STRUCTURE_TYPE_043B": "19"}) is None  # culvert
    assert bridge({**ROW, "RECORD_TYPE_005A": "2"}) is None  # the road under it
    assert bridge({**ROW, "OPEN_CLOSED_POSTED_041": "K"}) is None
    assert bridge({**ROW, "LATDD": 0}) is None


def test_pack_layout():
    data = pack([(41.7, -96.5, "Us 77"), (41.6, -96.4, "I-80"), (41.7, -96.5, "Us 77")])
    assert data[:4] == MAGIC
    count, size = struct.unpack("<II", data[4:12])
    assert count == 2
    names = data[12:12 + size].decode().split("\n")
    rows = list(struct.iter_unpack("<iiI", data[12 + size:]))
    assert len(rows) == 2 and rows[0][0] == 4160000 and names[rows[0][2]] == "I-80"
