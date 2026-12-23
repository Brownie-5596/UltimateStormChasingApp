import json

import pytest

from conftest import FIXTURES
from stormengine.extract import read, routes, same_route
from stormengine.privacy import scrub


@pytest.mark.parametrize("text,status,route", [
    ("I-29 is closed from Fargo to the Canadian border due to blowing snow", "closed", "I-29"),
    ("US Highway 2 closed between Devils Lake and Lakota", "closed", "US 2"),
    ("Semi fire closes Singing Hills exit on I-29 Southbound", "blocked", "I-29"),
    ("Several of the left lanes of northbound I-29 are blocked because of a crash Monday morning", "blocked", "I-29"),
    ("Water over the road on County Road 12 south of Tekamah", "water", "County Road 12"),
    ("Power lines down across Highway 30 near Blair, avoid the area", "lines", "Highway 30"),
    ("No travel advised in Grand Forks, Walsh and Nelson counties", "noTravel", None),
    ("I-29 Southbound, near Sloan reopens after grassfire", "reopened", "I-29"),
    ("The No Travel Advisory for Cass County has been lifted", "reopened", None),
    ("UPDATE: Highway 23 in McKenzie County is closed at mile marker 13 due to an explosion", "closed", "Highway 23"),
])
def test_roads(text, status, route):
    r = read(text).road
    assert r and r["status"] == status and r.get("route") == route


@pytest.mark.parametrize("text", [
    "County offices will be closed Thursday for Thanksgiving",
    "All Minot Public Schools will be closed today due to inclement weather",
    "The northbound ramp will be closed until early November for a bridge deck overlay project",
    "I-29 road work begins Monday with lane closures near Exit 141",
    "I-94 westbound near Medina was closed for several hours Saturday when heavy snow stopped a number of semis",
    "Roads are icy this morning, slow down",
    "The Waffle House index: Have any locations closed ahead of Isaias?",
])
def test_not_a_road_closure(text):
    assert read(text).road is None


def test_road_ends_and_reopening_words():
    r = read("I-80 is closed between Lincoln and Grand Island. It is expected to reopen by noon.").road
    assert (r["status"], r["from"], r["to"]) == ("closed", "Lincoln", "Grand Island")
    assert read("I-94 will not reopen until Sunday. The interstate remains closed.").road["status"] == "closed"


@pytest.mark.parametrize("text,kinds", [
    ("Howard County Emergency management confirms two homes destroyed by tornado near St. Libory, Nebraska", ["buildings"]),
    ("Trees and power lines down all over Tekamah after the storm", ["trees", "lines"]),
    ("Corn flattened by hail south of West Point", ["crops"]),
    ("A semi was blown over on Highway 81 in the high winds", ["vehicles"]),
    ("Strong winds leave damage in Lincoln overnight", ["other"]),
])
def test_damage(text, kinds):
    assert read(text).damage["kinds"] == kinds


@pytest.mark.parametrize("text", [
    "Fire causes $1.5 million in damage to storage facility near York",
    "Damaging winds up to 70 mph possible this evening, storm damage possible",
    "No damage reported after this morning's storm",
    "Seward bookstore turns the page on storm damage, reopens with renovations",
    "City of Lincoln advises residents on how to report storm damage",
    "Caught on camera: Suspects damage police cruisers during illegal street takeover",
])
def test_not_new_storm_damage(text):
    assert read(text).damage is None


def test_surveys_rescues_outages():
    assert read("NWS survey teams will head to Howard County on Monday").damage["survey"] == "planned"
    assert read("Preliminary damage survey: EF-2 tornado near St. Libory, peak winds 120 mph").damage["survey"] == "result"
    f = read("Water rescue in progress on Bell Creek. Please avoid the area.")
    assert f.topics == ["rescue"] and f.stay_clear
    assert read("About 1,200 customers are without power near Hastings").topics == ["outage"]
    assert read("Power has been restored to all customers in Hastings after the outage").topics == []


def test_routes():
    assert routes("I-80 and US-77, also N-31 and Nebraska Highway 92") == [
        ("I-80", "I80"), ("US 77", "US77"), ("NE 31", "NE31"), ("NE 92", "NE92")]
    assert same_route("HWY77", "US77") and same_route("HWY2", "HWY2")
    assert not same_route("US77", "NE77") and not same_route("CR2", "HWY2") and not same_route(None, None)


def test_private_details_are_removed():
    t = scrub("House fire at 1234 Maple Street, Apt 5. Homeowner Pat Q. Example said call 701-555-0123 or "
              "pat@example.com. https://example.com/p/1234-maple-street")
    assert "1234 Maple" not in t and "the 1200 block of Maple Street" in t and "Apt" not in t
    assert "Example said" not in t and "a person said" in t
    assert "555" not in t and "@example" not in t and t.endswith("https://example.com/p/1234-maple-street")
    assert "Jordan" not in scrub("The driver, Jordan Sample, 34, of Fargo was injured")
    keep = "Photo courtesy of Cass County Sheriff. I-29 at Exit 141, 72nd Street and Dodge, 3 miles north of Hillsboro"
    assert scrub(keep) == keep


def test_real_headlines_are_read_sensibly():
    posts = json.loads((FIXTURES / "real_posts_bluesky.json").read_text())["posts"]
    got = {p["uri"][-13:]: read(p["record"]["text"]) for p in posts}
    closed = got["3li7qqytbzg27"].road
    assert closed["status"] == "closed" and closed["route"] == "I-29" and (closed["from"], closed["to"]) == ("Sloan", "Onawa")
    assert got["3mjximvg6du2g"].road["status"] == "blocked" and got["3mjxmilo5k52n"].road["status"] == "reopened"
    assert all(got[k].damage["kinds"] == ["buildings"] for k in ("3mm3lu7mbse2h", "3mm5btjw3vb2h", "3mm5hep4utw2j"))
    assert got["3mm3sxdmkoz2y"].damage is None      # a tornado, but no damage named
