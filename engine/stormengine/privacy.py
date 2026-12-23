"""Takes private details out of a post before it's stored or sent: house numbers become a block, phone numbers,
email addresses and exact coordinates go, and names of private people are replaced. The link to the original post stays.

This is a best effort with word rules. It's careful the safe way round: a business's street number is blurred too,
and when it isn't clear whether words are a person's name, they go.
"""
from __future__ import annotations

import csv
import re
from pathlib import Path

_STREET = (r"(?:Street|St|Avenue|Ave|Road|Rd|Drive|Dr|Lane|Ln|Court|Ct|Circle|Cir|Boulevard|Blvd|Place|Pl|Way|Terrace|Ter|"
           r"Trail|Trl|Parkway|Pkwy|Loop|Plaza|Highway|Hwy)")
_ADDRESS = re.compile(rf"(?<![\d\-$.,:/])(\d{{2,5}})(?:\s*-\s*\d{{2,5}})?((?:\s+(?:[NSEW]|NE|NW|SE|SW|North|South|East|West)\.?)?"
                      rf"\s+(?:\d{{1,3}}(?:st|nd|rd|th)|[A-Z][A-Za-z'.]+)(?:\s+[A-Z][A-Za-z'.]+){{0,2}}\s+{_STREET}\b\.?)")
_UNIT = re.compile(r",?\s*(?:Apt|Apartment|Unit|Suite|Ste|Lot)\.?\s*#?\s*\w{1,5}\b|,?\s#\s?\d{1,5}\b", re.I)
_PHONE = re.compile(r"(?<![\d.\-])(?:\+?1[\s.\-]?)?\(?\d{3}\)?[\s.\-]*\d{3}[\s.\-]*\d{4}(?![\d.]*\d)")
# Seven digits: "555-0199". Two route or mile numbers never look like that.
_PHONE7 = re.compile(r"(?<![\d.\-/$])\d{3}[.\-]\d{4}(?![\d\-/])")
# "47.9123, -97.1234", "47.91N 97.12W": the exact spot. The place the engine works out is a town or a road.
_COORDS = re.compile(r"(?<![\d.])[-+]?\d{1,2}\.\d{3,}\s*°?\s*[NS]?\s*[,;/\s]\s*[-+]?\d{2,3}\.\d{3,}(?:\s*°)?(?:\s*[EW]\b)?|"
                     r"\b\d{1,2}°\s*\d{1,2}(?:\.\d+)?['′][^A-Za-z]{0,12}[NS]\W{1,3}\d{2,3}°\s*\d{1,2}(?:\.\d+)?['′][^A-Za-z]{0,12}[EW]\b")
_EMAIL = re.compile(r"\b[\w.+\-]+@[\w\-]+\.[\w.\-]+\b")
# Small words in a post written all in capitals: "INJURED NEAR LARIMORE" names nobody.
_SMALL = r"(?!(?:A|AN|AND|OR|AT|BY|FOR|FROM|IN|INTO|OF|OFF|ON|ONTO|OVER|TO|UP|DOWN|WITH|NEAR|NORTH|SOUTH|EAST|WEST|IS|ARE|WAS|WERE|HAS|HAVE|WHO|AFTER|AS|DUE|DURING|WHEN|WHILE)\b)"
_W = _SMALL + r"(?:[A-Z][a-z]+(?:[-'][A-Z]?[a-z]+)?|Mc[A-Z][a-z]+|[A-Z]{2,}(?:[-'][A-Z]+)?)"      # "Olson", "O'Neil", "OLSON"
_NAME = rf"{_W}(?:\s+[A-Z]\.?)?(?:\s+{_W}){{1,2}}"
_NAME_AGE = re.compile(rf"\b{_NAME}(?=,?\s+(?:\(?\d{{1,2}}\)?,|\(\d{{1,2}}\)|age\s+\d|\d{{1,2}}[- ]years?[- ]old|\d{{1,2}},?\s+of\b))")
_NAMED = re.compile(rf"\b((?i:identified\s+(?:\w+\s+){{0,2}}as|driver,?|passenger,?|victim,?|(?:home|land|property)?\s*owner,?|resident,?|"
                    rf"farmer,?|(?:last\s+)?seen\s+(?:is|was)|missing\s+(?:person|man|woman|teen)\s*:?|photos?\s+(?:from|by|courtesy(?:\s+of)?)|"
                    rf"(?:pic|photo|video)\s*(?:credit)?\s*:|named)\s+){_NAME}\b")
