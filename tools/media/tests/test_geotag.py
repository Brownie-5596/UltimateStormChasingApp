import csv
import subprocess
from argparse import Namespace

from PIL import Image

from chasemedia import external, geotag
from chasemedia.chase import parse_time
from conftest import _exiftool, needs_exiftool
from test_chase import GPX


def _photo(path, when, model="SLT-A57"):
    Image.new("RGB", (64, 48), (90, 90, 90)).save(path.with_suffix(".tif") if path.suffix.lower() == ".arw" else path)
    src = path.with_suffix(".tif") if path.suffix.lower() == ".arw" else path
    subprocess.run([_exiftool(), "-q", "-overwrite_original", f"-DateTimeOriginal={when}", f"-Model={model}", "-Make=SONY", str(src)], check=True)
    if src != path:
        src.rename(path)  # a TIFF-based stand-in for a Sony .ARW
    return path


@needs_exiftool
def test_geotag_arw_sidecar_and_jpeg(tmp_path, settings):
    (tmp_path / "chase.gpx").write_text(GPX)
    photos = tmp_path / "photos"
    photos.mkdir()
    # The a57 clock is 30 s fast and set to local (Chicago) time.
    _photo(photos / "DSC01234.ARW", "2025:05:20 18:05:30")  # true 23:05:00Z
    jpg = _photo(photos / "DSC01235.JPG", "2025:05:20 18:15:30")  # true 23:15:00Z
    lost = _photo(photos / "DSC01236.JPG", "2025:05:20 12:00:00")  # long before the chase
    settings["cameras"]["a57"]["offset_seconds"] = -30.0
    args = Namespace(inputs=[str(photos), str(tmp_path / "chase.gpx")], track=[], offset=None, dry_run=False,
                     overwrite=False, pick=False, open=False, out=None)
    assert geotag.main(args, settings) == 0

    side = photos / "DSC01234.xmp"
    assert side.is_file()
    data = {d["SourceFile"].rsplit("/", 1)[-1]: d for d in external.exiftool_json(
        [side, jpg, lost], ["GPSLatitude#", "GPSLongitude#"], settings)}
    assert abs(data["DSC01234.xmp"]["GPSLatitude"] - 41.05) < 1e-5
    assert abs(data["DSC01234.xmp"]["GPSLongitude"] + 96.10) < 1e-5
    assert abs(data["DSC01235.JPG"]["GPSLatitude"] - 41.15) < 1e-5
    assert abs(data["DSC01235.JPG"]["GPSLongitude"] + 96.30) < 1e-5
    assert "GPSLatitude" not in data["DSC01236.JPG"]
    rows = list(csv.DictReader(open(photos / "geotag_report.csv", encoding="utf-8-sig")))
    assert {r["photo"]: r["result"] for r in rows}["DSC01236.JPG"] == "not placed"

    # Running again leaves already-tagged photos alone...
    assert geotag.main(args, settings) == 0
    rows = list(csv.DictReader(open(photos / "geotag_report.csv", encoding="utf-8-sig")))
    assert {r["photo"]: r["result"] for r in rows}["DSC01234.ARW"] == "skipped (already has GPS)"
    # ...unless told to overwrite: then the existing sidecar is updated in place.
    args.overwrite = True
    settings["cameras"]["a57"]["offset_seconds"] = -630.0  # now 22:55Z: 5 min before the track, gets its first point
    assert geotag.main(args, settings) == 0
    lat = external.exiftool_json([side], ["GPSLatitude#"], settings)[0]["GPSLatitude"]
    assert abs(lat - 41.0) < 1e-5


def test_locate_without_exiftool(settings):
    from chasemedia.chase import Point, Track

    track = Track([Point(parse_time("2025-05-20T23:00:00Z"), 41.0, -96.0), Point(parse_time("2025-05-20T23:10:00Z"), 41.1, -96.2)])
    photos = [geotag.Photo(path=None, true_time=parse_time("2025-05-20T18:05:00-05:00"))]
    geotag.locate(photos, track, settings)
    assert abs(photos[0].position.lat - 41.05) < 1e-9
