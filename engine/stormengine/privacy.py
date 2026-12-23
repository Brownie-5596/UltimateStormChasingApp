"""Takes private details out of a post before it's stored or sent: house numbers become a block, phone numbers and
email addresses go, and names of private people are replaced. The link to the original post stays.

This is a best effort with word rules. It's careful the safe way round: a business's street number is blurred too.
"""
from __future__ import annotations

import re

_STREET = (r"(?:Street|St|Avenue|Ave|Road|Rd|Drive|Dr|Lane|Ln|Court|Ct|Circle|Cir|Boulevard|Blvd|Place|Pl|Way|Terrace|Ter|"
           r"Trail|Trl|Parkway|Pkwy|Loop|Plaza|Highway|Hwy)")
_ADDRESS = re.compile(rf"(?<![\d\-$.,:/])(\d{{2,5}})(?:\s*-\s*\d{{2,5}})?((?:\s+(?:[NSEW]|NE|NW|SE|SW|North|South|East|West)\.?)?"
                      rf"\s+(?:\d{{1,3}}(?:st|nd|rd|th)|[A-Z][A-Za-z'.]+)(?:\s+[A-Z][A-Za-z'.]+){{0,2}}\s+{_STREET}\b\.?)")
_UNIT = re.compile(r",?\s*(?:Apt|Apartment|Unit|Suite|Ste|Lot)\.?\s*#?\s*\w{1,5}\b|,?\s#\s?\d{1,5}\b", re.I)
_PHONE = re.compile(r"(?<!\d)(?:\+?1[\s.\-]?)?\(?\d{3}\)?[\s.\-]\d{3}[\s.\-]\d{4}(?!\d)")
_EMAIL = re.compile(r"\b[\w.+\-]+@[\w\-]+\.[\w.\-]+\b")
_NAME = r"[A-Z][a-z]+(?:[-'][A-Z]?[a-z]+)?(?:\s+[A-Z]\.?)?(?:\s+[A-Z][a-z]+(?:[-'][A-Z]?[a-z]+)?){1,2}"
_NAME_AGE = re.compile(rf"\b{_NAME}(?=,?\s+(?:\(?\d{{1,2}}\)?,|\(\d{{1,2}}\)|age\s+\d|\d{{1,2}}[- ]years?[- ]old|\d{{1,2}},?\s+of\b))")
_NAMED = re.compile(rf"\b((?i:identified\s+(?:\w+\s+){{0,2}}as|driver,?|passenger,?|victim,?|(?:home|land|property)?\s*owner,?|resident,?|"
                    rf"farmer,?|(?:last\s+)?seen\s+(?:is|was)|missing\s+(?:person|man|woman|teen)\s*:?|photos?\s+(?:from|by|courtesy(?:\s+of)?)|"
                    rf"(?:pic|photo|video)\s*(?:credit)?\s*:|named)\s+){_NAME}\b")
# Agencies, media and towns that a photo credit may name: those aren't private people.
_NOT_PERSON = re.compile(r"\b(?:County|City|Police|Sheriff|Fire|Rescue|Department|Dept|Office|Emergency|Management|Patrol|State|News|Weather|"
                         r"Service|Power|Electric|District|Scanner|Radio|University|Dakota|Nebraska|Iowa|Minnesota|Forks|Omaha|Fargo|TV|"
                         r"Department|School|Public|National|Highway|Interstate|Valley|Live|Herald)\b")


def _block(m: re.Match[str]) -> str:
    n = int(m.group(1))
    low = n // 100 * 100
    return f"the {low} block of{m.group(2)}" if low else f"near{m.group(2)}"


def _named(m: re.Match[str]) -> str:
    who = m.group(0)[len(m.group(1)):]
    return m.group(0) if _NOT_PERSON.search(who) else m.group(1) + "a person"


def scrub(text: str) -> str:
    """The post with house numbers, phone numbers, email addresses and private names taken out."""
    if not text:
        return text
    # Links are left alone (an address-looking bit inside one must keep working).
    parts = re.split(r"(https?://\S+)", text)
    for i in range(0, len(parts), 2):
        t = parts[i]
        blurred = _ADDRESS.sub(_block, t)
        if blurred != t:
            blurred = re.sub(r"\b(?:the\s+)?the (\d+ block)", r"the \1", _UNIT.sub("", blurred))
        t = _EMAIL.sub("(email removed)", _PHONE.sub("(number removed)", blurred))
        t = _NAMED.sub(_named, t)
        t = _NAME_AGE.sub(lambda m: m.group(0) if _NOT_PERSON.search(m.group(0)) else "a person", t)
        parts[i] = t
    return "".join(parts)
