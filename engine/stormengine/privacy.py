"""Takes private details out of a post before it's stored or sent: house numbers become a block, phone numbers,
email addresses and exact coordinates go, and names of private people are replaced. The link to the original post stays.

This is a best effort with word rules. It's careful the safe way round: a business's street number is blurred too.
"""
from __future__ import annotations

import re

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
_NAME = r"[A-Z][a-z]+(?:[-'][A-Z]?[a-z]+)?(?:\s+[A-Z]\.?)?(?:\s+[A-Z][a-z]+(?:[-'][A-Z]?[a-z]+)?){1,2}"
_NAME_AGE = re.compile(rf"\b{_NAME}(?=,?\s+(?:\(?\d{{1,2}}\)?,|\(\d{{1,2}}\)|age\s+\d|\d{{1,2}}[- ]years?[- ]old|\d{{1,2}},?\s+of\b))")
_NAMED = re.compile(rf"\b((?i:identified\s+(?:\w+\s+){{0,2}}as|driver,?|passenger,?|victim,?|(?:home|land|property)?\s*owner,?|resident,?|"
                    rf"farmer,?|(?:last\s+)?seen\s+(?:is|was)|missing\s+(?:person|man|woman|teen)\s*:?|photos?\s+(?:from|by|courtesy(?:\s+of)?)|"
                    rf"(?:pic|photo|video)\s*(?:credit)?\s*:|named)\s+){_NAME}\b")
# "John Smith was trapped", "rescued Mary Olson", "Tom Berg's barn": people something happened to, or whose place it is.
_HAPPENED = (r"(?:trapped|injured|hurt|killed|rescued|stranded|pinned|stuck|missing|dead|airlifted|flown|hospitalized|extricated|pronounced|"
             r"found|taken|transported|ejected|thrown|identified|arrested|unharmed|safe)")
_HAPPENED_TO = re.compile(rf"\b{_NAME}(?=,?\s+(?:(?:was|were|is|are|has\s+been|had\s+been|got|remains?)\s+(?:\w+\s+){{0,2}}?{_HAPPENED}|died|survived|suffered|"
                          rf"escaped|lost\s+(?:his|her|their))\b)")
_DID_TO = re.compile(rf"\b((?i:rescued|trapped|injured|killed|hurt|freed|extricated|helped|pulled|transported|airlifted|searching\s+for|looking\s+for)\s+){_NAME}\b")
_OWNS = re.compile(rf"\b{_NAME}['’]s?(?=\s+(?:\w+\s+)?(?:barns?|homes?|house|sheds?|farm(?:stead|yard)?|place|property|land|field|garage|trailer|roof|grain|"
                   rf"bins?|truck|pickup|car|vehicle|camper|semi|driveway|yard|cattle|cows|family|body)\b)")
_FAMILY = re.compile(r"\b(?:[Tt]he\s+)?([A-Z][a-z]+(?:[-'][A-Z][a-z]+)?)\s+family\b(?!\s+(?:[A-Z]|restaurant|fun|clinic|dentist|farms?|foods?))")
# Agencies, media and towns that a photo credit may name: those aren't private people.
_NOT_PERSON = re.compile(r"\b(?:County|City|Police|Sheriff|Fire|Rescue|Department|Dept|Office|Emergency|Management|Patrol|State|News|Weather|"
                         r"Service|Power|Electric|District|Scanner|Radio|University|Dakota|Nebraska|Iowa|Minnesota|Forks|Omaha|Fargo|TV|"
                         r"Department|School|Public|National|Highway|Interstate|Valley|Live|Herald|Falls|Rapids|Lake|River|Creek|Bridge|Road|Street|Avenue|Drive|"
                         r"North|South|East|West|Northern|Southern|Eastern|Western|Township|Village|Park|Center|Church|Hospital|Company|Farms|Island|"
                         r"Bluffs|Oaks|Grand|Fort|Saint|Mount|Red|Cross|Guard|Crews|Troopers?|Deputies|Officers?|Firefighters|The|This|That|These|All|Both|"
                         r"One|Two|Three|Several|Many|Multiple|Some|No|Our|Their|Drivers?|Motorists?|Travelers|Semi|Truck|Tornado|Storm|Snow|Blizzard|"
                         r"New|Des|Moines|Cedar|Council|Mason|Fergus|Thief|Detroit|Jefferson|Broken|Bow|Dodge|Nebraskans?|Dakotans?|Iowans?|Warning|Update|Breaking|Union|Pacific|Amtrak|Train|Boy|Girl|Kansas|Lincoln|Bismarck|Minot|Sioux|City|Rock|Hills|Springs)\b")


def _block(m: re.Match[str]) -> str:
    n = int(m.group(1))
    low = n // 100 * 100
    return f"the {low} block of{m.group(2)}" if low else f"near{m.group(2)}"


def _named(m: re.Match[str]) -> str:
    who = m.group(0)[len(m.group(1)):]
    return m.group(0) if _NOT_PERSON.search(who) else m.group(1) + "a person"


def _person(m: re.Match[str]) -> str:
    return m.group(0) if _NOT_PERSON.search(m.group(0)) else "a person"


def scrub(text: str) -> str:
    """The post with house numbers, phone numbers, email addresses and private names taken out."""
    if not text:
        return text
    # Links are left alone (an address-looking bit inside one must keep working).
    parts = re.split(r"(https?://\S+)", text)
    for i in range(0, len(parts), 2):
        t = parts[i]
        t = _COORDS.sub("(exact spot removed)", t)
        blurred = _ADDRESS.sub(_block, t)
        if blurred != t:
            blurred = re.sub(r"\b(?:the\s+)?the (\d+ block)", r"the \1", _UNIT.sub("", blurred))
        t = _EMAIL.sub("(email removed)", _PHONE7.sub("(number removed)", _PHONE.sub("(number removed)", blurred)))
        t = _HAPPENED_TO.sub(_person, t)
        t = _DID_TO.sub(_named, t)
        t = _OWNS.sub(lambda m: m.group(0) if _NOT_PERSON.search(m.group(0)) else "a person's", t)
        t = _FAMILY.sub(lambda m: m.group(0) if _NOT_PERSON.search(m.group(1)) else "a family", t)
        t = _NAMED.sub(_named, t)
        t = _NAME_AGE.sub(lambda m: m.group(0) if _NOT_PERSON.search(m.group(0)) else "a person", t)
        parts[i] = t
    return "".join(parts)
