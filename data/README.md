# The data factory

Python pipelines that build the app's **offline map layers**: one [PMTiles](https://github.com/protomaps/PMTiles)
file per state (plus any small JSON side files a module needs), published to a GitHub release named
`layers-<module>` with a `manifest.json` the app's download manager (spec 01) reads.

```
data/
  build.py              the command line (build, manifest, publish)
  factory/              shared pieces: states, downloads, ArcGIS and Socrata clients, tippecanoe, manifest, release
  pipelines/<module>/   one folder per module; pipeline.py is the entry point
  tests/                tests of the shared pieces (each pipeline keeps its own tests in its folder)
```

The GitHub Actions workflow `.github/workflows/data-layers.yml` runs it:
- **By hand:** GitHub › Actions › *Data layers (offline map files)* › **Run workflow**, pick the pipeline (or `all`)
  and the states (`ND,NE`, or `all`).
- **Monthly** on `main`, every pipeline.
- **On a push** that changes `data/`: runs the tests and builds the pipelines whose folder changed. It publishes only
  on `main`, or when the commit message contains `[publish data]`; `[skip data]` skips the build.

Each state builds in its own job (GitHub's runners have 4 CPUs, 16 GB of memory and about 14 GB of disk), then one
job merges the manifests (states that weren't rebuilt are kept from the published manifest) and uploads the files,
manifest last.

## Running it yourself (PC, Linux or Google Cloud)

Needs Python 3.11+, [tippecanoe](https://github.com/felt/tippecanoe) 2.x and osmium-tool
(Ubuntu 24.04: `sudo apt-get install tippecanoe osmium-tool`; on Windows use WSL).

```bash
pip install -r data/requirements.txt
python data/build.py build roads --state ND --state NE      # → data/out/roads/
python data/build.py manifest roads --dir data/out/roads --merge-published
python data/build.py publish roads --dir data/out/roads     # needs `gh auth login` with write access
```

`--set osm=/path/north-dakota-latest.osm.pbf` uses an OpenStreetMap extract you already have. Downloads are cached in
`data/work/` (delete it to start fresh).

## Adding a pipeline

1. Make `data/pipelines/<module>/` with `__init__.py` and `pipeline.py`. The folder name is the release name
   (`layers-<module>`) and the app's download folder, so use the module id (`hazards`, `places`).
2. In `pipeline.py`:
   ```python
   from factory import tiles
   from factory.pipeline import BuildContext, GeoJSONLines, Output, point

   PACKAGE = "hazards"
   TITLE = "Hazards"

   def build(ctx: BuildContext) -> list[Output]:
       st = ctx.state                                  # code, name, fips, bbox, geofabrik_url
       with GeoJSONLines(ctx.tmp("spots.geojsonl")) as w:
           w.add(point(-97.03, 47.92), {"name": "Low-water crossing"}, minzoom=10)
       out = ctx.out / f"hazards-{st.key}.pmtiles"     # names: <module>-<state>.pmtiles
       h = tiles.build(out, [tiles.TileLayer("spots", ctx.tmp("spots.geojsonl"))],
                       tiles.TileOptions(min_zoom=5, max_zoom=14, attribution="…"))
       return [Output(out, f"{st.name} hazards", "vector", h.min_zoom, h.max_zoom, list(h.bounds))]
   ```
   Fetch sources with `factory.arcgis.features(url, where, fields, cache=ctx.cache("x.geojsonl"))`,
   `factory.socrata.rows(...)` or `factory.http.download(...)`. Never use Overpass (unreliable); use the Geofabrik
   extract (`st.geofabrik_url`) and osmium.
3. Side files must end in `.json` or `.geojson` (the app only keeps `.pmtiles`, `.json` and `.geojson`).
4. Tiles must be gzip-compressed or uncompressed (tippecanoe's default is gzip; `tiles.build` checks).
5. Put tests in `data/pipelines/<module>/tests/` (pytest; `cd data && python -m pytest`).
6. In the app, register a `LayerPackage(id: "<module>", …)` with `LayerDownloadCenter` and draw the files with
   `env.files(for: "<module>")` (see docs/ARCHITECTURE.md, "Map layers").

States are listed in `factory/states.py` (code, name, FIPS, box, Geofabrik name). The workflow builds `ND,NE` by
default (`DEFAULT_STATES` in the workflow).

## Licenses
OpenStreetMap data is © OpenStreetMap contributors under the ODbL: files built from it carry that attribution.
U.S. federal data (FRA, NBI, NTAD, Census) is public domain; state DOT layers are public data from each state.
