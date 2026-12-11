"""Tests for the who-to-call parsers (no network)."""
import build_whotocall as b

ND_PAGE = """<p>North Dakota Sheriff's Offices</p>
<p><b>Grand Forks County Sheriff's Office</b><br>Someone, Sheriff<br>PO Box 1<br>Grand Forks ND 58201<br>
Phone:  701-780-8280<br>Fax: 701-000-0000</p>
<p><b>Benson County Sheriff's  Office</b><br>Phone: (701) 473-5357</p>"""

NE_TEXT = """PSAP                            Last Name     First Name   Position      Address        City     State   Zip     Non-Emergency    Email Address
Antelope County                 Moore         Bob          Sheriff       1102 L Street  Neligh   NE      68756   402-887-4148     x@example.gov
Boyd-Holt Counties              Moses         Rachael      Director      PO Box 463     O'Neill  NE      68763   402-336-2850     x@example.gov
                                                                                                                 308-432-3025 or
Dawes County                    Johns         Jeff         Sheriff       451 Main       Chadron  NE      69337                    x@example.gov
City of Lincoln                 Marrow        Michon       Chief         575 S 10th     Lincoln  NE      68508   402-441-6000     x@example.gov
"""

NAMES = {"antelope": "31003", "boyd": "31015", "holt": "31089", "dawes": "31045", "lancaster": "31109"}


def test_nd_sheriffs():
    out = b.parse_nd_sheriffs(ND_PAGE)
    assert out["grandforks"]["phone"] == "701-780-8280"
    assert out["benson"]["phone"] == "701-473-5357"


def test_ne_psap_rows_and_counties():
    rows = b.parse_ne_psap(NE_TEXT)
    assert ("Antelope County", "402-887-4148") in rows
    assert ("Dawes County", "308-432-3025") in rows  # number on the wrapped line above
    by = b.ne_psap_by_county(rows, NAMES)
    assert by["31015"]["phone"] == by["31089"]["phone"] == "402-336-2850"
    # City center used for its county when the county has no PSAP row of its own.
    assert by["31109"]["phone"] == "402-441-6000"


def test_county_key():
    assert b.county_key("St. Louis County") == b.county_key("Saint Louis")
    assert b.county_key("Grand Forks County") == "grandforks"
