from stormengine.geocode import GeoHint
from stormengine.models import Place


def test_offset_from_town(gaz):
    p = gaz.locate("Tree down 3 mi SW of Larimore, power lines down", GeoHint(states=["ND"]))
    assert p.precision == "offset"
    assert p.name == "3 mi SW of Larimore, ND"
    assert p.county == "Grand Forks" and p.county_fips == "38035"
    assert p.lat < 47.91 and p.lon < -97.627


def test_highway_number_is_not_a_distance(gaz):
    p = gaz.locate("Rollover on I-29 north of Grand Forks")
    assert p.precision == "town" and p.name == "Grand Forks, ND"


def test_state_written_next_to_the_name_wins(gaz):
    assert gaz.locate("Large hail in Fremont, NE").state == "NE"
    assert gaz.locate("Flooding in Fremont, IA").state == "IA"


def test_source_area_picks_between_same_named_places(gaz):
    nd = gaz.town("Grand Forks, ND")
    p = gaz.locate("Flooding reported in Cass County", GeoHint(center=(nd.lat, nd.lon)))
    assert p.name == "Cass County, ND" and p.precision == "county"
    om = gaz.town("Omaha, NE")
    p = gaz.locate("Flooding reported in Cass County", GeoHint(center=(om.lat, om.lon)))
    assert p.state in ("NE", "IA")


def test_everyday_words_need_context(gaz):
    assert gaz.locate("Winner had hail") is None
    assert gaz.locate("in Winner, SD hail").name == "Winner, SD"
    assert gaz.locate("Martin said the road is closed") is None
    assert gaz.locate("Hazardous Weather Outlook for Grand Forks").name == "Grand Forks, ND"


def test_all_caps_scanner_posts(gaz):
    p = gaz.locate("OMAHA SCANNER: CRASH AT 72ND AND DODGE")
    assert p.name == "Omaha, NE"
    assert gaz.locate("WHITEOUT ON HWY 2 NEAR LAKOTA", GeoHint(states=["ND"])).name == "Lakota, ND"


def test_saint_and_multiword_names(gaz):
    assert gaz.locate("Power out across St Cloud").name == "St. Cloud, MN"
    assert gaz.locate("Tornado 5 miles northwest of St. Paul").name == "5 mi NW of St. Paul, MN"
    assert gaz.locate("Storm Lake hail").name == "Storm Lake, IA"


def test_falls_back_to_the_source_area(gaz):
    area = Place(name="near Omaha, NE", lat=41.26, lon=-96.05, precision="area")
    assert gaz.locate("crash at 72nd and Dodge", GeoHint(area_place=area)) is area


def test_far_away_matches_are_dropped_when_the_area_is_known(gaz):
    gf = gaz.town("Grand Forks, ND")
    p = gaz.locate("trees down in Golden, CO", GeoHint(center=(gf.lat, gf.lon), radius_miles=60))
    assert p is None


def test_direct_lookups(gaz):
    assert gaz.town("Omaha, NE").county == "Douglas"
    assert gaz.town("Larimore ND").state == "ND"
    assert gaz.county("Douglas County, NE").fips == "31055"
    town, dist = gaz.nearest_town(47.91, -97.63)
    assert town.name == "Larimore" and dist < 2


def test_another_state_named_means_not_the_sources_own_area(gaz):
    from stormengine.models import Place
    from stormengine.geocode import GeoHint
    omaha = Place(name="near Douglas County, NE", lat=41.29, lon=-96.15, precision="area", state="NE")
    hint = GeoHint(states=["NE"], center=(41.29, -96.15), radius_miles=100, area_place=omaha)
    assert gaz.locate("The Iowa DOT closing 2 major portions of I-35 ahead of the coming blizzard", hint) is None
    assert gaz.locate("I-80 closed both ways, Nebraska and Iowa troopers say", hint) is omaha
    assert gaz.locate("I-80 closed both ways", hint) is omaha