# "John Smith was trapped", "rescued Mary Olson", "Tom Berg's barn": people something happened to, or whose place it is.
_HAPPENED = (r"(?:trapped|injured|hurt|killed|rescued|stranded|pinned|stuck|missing|dead|airlifted|flown|hospitalized|extricated|pronounced|"
             r"found|taken|transported|ejected|thrown|identified|arrested|unharmed|safe)")
# "Sarah Jenkins and her two kids were", "Emily Carter, who died", "Mike Olson, 34, of Larimore, was"
_HAPPENED_TO = re.compile(rf"(?<!\b[Aa] )(?<!\b[Tt]he )\b{_NAME}(?=(?i:(?:\s*\([^)\n]{{1,20}}\))?(?:,?\s+(?:and|with)\s+(?:[\w']+\s+){{0,5}}?[\w']+)?(?:,[^.!?\n]{{1,40}},)?,?\s+(?:who\s+)?"
                          rf"(?:(?:was|were|is|are|has\s+been|had\s+been|got|remains?)\s+(?:\w+\s+){{0,2}}?{_HAPPENED}|died|survived|suffered|"
                          rf"escaped|passed\s+away|lost\s+(?:his|her|their))\b))")
_DID_TO = re.compile(rf"\b((?i:rescued|trapped|injured|killed|hurt|freed|extricated|helped|pulled|transported|airlifted|missing|stranded|stuck|dead|deceased|victims?|died|searching\s+for|looking\s+for|prayers\s+for|rip)\s*[:,\-]?\s+){_NAME}\b")
_OWNS = re.compile(rf"\b{_NAME}['’]s?(?=\s+(?:\w+\s+)?(?:barns?|homes?|house|sheds?|farm(?:stead|yard)?|place|property|land|field|garage|trailer|roof|grain|"
                   rf"bins?|truck|pickup|car|vehicle|camper|semi|driveway|yard|cattle|cows|family|body)\b)")
_FAMILY = re.compile(r"\b(?:[Tt]he\s+)?([A-Z][a-z]+(?:[-'][A-Z][a-z]+)?)\s+family\b(?!\s+(?:[A-Z]|restaurant|fun|clinic|dentist|farms?|foods?))")
_SURNAME_PLACE = re.compile(r"\b[Tt]he\s+([A-Z][a-z]+(?:[-'][A-Z][a-z]+)?)\s+(farm(?:stead|yard)?|ranch|residence|homestead|place|home|house|barn)\b")
# A name's last word, when it's an agency, a town, a road or a plain word instead: that isn't a private person.
_NOT_LAST = frozenset("""
county counties city police sheriff sheriffs fire rescue department dept office emergency management patrol state news weather
service power electric district scanner radio university dakota nebraska iowa minnesota kansas montana wyoming forks omaha fargo tv school
schools public national highway hwy interstate valley live herald falls rapids lake lakes river creek bridge road street avenue
drive lane north south east west northern southern eastern western township village park center church hospital company farms
island bluffs oaks grand cross guard crews crew troopers trooper deputies deputy officers officer firefighters firefighter
driver drivers motorist motorists travelers people persons residents families passengers occupants vehicles vehicle cars car
semi semis truck trucks tornado storm storms snow blizzard moines dodge bow nebraskans dakotans iowans warning update breaking
pacific amtrak train boy girl lincoln bismarck minot hills springs station airport junction town exit ramp prairie grove view
crossing point heights beach port bend plains mills chamberlain wahpeton platte stanton jamestown is was were are be been and or
the this that these all both one two three several many multiple some no our their closed stuck now please here there eastbound
westbound northbound southbound lanes lane roads us nd sd ne mn ia ks nws dot nddot nebraskadot deere blvd rd st ave dr trailer trailers suv van vans bus buses plow plows snowplow snowplows man woman men women child
children kids truckers trucker crash crashes rollover pickup tractor tractors cattle horses dog dogs house houses home homes building
buildings barn barns tree trees line lines pole poles wires water weather teams team family everyone someone chief
""".split())
_PLACE_FIRST = frozenset("""new old fort ft saint st mount mt grand devils thief des cedar broken sioux red rapid valley north south east west the this i us interstate highway hwy exit county""".split())
def _towns() -> frozenset[str]:
    """Towns here with more than one word: "Albert Lea" and "Glen Ullin" aren't people."""
    with open(Path(__file__).parent / "data" / "places.csv", encoding="utf-8") as f:
        return frozenset(r["name"].lower() for r in csv.DictReader(f)
                         if " " in r["name"] and r["state"] in ("ND", "SD", "NE", "MN", "IA", "KS"))


