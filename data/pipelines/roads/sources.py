"""Where each state's official data comes from (checked in docs/research/03-map-roads.md, 2026-12-11).

To add a state's DOT surface layer: add an entry to SURFACE with the layer URL, a `where` filter, the field to read
and the mapping in classify.DOT_SURFACE.
"""
from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class LayerSource:
    url: str
    field: str
    label: str            # shown on the map card as the source
    where: str = "1=1"
    extra_fields: tuple[str, ...] = ()


SURFACE: dict[str, LayerSource] = {
    "ND": LayerSource("https://ndgishub.nd.gov/arcgis/rest/services/All_Transportation/MapServer/13", "SURFACE_TYPE",
                      "NDDOT county and city roads"),
    "SD": LayerSource("https://sdgis.sd.gov/dot/rest/services/TIM/Transportation_Roads/MapServer/2", "SURFACE_TYPE",
                      "SDDOT local roads"),
    "MN": LayerSource("https://webgis.dot.state.mn.us/65agsf1/rest/services/sdw_incdt/BASIC_PAVEMENT_TYPE/FeatureServer/0",
                      "BASIC_PAVEMENT_TYPE_DESC", "MnDOT pavement type"),
    "IA": LayerSource("https://gis.iowadot.gov/rams/rest/services/lrs/FeatureServer/29", "SURFACE_TYPE",
                      "Iowa DOT surface type", where="EFFECTIVE_END_DATE IS NULL"),
    "KS": LayerSource("https://kanplan.ksdot.gov/arcgis_web_adaptor/rest/services/Transportation/Road_Surface/MapServer/0",
                      "HPMSSurfaceType", "KDOT road surface"),
}

# Posted speed limits from official layers, in order of trust (first match wins).
SPEED: dict[str, list[LayerSource]] = {
    "NE": [
        LayerSource("https://giscat.ne.gov/enterprise/rest/services/Speed_Limits/MapServer/0", "SPD_LMT_Q",
                    "Nebraska DOT speed limits"),
        LayerSource("https://giscat.ne.gov/enterprise/rest/services/Street_Centerlines/MapServer/0", "SpeedLimit",
                    "Nebraska 911 street centerlines", where="SpeedLimit > 0"),
    ],
}

FRA_CROSSINGS = "https://data.transportation.gov/resource/m2f8-22s6.json"
RAIL_LINES = "https://services.arcgis.com/xOi1kZaI0eWDREZv/arcgis/rest/services/NTAD_North_American_Rail_Network_Lines/FeatureServer/0"
BRIDGES = "https://services.arcgis.com/xOi1kZaI0eWDREZv/arcgis/rest/services/NTAD_National_Bridge_Inventory/FeatureServer/0"