_TOWNS = _towns()
# Common first names: "Dale Peterson" is a person wherever it stands. Names that are mostly towns or counties here
# (Lincoln, Mitchell, Grant, Madison) aren't in it.
_FIRST = frozenset("""
aaron abby abigail adam adrian aidan al alan albert alex alexa alexander alexandra alexis alice alicia alison allen allison
alyssa amanda amber amy andrea andrew andy angel angela angie ann anna anne annie anthony april ariel arlene arnold arthur ashley
audrey austin ava barb barbara barry becky ben benjamin bernard beth betty beverly bill billy blake bob bobby bonnie brad bradley
brady brandi brandon brenda brent brett brian brianna brittany brooke bruce bryan bryce caitlin caleb cameron candace carl carla
carlos carol caroline carolyn carrie casey cassandra cassie catherine cathy chad charlene charles charlie chase chelsea cheryl
chris christian christina christine christopher christy cindy claire clarence claudia clayton cody colin colleen connie connor corey
cory courtney craig crystal curt curtis cynthia daisy dakota dale dan dana daniel danielle danny darla darlene darrell darren dave
david dawn dean deanna deb debbie deborah debra denise dennis derek destiny diana diane dillon don donald donna doris dorothy doug
douglas duane dustin dwight dylan earl ed eddie edward eileen elaine eleanor eli elijah elizabeth ella ellen elmer emily emma eric
erica erik erika erin ernest ethan eugene eva evan evelyn faith felicia frances francis frank fred gabriel gail gary gavin gene
george gerald gina glen glenn gloria gordon grace greg gregory gwen hailey haley hank hannah harold harry heather heidi helen henry
holly howard ian isaac isabella jack jackie jackson jacob jacqueline jade jake james jamie jan jane janet janice jared jasmine jason
jay jean jeanne jeff jeffrey jen jenna jennifer jenny jeremiah jeremy jerry jesse jessica jesus jill jim jimmy jo joan joann joanne
jodi jody joe joel joey john johnny jon jonathan jordan jose joseph josh joshua joy joyce juan judith judy julia julian julie june
justin kaitlyn karen karl kate katelyn katherine kathleen kathryn kathy katie kay kayla keith kelly kelsey ken kendra kenneth kenny
kent kerry kevin kim kimberly kirk kris kristen kristi kristin kristina kristy kurt kyle lance larry laura lauren laurie lawrence leah
lee leo leon leroy leslie levi linda lindsay lindsey lisa liz logan lois lori louis louise lucas lucy luis luke lynn madeline maggie
marc marcia marcus margaret maria marie marilyn marissa mark marsha martha martin marvin mary matt matthew maureen max megan melanie
melissa melvin michael michele michelle miguel mike mildred mindy miranda molly monica morgan nancy natalie natasha nate nathan
nathaniel neil nicholas nick nicole noah nora norma norman olivia oscar owen paige pam pamela pat patricia patrick patty paul paula
peggy penny pete peter phil philip phillip phyllis rachel ralph randall randy ray raymond rebecca reggie renee rhonda richard rick
ricky riley rita rob robert roberta robin rod rodney roger ron ronald ronnie rose roy russ russell ruth ryan sabrina sally sam
samantha samuel sandra sandy sara sarah savannah scott sean sebastian seth shane shannon shari sharon shaun shawn sheila shelby
shelly sherri sherry shirley sierra sophia sophie stacey stacy stan stanley stephanie stephen steve steven stuart sue summer susan
suzanne sydney tamara tammy tanner tanya tara taylor ted teresa terri terry theodore theresa tiffany tim timothy tina todd tom tommy
toni tony tonya tracey traci tracy travis trent trevor tricia troy tyler valerie vanessa vern vernon veronica vicki vickie victor
victoria vince vincent virginia walter wanda warren wayne wendy wesley whitney will william willie wyatt yolanda yvonne zach zachary
""".split()) - {"dakota", "virginia", "will", "june", "april", "faith", "joy", "summer", "chase", "angel"}
_ANY_NAME = re.compile(rf"\b({_W})(?:\s+[A-Z]\.?)?\s+({_W})(?:\s+(?:Jr|Sr|II|III)\b\.?)?")
_LATLON = re.compile(r"\b(?:lat|latitude|lon|long|lng|longitude)\b\W{0,4}[-+]?\d{1,3}(?:\.\d+)?\s*°?\s*[NSEW]?\W{0,4}(?:\s*(?:and\s+)?(?:lat|latitude|lon|long|lng|longitude)"
                     r"\b\W{0,4}[-+]?\d{1,3}(?:\.\d+)?\s*°?(?:\s*[NSEW]\b)?)", re.I)
_COORDS2 = re.compile(r"(?<![\d.])[-+]?\d{2}\.\d{2,}\s*°?\s*N?\s*[,;/\s]\s*(?:-\d{2,3}\.\d{2,}|\d{2,3}\.\d{2,}(?=\s*°?\s*W\b))(?:\s*°?\s*W\b)?")
_PLUS_CODE = re.compile(r"(?<![\w+])[23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,3}\b|///\w+\.\w+\.\w+")
_LINK = re.compile(r"((?:https?://|www\.|(?:maps|goo|waze|w3w|plus|what3words|maps\.app\.goo)\.(?=\w))\S+)", re.I)
_MAP_LINK = re.compile(r"^(?:https?://)?(?:www\.)?(?:maps\.|goo\.gl/maps|(?:\w+\.)?google\.[\w.]+/maps|(?:\w+\.)?waze\.com|w3w\.co|(?:\w+\.)?what3words\.com|plus\.codes|"
                       r"(?:\w+\.)?openstreetmap\.org|(?:\w+\.)?bing\.com/maps)|"
                       r"-?\d{1,3}\.\d{2,}(?:,|%2c|/|;|\+|&\w+=|!4d|_)+(?:%20)?-?\d{2,3}\.\d{2,}", re.I)


def _block(m: re.Match[str]) -> str:
    n = int(m.group(1))
    low = n // 100 * 100
    return f"the {low} block of{m.group(2)}" if low else f"near{m.group(2)}"


def _is_person(name: str) -> bool:
    """Not sure: yes."""
    words = [w.lower().strip(".") for w in name.split()]
    if not words or words[-1] in _NOT_LAST or " ".join(words) in _TOWNS:
        return False
    return not (len(words) == 2 and words[0] in _PLACE_FIRST)


def _person(m: re.Match[str]) -> str:
    return "a person" if _is_person(m.group(0)) else m.group(0)


def _named(m: re.Match[str]) -> str:
    return m.group(1) + "a person" if _is_person(m.group(0)[len(m.group(1)):]) else m.group(0)


def _first_name(m: re.Match[str]) -> str:
    if m.group(1).lower() not in _FIRST or m.group(2).lower() in _NOT_LAST:
        return m.group(0)
    return m.group(0) if m.group(0).lower() in _TOWNS else "a person"


def scrub(text: str) -> str:
    """The post with house numbers, phone numbers, email addresses, exact spots and private names taken out."""
    if not text:
        return text
    # Links are left alone (an address-looking bit inside one must keep working), but a link to a spot on a map goes.
    parts = _LINK.split(text)
    for i, t in enumerate(parts):
        if i % 2:
            parts[i] = "(map link removed)" if _MAP_LINK.search(t) else t
            continue
        for pat in (_LATLON, _COORDS, _COORDS2, _PLUS_CODE):
            t = pat.sub("(exact spot removed)", t)
        blurred = _ADDRESS.sub(_block, t)
        if blurred != t:
            blurred = re.sub(r"\b(?:the\s+)?the (\d+ block)", r"the \1", _UNIT.sub("", blurred))
        t = _EMAIL.sub("(email removed)", _PHONE7.sub("(number removed)", _PHONE.sub("(number removed)", blurred)))
        t = _OWNS.sub(lambda m: "a person's" if _is_person(re.sub(r"['’]s?$", "", m.group(0))) else m.group(0), t)
        t = _HAPPENED_TO.sub(_person, t)
        t = _DID_TO.sub(_named, t)
        t = _FAMILY.sub(lambda m: "a family" if _is_person("x " + m.group(1)) else m.group(0), t)
        t = _SURNAME_PLACE.sub(lambda m: f"a {m.group(2)}" if _is_person("x " + m.group(1)) else m.group(0), t)
        t = _NAMED.sub(_named, t)
        t = _NAME_AGE.sub(_person, t)
        t = _ANY_NAME.sub(_first_name, t)
        parts[i] = t
    return "".join(parts)
