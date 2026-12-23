"""Reads a post for what matters on a chase: roads (closed, blocked, no travel, water, power lines, reopened),
storm damage, rescues and power outages. Plain word rules, no guessing: a post that says none of it gets nothing.

`read(text)` → Findings. "County offices closed", planned construction and "no damage reported" don't count.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

# ---- roads -------------------------------------------------------------------------------------------------

STATE_WORDS = {"nd": "ND", "sd": "SD", "ne": "NE", "neb": "NE", "nebr": "NE", "nebraska": "NE", "north dakota": "ND",
               "south dakota": "SD", "mn": "MN", "minnesota": "MN", "ia": "IA", "iowa": "IA", "ks": "KS", "kansas": "KS",
               "k": "KS", "n": "NE"}
_NUM = r"(\d{1,3}[A-Z]?)\b(?!\s*(?:st|nd|rd|th|mph|miles?|inch|am|pm|%|:\d)\b)"
ROUTES = [
    ("I", re.compile(r"\b(?:I|Interstate)[\s\-]*" + _NUM, re.I)),
    ("US", re.compile(r"\bU\.?\s?S\.?[\s\-]*(?:Highway|Hwy\.?|Route|Rte\.?)?[\s\-]*" + _NUM, re.I)),
    ("CR", re.compile(r"\b(?:County\s+(?:Road|Rd\.?|Highway|Hwy\.?)|Co\.?\s+(?:Rd\.?|Road|Hwy\.?)|CR|CSAH)[\s\-]*#?" + _NUM, re.I)),
    ("ST", re.compile(r"\b(North Dakota|South Dakota|Nebraska|Minnesota|Iowa|Kansas|Nebr?\.?|State)\s+(?:Highway|Hwy\.?|Route)[\s\-]*"
                      + _NUM, re.I)),
    ("SC", re.compile(r"\b(ND|SD|NE|MN|IA|KS)[\s\-]+(?:Highway\s+|Hwy\.?\s+)?" + _NUM)),
    ("SC", re.compile(r"\b(N|K)-" + _NUM)),
    ("HWY", re.compile(r"\b(?:Highway|Hwy\.?|Route|Rte\.?)[\s\-]*" + _NUM, re.I)),
]

# "Highway 29" is I-29 where that interstate runs and no other road here has the number. Anywhere else it stays "Highway 29".
INTERSTATES = {
    "29": ("ND", "SD", "IA"), "35": ("MN", "IA", "KS"), "70": ("KS",), "80": ("NE", "IA"), "90": ("SD", "MN"), "94": ("ND", "MN"),
    "129": ("NE", "IA"), "135": ("KS",), "229": ("SD",), "235": ("IA", "KS"), "335": ("KS",), "380": ("IA",), "435": ("KS",),
    "480": ("NE", "IA"), "494": ("MN",), "535": ("MN",), "635": ("KS",), "680": ("NE", "IA"), "694": ("MN",), "880": ("IA",)}

ROAD = (r"(?:(?:inter)?state\s+\d+|interstates?|i-?\s?\d+|u\.?s\.?[\s\-]*\d+|highways?|hwys?\.?|roads?|roadways?|streets?|avenues?|"
        r"bridges?|underpass|overpass|viaduct|exits?|ramps?|lanes?|intersection|county road|cr\s?\d+|"
        r"(?:nd|sd|ne|mn|ia|ks|n|k)-\d+|eastbound|westbound|northbound|southbound)")
_REOPEN = re.compile(
    r"\b((?<!grand )re-?open(?:ed|s|ing)?|opens?\s+(?:back\s+)?up|(?:now|back|fully)\s+open|open\s+(?:again|to\s+(?:all\s+)?traffic)|all\s+lanes\s+(?:are\s+)?open|"
    r"clos(?:ure|ures)\s+(?:has|have)\s+(?:been\s+)?(?:lifted|ended)|clos(?:ure|ures)\s+lifted|"
    r"no[\s-]travel\s+advis(?:ed|ory|ories)[^.!\n]{0,60}\b(?:lifted|removed|cancell?ed|expired|ended)|"
    r"(?:lifted|removed)\s+(?:the\s+)?no[\s-]travel)\b", re.I)
# Not open yet: "will not reopen tonight", "expected to reopen by noon", "closed until it reopens". The road is closed.
_LATER = re.compile(r"\b(?:will|\w+'ll|won'?t|expect(?:s|ed)?|should|could|may|might|hop(?:es?|ing)|plans?|aims?|to\s+be|anticipated|scheduled)\b[^.;!?\n]{0,60}$|"
                    r"\b(?:until|when|once|not|n'?t|cannot|yet\s+to)\b[^.,;!?\n]{0,40}$|\bto\s+(?:(?:be|fully|partially)\s+)*$|\bto\s+(?:get|have|bring)\b[^.;!?\n]{0,60}$", re.I)
_LATER_AFTER = re.compile(r"^\s*(?:[^.,;!?\n]{0,30}\s)?(?:soon|later|tomorrow|(?:by|around)\s+(?:about\s+)?(?:\d|noon|midnight|morning|evening)|"
                          r"(?:on\s+)?(?:(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:jan|feb|mar|apr|may|june?|july?|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d))", re.I)
# "on track for the reopening of I-64" says nothing about now; "NDDOT is reopening I-29" does.
_REOPENING = re.compile(r"\b(?:is|are|now|begun|started)\s+(?:\w+\s+)?$", re.I)
_BEFORE = re.compile(r"\bbefore\b[^.,;!?\n]{0,40}$", re.I)
_UNSURE = re.compile(r"\b(?:think|heard|hear|guess(?:ing)?|probably|maybe|perhaps|apparently|supposedly|hopefully|wish|rumou?r|looks\s+like|"
                     r"any(?:one|body)\s+know|not\s+sure)\b", re.I)
_OPEN_OTHER = re.compile(r"\b(?:shelters?|warming|cent(?:er|re)|stores?|offices?|schools?|library|museum|restaurants?|business(?:es)?(?!\s+(?:route|loop))|clinic|lobby|"
                         r"hotels?|motels?|diners?|caf[eé]s?|bars?|casinos?|theat(?:er|re)s?|pharmac(?:y|ies)|hospitals?|airports?|church(?:es)?|rest\s+areas?|parks?|campgrounds?|registration|applications?)\b", re.I)
# A post only counts as "reopened" when it says so in one of these ways...
_CLEAR = re.compile(
    r"\b(?:(?:has|have|is|are|now|been|fully|officially|completely)\s+)*re-?opened\b|\b(?:(?:is|are|now|fully|officially)\s+)*(?:back\s+open|open\s+again)\b|"
    r"\b(?:is|are)\s+(?:now|fully)\s+open\b|\bnow\s+(?:fully\s+)?open\b|\ball\s+lanes\s+(?:are\s+)?(?:now\s+)?open\b|"
    r"\bclosures?\s+(?:has\s+been|have\s+been|is|are|was|were)?\s*lifted\b|"
    r"\bno[\s-]travel\s+advis(?:ory|ories|ed)\s+(?:(?:for|in)\s+(?:(?!but|except|not|west|east|north|south)\w+\s+){1,5}?)?(?:(?:has|have|is|was|been)\s+)*(?:lifted|cancell?ed|expired|ended)\b|\blifted\s+(?:the\s+)?no[\s-]travel\s+advisor(?:y|ies)\b", re.I)
# ...and nothing else in it closes, denies, doubts, limits, dates or conditions that. Some real reopenings are missed this way, on purpose.
_SPOILED = re.compile(
    r"\?|\b(?:clos\w*|shut\w*|block\w*|barricad\w*|gates?|impassable|no[\s-]?go|"
    r"not|no|non|never|nope|nah|none|nobody|neither|nor|cannot|cant|\w+n't|without|wrong|false|fake|untrue|incorrect|rumou?rs?|hoax|kidding|jokes?|joking|lol|lmao|jk|sike|psych|"
    r"if|unless|until|till|once|when\w*|whether|before|should|would|could|will|\w+'ll|may|might|must|can|expect\w*|plan\w*|hop(?:e|es|ed|ing)|hopefully|aim\w*|try\w*|trying|"
    r"work(?:ing|s)?\s+(?:to|on)|to\s+(?:get|have|be)|soon|later|tonight|tomorrow|then|again|since|yet|"
    r"still|remain\w*|stay\w*|but|however|although|though|while|except\w*|only|just|other\s+than|past\s+that|beyond|"
    r"brief\w*|temporar\w*|minutes|hours?|part|partly|partial\w*|half|one|single|alternating|local|emergency|escort\w*|plows?|snowplows?|pilot|detour\w*|"
    r"had|was|were|yesterday|earlier|last|ago|delay\w*|cancel\w*|postpone\w*|push(?:ed|ing)|extend\w*|turn(?:ed|ing)?\s+(?:around|back)|stuck|strand\w*|another|"
    r"re-?opens?|re-?opening|sa(?:ys?|id|ying)|claim\w*|hear\w*|think\w*|guess\w*|maybe|perhaps|probably|apparently|supposedly|allegedly|reportedly|unconfirmed|unsure|"
    r"avoid|forget\s+it|advis\w+|threat\w*|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\b", re.I)
# Only one direction or a piece of it: that says nothing about the rest.
_ONE_WAY = re.compile(r"\b(?:east|west|north|south)bound\b|\b[NSEW]B\b|\b(?:one|1)[\s-]way\b|\b(?:stretch|section|portion|segment|ramps?|exits?)\b", re.I)
# Any talk of a road opening again.
_OPEN_TALK = re.compile(r"(?<!grand )(?<!Grand )\bre-?open\w*|\b(?:back|now|fully)\s+open\b|\bopen(?:ed|s)?\s+(?:back\s+)?(?:again|up)\b|\bopen\s+to\b|\bopen\s+my\b|"
                        r"\bclosures?\b[^.!?\n]{0,60}\blifted\b|\bto\s+(?:get|have)\b[^.!?\n]{0,40}\bopen\b", re.I)
# Said to be closed now, whatever else the post says about reopening.
_STILL = re.compile(r"\b(?:remain(?:s|ed|ing)?|stay(?:s|ed|ing)?|still|continues?\s+to\s+be|kept|keeping)\s+(?:\w+\s+){0,3}?"
                    r"(?:clos(?:ed|ures?)|shut(?:\s+down)?|blocked|impassable|in\s+(?:effect|place))\b|\bclosures?\s+(?:still\s+)?(?:remains?|continues?|is\s+still|are\s+still)\b|"
                    r"\b(?:re-?closed|closed\s+(?:back\s+down|again))\b|:\s*closed\b", re.I)
_CLOSED_NOW = re.compile(r"\b(?:is|are|now|currently|both|lanes)\s+(?:\w+\s+){0,2}?(?:closed|blocked|impassable|shut\s+down)\b|"
                         r"(?<!was )(?<!were )(?<!been )(?<!being )\bclosed\s+(?:from|between|at|near|north|south|east|west|in|through)\s+(?!\d)|"
                         r"\bno[\s-]travel\s+advis\w+\b[^.!?\n]{0,40}\b(?:for|in|across)\b", re.I)
_IS_CLOSED = re.compile(r"\b(?:is|are)\s+(?:now\s+|currently\s+)?(?:closed|impassable|shut\s+down)\b", re.I)
_PART_OPEN = re.compile(r"\bpart(?:ly|ially)\s+(?:re-?)?open|\b(?:one|1|single)\s+lane\b|\b(?:local|emergency)\s+traffic\b|\balternating\b", re.I)
# Not a closure at all: a denial, an "if", a "could be", an old memory, a question, a drill, a joke.
_FALSE = r"(?:false|not\s+(?:true|accurate|correct)|isn'?t\s+true|(?:a\s+)?false\s+alarm|untrue|incorrect|inaccurate|fake|a\s+hoax)"
_DENIED = re.compile(rf"\b(?:rumou?rs?|reports?|posts?|claims?|claiming|saying)\b[^.!?\n]{{0,140}}\b{_FALSE}\b|"
                     rf"\b{_FALSE}\s+(?:that|rumou?rs?|reports?|posts?|claims?|information)\b", re.I)
_NOT_CLOSED = re.compile(r"\b(?:not|never|isn'?t|aren'?t|wasn'?t|no\s+longer)\s+(?:\w+\s+){0,2}?(?:clos(?:ed|ing)|shut\s+down|blocked)\b", re.I)
_IF = re.compile(r"\b(?:if|unless|whether|in\s+case)\b(?!\s+(?:you|possible|at\s+all))[^.,;!?\n]{0,80}\b(?:clos\w+|shut\w*|blocked|re-?open\w*|open)\b", re.I)
_MAYBE = re.compile(r"\b(?:could|might|may|likely\s+to|considering)\s+(?:(?:also|soon|eventually|have\s+to|need\s+to|then)\s+)*(?:be\s+)?"
                    r"(?:clos(?:e|ed|ing|ures?)|shut(?:ting)?\s+down)\b(?!\s+for\s+(?:hours|days|several|some|a\s+while))|"
                    r"\b(?:possible|potential)\s+(?:\w+\s+)?closures?\b|\bclosures?\s+(?:are\s+|is\s+)?(?:possible|likely)\b", re.I)
_KEPT_OUT = re.compile(r"\bblock(?:ed|ing)\s+(?:\w+\s+){1,3}from\b", re.I)      # "officers blocked protesters from I-25"
_REMEMBER = re.compile(r"\b(?:remember(?:ing)?|recall)\b[^.!?\n]{0,30}\b(?:when|the\s+time|how)\b|\bback\s+(?:when|in\s+(?:19|20)\d\d)\b", re.I)
DRILL = re.compile(r"\b(?:this\s+is\s+(?:only\s+)?(?:a|an)\s+(?:\w+\s+)?(?:drill|test|exercise)|(?:training|emergency|full[- ]scale|tabletop|preparedness)\s+(?:\w+\s+)?"
                   r"(?:exercise|drill)|mock\s+(?:disaster|crash|emergency))\b", re.I)
_JOKE = re.compile(r"\bends?\s+in\s+[\"']?y\b|(?:\boh\s+(?:great|joy|look)\b|\bshocker\b|\bwhat\s+a\s+surprise\b)[^\n]*(?:\blol\b|\blmao\b|\bhaha|\s/s\b)", re.I)
_NO_TRAVEL = re.compile(r"\b(no\s+(?:unnecessary\s+)?travel(?:\s+(?:is\s+)?advis(?:ed|ory|ories))?|travel\s+(?:[^.;!?\n]{0,40}\s)?(?:not\s+(?:advised|recommended)|prohibited)|"
                        r"no[\s-]travel\s+advisor(?:y|ies))\b", re.I)
_CLOSED_WORD = r"(?:clos(?:ed|es|ure|ures|ing)|shut(?:\s*down)?(?!\s+(?:off|up|out))|impassable|not\s+passable|no[\s-]go|barricad\w+|gates?\s+(?:are\s+|went\s+|is\s+)?(?:down|dropped)|dropped\s+the\s+gates?)"
_CLOSED = [re.compile(rf"\b{ROAD}\b[^.!?\n]{{0,90}}?\b{_CLOSED_WORD}\b", re.I),
           re.compile(rf"\b{_CLOSED_WORD}\b[^.!?\n]{{0,60}}?\b{ROAD}\b", re.I)]
# Any word that says "closed", for posts where it isn't clear what it's about. Then the road counts as closed.
_SHUT = re.compile(r"\b(?:closed|closures?|shut(?:\s*down)?(?!\s+(?:off|up|out))|impassable|not\s+passable|no[\s-]go|barricad\w+|blocked|gates?\s+(?:are\s+|went\s+|is\s+)?(?:down|dropped)|dropp?(?:ed|ing)\s+the\s+gates?)\b", re.I)
_WAS_SHUT = re.compile(r"\b(?:was|were|been|being)\s+(?:\w+\s+)?(?:closed|shut|blocked|barricaded)\b|\bclosures?\s+(?:was|were)\b|"
                       r"\bclosed\s+(?:on\s+)?(?:(?:mon|tues|wednes|thurs|fri|satur|sun)day|yesterday|earlier|last\s+night)\b", re.I)
_BLOCKED = [re.compile(rf"\b{ROAD}\b[^.!?\n]{{0,80}}?\b(?:blocked|blocking)\b", re.I),
            re.compile(rf"\bblock(?:ed|ing)\b[^.!?\n]{{0,60}}?\b{ROAD}\b", re.I)]
_WATER = re.compile(r"\b(?:water|flood(?:ed|ing|waters?)?)\b[^.!?\n]{0,40}?\b(?:over|across|covering|on)\b[^.!?\n]{0,25}?\b"
                    + ROAD + r"\b|\b" + ROAD + r"\b[^.!?\n]{0,30}?\b(?:flooded|under\s+water|washed\s+out)\b", re.I)
_LINES_ROAD = re.compile(r"\b(?:power\s*)?(?:lines?|wires?|poles?)\b[^.!?\n]{0,45}?\b(?:across|over|on|in|blocking)\b"
                         r"[^.!?\n]{0,25}?\b" + ROAD + r"\b", re.I)
_LINES_POWER = re.compile(r"\b(?:power|utility|electric(?:al)?|live|downed)\s*(?:lines?|wires?|poles?)\b|\b(?:lines?|wires?|poles?)\s+down\b", re.I)
_PLANNED = re.compile(r"\b(construction|road\s*work|roadwork|resurfac|pav(?:e|ing)|chip\s*seal|maintenance|mainten|utility\s+work|"
                      r"parade|repairs?\s+(?:begin|start|will)|bridge\s+replacement|project|detour\s+begins|marathon|"
                      r"will\s+(?:be\s+)?clos(?:e|ed)|clos(?:es?|ures?|ing)\s+(?:starts?|begins?)|construction|crews\s+work|to\s+close\s+(?:on\s+)?(?:mon|tues|wednes|thurs|fri|satur|sun)day)\b", re.I)
# Only part of the road: lanes, a ramp or an exit.
_PARTLY = re.compile(r"\b(?:lanes?|ramps?|exits?|shoulders?)\b[^.!?\n]{0,40}?\bclos|\bclos(?:ed|es|ing|ure|ures)\b[^.!?\n]{0,30}?\b(?:lanes?|ramps?|exits?|"
                     r"shoulders?)\b|\bpart(?:ly|ially)\s+(?:closed|blocked)", re.I)
# Told afterwards: the road isn't closed any more.
_WAS_CLOSED = re.compile(r"\b(?:was|were|had\s+been)\s+closed\b[^.!?\n]{0,140}\bfor\s+(?:\w+\s+){0,3}(?:hours?|minutes?)|"
                         r"\b(?:was|were)\s+(?:briefly\s+)?closed\b[^.!?\n]{0,60}\bfor\s+(?:nearly|about|almost)|\bbrief(?:ly)?\b[^.!?\n]{0,40}\bclos|"
                         r"\bdespite\b[^.!?\n]{0,40}\bclosed\b|\bcited\s+for\b|\bclosed\s+(?:a\s+portion|part)\s+of\b|\bmonths?\s+ago\b", re.I)
_NOT_ROADS = re.compile(r"\b(?:offices?|schools?|courthouse|library|libraries|landfill|building|business(?:es)?|stores?|"
                        r"clinic|city\s+hall|classes|daycare|gym|lobby|banks?|restaurants?|church(?:es)?|rest\s+areas?|campgrounds?|zoo|museum)\b(?!\s+(?:road|rd|street|st|avenue|ave|drive|dr|lane)\b)[^.!?\n]{0,40}?\bclos",
                        re.I)
_NEGATED = re.compile(r"\b(?:no|not|isn'?t|aren'?t|without)\s+(?:\w+\s+){0,2}$", re.I)
_BETWEEN = [re.compile(r"(?:^|[.;:!?\n]\s*)([A-Z][\w' ]{1,40}?)\s+to\s+([A-Z][\w' ]{1,40}?):\s*(?:closed|CLOSED|Closed)\b"),
            re.compile(r"\bbetween\s+(.{2,40}?)\s+and\s+(.{2,40}?)(?=[.,;:!?\n(]|\s+(?:is|are|has|have|was|due|because|will|until|after|as|in\s+both|stays?|remains?|still|closed|reopen\w*)\b|$)", re.I),
            re.compile(r"\bfrom\s+(.{2,40}?)\s+(?:to|through)\s+(.{2,40}?)(?=[.,;:!?\n(]|\s+(?:is|are|has|have|was|due|because|will|until|after|as|in\s+both|stays?|remains?|still|closed|reopen\w*)\b|$)", re.I)]

# ---- damage ------------------------------------------------------------------------------------------------

_WX = re.compile(r"\b(storms?|tornado(?:es)?|twister|winds?|gusts?|hail|derecho|microburst|straight[- ]line|thunderstorms?|blizzard|"
                 r"ice\s+storm|severe\s+weather|funnel|snow\s+load|mph)\b", re.I)
_HIT = (r"(?:damag(?:e|ed|es|ing)|destroy(?:ed|s)?|demolish(?:ed)?|flatten(?:ed)?|leveled|collapsed?|ripped|torn|blown|"
        r"toppled|crushed|shattered|twisted|down(?:ed)?|gone|missing|snapped|uprooted|peeled|lost|broken|hit)")
_BUILD = (r"(?:homes?|houses?|barns?|sheds?|outbuildings?|buildings?|garages?|grain\s+bins?|bins?|silos?|roofs?|shingles|siding|"
          r"windows?|farmsteads?|farm|trailers?|mobile\s+homes?|machine\s+shed|church|school|hangars?|irrigation\s+pivots?|pivots?|"
          r"center\s+pivots?|elevator)")


def _pair(a: str, b: str, gap: int = 60) -> re.Pattern[str]:
    return re.compile(rf"\b{a}\b[^.!?\n]{{0,{gap}}}?\b{b}\b|\b{b}\b[^.!?\n]{{0,{gap}}}?\b{a}\b", re.I)


# (kind, pattern, needs a weather word in the post to count)
DAMAGE = [
    ("buildings", _pair(_BUILD, _HIT), True),
    ("trees", re.compile(r"\btree\s+damage\b|\b(?:trees?|limbs?|branches)\b[^.!?\n]{0,30}?\b(?:down(?:ed)?|uprooted|snapped|toppled|fell|fallen|blown)\b|"
                         r"\b(?:down(?:ed)?|uprooted|snapped|toppled|fallen)\s+(?:\w+\s+){0,2}(?:trees?|limbs?|branches)\b", re.I), False),
    ("lines", re.compile(r"\bdamag(?:e|es|ed)\s+(?:\w+\s+)?(?:power\s+|utility\s+)(?:lines?|poles?)\b|\b(?:power\s*|utility\s*|electric(?:al)?\s*)(?:lines?|poles?|wires?)\b[^.!?\n]{0,40}?\b(?:down(?:ed)?|snapped|"
                         r"broken|fallen|across|toppled|arcing)\b|\b(?:down(?:ed)?|snapped|broken|fallen)\s+(?:\w+\s+){0,2}"
                         r"(?:power\s*|utility\s*)?(?:lines?|poles?|wires?)\b|\b(?:lines?|wires?|poles?)\s+down\b", re.I), False),
    ("crops", _pair(r"(?:crops?|corn|soybeans?|beans|wheat|beets?|fields?)", r"(?:damag\w*|destroy\w*|flatten\w*|shredded|stripped|wiped\s+out|totaled)"), False),
    ("vehicles", re.compile(r"\b(?:semis?|semi[- ]trucks?|campers?|rvs?|trucks?|trains?|rail\s*cars?|vehicles?|cars?)\b[^.!?\n]{0,30}?\b"
                            r"(?:blown\s+(?:over|off)|flipped\s+by|tipped\s+by|overturned\s+by|windshields?|tossed)\b|"
                            r"\b(?:broken|shattered|smashed)\s+(?:\w+\s+)?windshields?\b", re.I), False),
    ("injuries", re.compile(r"\b(?:injur(?:ed|ies|y)|fatalit(?:y|ies)|killed|hospitalized)\b", re.I), True),
]
_STORM_DID = re.compile(r"\b(?:storms?|tornado(?:es)?|winds?|severe\s+weather|hail|derecho|microburst)\b[^.!?\n]{0,40}?\b(?:caus(?:es?|ed|ing)|leav(?:es?|ing)|"
                        r"left|did|brought)\b[^.!?\n]{0,30}?\bdamage\b|\b(?:storms?|tornado(?:es)?|winds?|hail)\s+(?:heavily\s+)?damag(?:es|ed)\b", re.I)
# Stories told later (relief, rebuilding, visits, how-to): true, but not new damage to go and look at.
_FOLLOW_UP = re.compile(
    r"\blast\s+(?:week|month|year|summer|spring|fall|winter|mon|tues|wednes|thurs|fri|satur|sun)|\b(?:weeks|months|years)\s+(?:ago|after|later)\b|"
    r"\bsince\s+(?:january|february|march|april|may|june|july|august|september|october|november|december)\b|\bearl(?:y|ier)\s+(?:last|this)\s+month\b|"
    r"\b(?:grants?|donat\w+|fundrais\w+|relief|volunteers?|insurance|fema|disaster\s+declaration|recovery|rebuil\w+|renovat\w+|documentary|special|"
    r"anniversary|credits?|survivors?|how\s+to\s+report|tours?|visit(?:s|ed)|governor|senators?|relocat\w+|cancel\w*|grateful|helped\s+rescue|"
    r"lived\s+here|clean(?:ed|ing)?[\s-]?up|warns?\s+of)\b", re.I)
_NO_DAMAGE = re.compile(r"\bno\s+(?:\w+\s+){0,3}(?:damage|injuries)\b|\bwithout\s+(?:any\s+)?(?:damage|injur)", re.I)
_NOT_STORM = re.compile(r"\b(?:structure\s+fire|house\s+fire|garage\s+fire|grass\s+fire|crash|collision|rollover|hit[- ]and[- ]run|"
                        r"vandal|criminal|burglary|theft|suspect|arrest|dui|gunshots?|shooting|stolen)\b", re.I)
_FORECAST = re.compile(r"\b(?:(?:storm|wind)?\s*damage|hail|winds?|gusts?|tornado(?:es)?)\b[^.!?\n]{0,25}\b(?:possible|likely|expected|can|could|may|threat|"
                       r"potential)\b|\b(?:expect|threats?|capable\s+of|possibility\s+of|risk\s+of)\b", re.I)
SURVEY_PLANNED = re.compile(r"\b(?:survey\s+(?:team|crew)s?|storm\s+survey|damage\s+survey|survey(?:ing)?\s+(?:the\s+)?(?:storm\s+)?damage)\b", re.I)
SURVEY_RESULT = re.compile(r"\bEF[- ]?[0-5U]\b|\brated\s+(?:an?\s+)?EF|\bpreliminary\s+(?:rating|damage\s+survey)|survey\s+(?:results?|found|"
                           r"confirm(?:s|ed))|damage\s+survey\s+(?:information|results?|summary)|estimated\s+peak\s+winds?", re.I)

# ---- rescues, outages --------------------------------------------------------------------------------------

_RESCUE = re.compile(r"\b(?:water\s+rescue|rescue\s+(?:crews?|teams?|operation|underway|in\s+progress)|search\s+and\s+rescue|swift\s*water|"
                     r"(?:people|person|persons?|motorists?|drivers?|occupants?|residents?|travelers?|family|families|someone|victims?|one|two|"
                     r"three|four|several|multiple)\s+(?:\w+\s+){0,2}(?:trapped|stranded|pinned)|trapped\s+(?:in|inside|under)|"
                     r"stranded\s+(?:motorists?|drivers?|vehicles?|travelers?|travellers?)|extricat\w+)\b", re.I)
_RESCUE_OVER = re.compile(r"\b(?:rescued\s+safely|has\s+been\s+(?:rescued|located)|have\s+been\s+(?:rescued|located)|were\s+rescued|was\s+rescued|"
                          r"search\s+(?:has\s+)?(?:ended|concluded)|all\s+(?:accounted\s+for|safe))\b", re.I)
_OUTAGE = re.compile(r"\b(?:power|electric(?:al|ity)?)\s+(?:is\s+)?(?:outages?|out\b|off\b)|\boutages?\b|\b(?:customers?|homes?|people|residents)\s+"
                     r"(?:are\s+|is\s+)?without\s+(?:power|electricity)|\bwithout\s+power\b|\blost\s+power\b", re.I)
_OUTAGE_OVER = re.compile(r"\b(?:power\s+(?:has\s+been\s+|is\s+(?:now\s+)?(?:back|fully\s+)?\s*|was\s+)?restored|power\s+is\s+back|"
                          r"outage\s+(?:is\s+)?(?:over|resolved)|all\s+customers\s+(?:have\s+been\s+)?restored)\b", re.I)
_OUTAGE_NOT = re.compile(r"\b(?:planned|scheduled)\s+(?:power\s+)?outage|\b(?:phone|internet|911|website|water)\s+outage", re.I)
_STAY_CLEAR = re.compile(r"\b(?:avoid\s+the\s+area|stay\s+(?:out|away|clear)|keep\s+(?:out|away|clear)|area\s+is\s+closed|evacuat\w+|"
                         r"seek\s+(?:an\s+)?alternate\s+route|gas\s+leak|perimeter)\b", re.I)


@dataclass
class Findings:
    topics: list[str] = field(default_factory=list)          # road, damage, rescue, outage
    road: dict[str, Any] | None = None                        # status, route, routeKey, from, to
    damage: dict[str, Any] | None = None                      # kinds, survey
    stay_clear: bool = False
    where: str | None = None                                  # the words about the part that's still closed


def routes(text: str, state: str | None = None, sure: bool = True) -> list[tuple[str, str]]:
    """Every highway named, in order: [("US 2", "US2"), ("I-29", "I29")]."""
    found: list[tuple[int, int, str, str]] = []
    for kind, pat in ROUTES:
        for m in pat.finditer(text or ""):
            if any(m.start() < e and s < m.end() for s, e, _, _ in found):
                continue
            num = m.group(m.lastindex or 1).upper()
            if kind == "I":
                name, key = f"I-{num}", f"I{num}"
            elif kind == "US":
                name, key = f"US {num}", f"US{num}"
            elif kind == "CR":
                name, key = f"County Road {num}", f"CR{num}"
            elif kind in ("ST", "SC"):
                word = m.group(1).lower().rstrip(".")
                st = STATE_WORDS.get(word) or (state or "")
                name, key = (f"{st} {num}", f"{st}{num}") if st else (f"Highway {num}", f"HWY{num}")
            elif sure and state in INTERSTATES.get(num, ()):
                name, key = f"I-{num}", f"I{num}"
            else:
                name, key = f"Highway {num}", f"HWY{num}"
            found.append((m.start(), m.end(), name, key))
    out: list[tuple[str, str]] = []
    for _, _, name, key in sorted(found):
        if key not in [k for _, k in out]:
            out.append((name, key))
    return out


def same_route(a: str | None, b: str | None) -> bool:
    """"HWY2" (the post only said "Highway 2") matches US2 or ND2; county roads only match county roads."""
    if not a or not b:
        return False
    if a == b:
        return True
    na, nb = re.sub(r"^[A-Z]+", "", a), re.sub(r"^[A-Z]+", "", b)
    if na != nb:
        return False
    return "HWY" in (a[:3], b[:3]) and not a.startswith("CR") and not b.startswith("CR")


def _clean_end(t: str) -> str:
    t = re.sub(r"\s+", " ", t).strip(" .,-")
    return re.sub(r"^(?:the\s+|just\s+)?(?:junction\s+(?:of|with)\s+)?", "", t, flags=re.I)[:40]


def _any(pats: list[re.Pattern[str]], text: str) -> re.Match[str] | None:
    return next((m for p in pats for m in [p.search(text)] if m), None)


def _parts(text: str) -> list[str]:
    """Sentences, cut again where a post turns: "reopened to Lincoln, but remains closed to the west"."""
    return [p for p in re.split(r"(?<=[.!?;])\s+|\n+|,?\s+(?:but|while|however|although)\s+", text, flags=re.I) if p.strip()]


def _real(text: str) -> str:
    """The post without questions, denials, "if"s, "could be"s and memories: only what's said to be so now."""
    keep = [s for s in re.split(r"(?<=[.!?])\s+|\n+", text)
            if not (s.rstrip().endswith("?") or _DENIED.search(s) or _REMEMBER.search(s))]
    out = "\n".join(keep)
    for pat in (_NOT_CLOSED, _IF, _MAYBE, _KEPT_OUT):
        out = pat.sub(" ", out)
    return out


def _openings(body: str) -> tuple[bool, bool]:
    """(open again now, only expected to reopen later)."""
    now = later = False
    for part in _parts(body):
        for m in _REOPEN.finditer(part):
            before = part[:m.start()]
            if _OPEN_OTHER.search(before):
                continue
            if _BEFORE.search(before):      # "before it reopens": not yet. "closed for hours before reopening": told afterwards
                later = later or m.group(0).lower().split()[0].endswith("opens")
                continue
            if m.group(0).lower().endswith("opening") and not _REOPENING.search(before):
                continue
            if _LATER.search(before) or (_LATER_AFTER.search(part[m.end():]) and re.search(r"open(?:s|ing)?$", m.group(0), re.I)):
                later = True
            elif not _UNSURE.search(part):
                now = True
    return now, later


def _road(text: str, state: str | None, sure: bool = True) -> dict[str, Any] | None:
    """When a post says both, closed wins. "reopened" needs a plain "has reopened" and nothing else in the post that
    closes, denies, doubts, limits or dates it; anything less clear about a road opening again counts as closed."""
    if _JOKE.search(text):
        return None
    body = _real(_NOT_ROADS.sub(" ", text))
    said = _NOT_ROADS.sub(" ", "\n".join(s for s in re.split(r"(?<=[.!?])\s+|\n+", text) if not s.rstrip().endswith("?")))
    has_road = bool(re.search(rf"\b{ROAD}\b", said, re.I) or routes(text, state, sure))
    about_travel = bool(_NO_TRAVEL.search(body))
    now, later = _openings(body) if has_road or about_travel else (False, False)
    talk = has_road and any(not _OPEN_OTHER.search(p) for p in _parts(said) if _OPEN_TALK.search(p))
    clear = bool(_CLEAR.search(text)) and not _SPOILED.search(_CLEAR.sub(" ", text.replace("’", "'")))
    still = _STILL.search(body) if has_road or about_travel else None
    status, partly, where = None, False, body
    if now:
        rest = [p for p in _parts(body) if _STILL.search(p) or _IS_CLOSED.search(p) or not _REOPEN.search(p) and (
            _CLOSED_NOW.search(p) or _NO_TRAVEL.search(p) or _SHUT.search(_WAS_SHUT.sub(" ", p)))]
        if rest:
            where, partly = " . ".join(rest), True
            status = "noTravel" if about_travel and not re.search(_CLOSED_WORD, where, re.I) else "closed"
        elif _PART_OPEN.search(body):
            status, partly = "blocked", True
        elif clear and _ONE_WAY.search(text):
            return None      # the road isn't open, and nothing says it's closed
        else:
            status = "reopened" if clear else "closed"
            later = later or not clear
    elif (still or later or talk) and has_road:
        later = True
        status = "blocked" if still and "block" in still.group(0).lower() else "closed"
    elif about_travel:
        status = "noTravel"
        if m := _any(_CLOSED, body):
            status = "closed" if not _NEGATED.search(body[:m.start()]) and routes(body, state, sure) else status
    elif _any(_CLOSED, body):
        status = "closed"
    elif _LINES_ROAD.search(body) and _LINES_POWER.search(body):
        status = "lines"
    elif _any(_BLOCKED, body):
        status = "blocked"
    elif _WATER.search(body):
        status = "water"
    if status is None and routes(text, state, sure) and _SHUT.search(_WAS_SHUT.sub(" ", body)):
        status = "closed"      # "I-29 reopened? Nope. Still shut": the road and the word are in different sentences
    if status is None:
        return None
    if status in ("closed", "blocked") and not (still or later or partly) and _WAS_CLOSED.search(body):
        return None
    if status == "closed" and _PARTLY.search(where) and not re.search(
            r"\b(?:both|all)\s+(?:\w+\s+)?(?:lanes|directions)\b|\b(?:north|south|east|west)bound\s+lanes\b", where, re.I):
        status = "blocked"
    if status in ("closed", "blocked") and _PLANNED.search(body) and not _WX.search(body):
        return None  # roadwork, parades: not a storm hazard (511 lists them)
    out: dict[str, Any] = {"status": status}
    if partly:
        out["partly"] = True
        out["_where"] = where
    named = routes(where, state, sure) or routes(body, state, sure) or routes(text, state, sure)
    if named:
        out["route"], out["routeKey"] = named[0]
        if len(named) > 1:
            out["alsoRoutes"] = [n for n, _ in named[1:4]]
    for pat in _BETWEEN:
        if m := pat.search(where):
            out["from"], out["to"] = _clean_end(m.group(1)), _clean_end(m.group(2))
            break
    return out


def _damage(text: str) -> dict[str, Any] | None:
    result = bool(SURVEY_RESULT.search(text))
    planned = bool(SURVEY_PLANNED.search(text)) and not result
    wx = bool(_WX.search(text))
    if not (result or planned):
        if _NOT_STORM.search(text) and not re.search(r"\b(?:tornado|storm\s+damage|wind\s+damage|hail)\b", text, re.I):
            return None
    body = _NO_DAMAGE.sub(" ", text)
    forecast = bool(_FORECAST.search(body)) and not re.search(r"\b(?:report(?:s|ed)?|confirmed|we\s+have|crews|damaged|destroyed)\b", body, re.I)
    kinds = [k for k, pat, needs_wx in DAMAGE if pat.search(body) and (wx or not needs_wx)] if not forecast else []
    if kinds == ["injuries"] and not re.search(r"\b(?:tornado|storm|wind|hail)\b", body, re.I):
        kinds = []
    if not kinds and not forecast and (re.search(r"\b(?:storm|wind|tornado|hail)\s+damage\b", body, re.I) or _STORM_DID.search(body)):
        kinds = ["other"]
    if not (result or planned) and _FOLLOW_UP.search(body):
        return None
    if not kinds and not (result or planned):
        return None
    out: dict[str, Any] = {"kinds": kinds}
    if result or planned:
        out["survey"] = "result" if result else "planned"
    return out


_NUMBER_WORDS = {w: str(i) for i, w in enumerate("one two three four five six seven eight nine ten eleven twelve".split(), 1)}


def plain(text: str) -> str:
    """For reading only (the post is shown as written): "1-94" is I-94, "Two miles north" is 2 miles north, and
    two places go by their names on the map."""
    text = (text or "").replace("\u2019", "'").replace("\u2018", "'")      # "it\u2019ll", "won\u2019t"
    text = re.sub(r"(?<![\d\-/.])1-(29|35|70|80|90|94|129|135|229|235|335|380|435|470|480|494|635|680|694)(?![\d\-/])", r"I-\1", text)
    text = re.sub(r"\bFargo\s*[-/\u2013]\s*Moorhead\b", "Fargo, ND", text)
    text = re.sub(r"\bLincoln,\s+(?:Kansas|KS)\b", "Lincoln Center, KS", text)      # its name on the map
    return re.sub(rf"\b({'|'.join(_NUMBER_WORDS)})(?=\s+(?:and\s+a\s+half\s+)?miles?\b)",
                  lambda m: _NUMBER_WORDS[m.group(1).lower()], text, flags=re.I)


def read(text: str, state: str | None = None, sure: bool = True) -> Findings:
    """`sure` False: the state is only the source's own area, so "Highway 29" isn't taken for the interstate there."""
    text = re.sub(r"https?://\S+", " ", plain(text))
    if DRILL.search(text):
        return Findings()
    text = re.sub(r"\b([apAP])\.\s?[mM]\.(?=\s+[A-Z]|\s*$)", r"\1m.", text)
    text = re.sub(r"\b([ap])\.\s?m\.", r"\1m", text, flags=re.I)
    text = re.sub(r"\b(St|Ft|Mt|Hwy|Rd|Ave|Co|Jct|No|approx|Dr|Sgt|Lt|Jan|Feb|Mar|Apr|Aug|Sept?|Oct|Nov|Dec)\.(?=\s)", r"\1", text)   # so a sentence isn't cut there
    f = Findings()
    f.road = _road(text, state, sure)
    f.damage = _damage(text)
    if f.road:
        f.where = f.road.pop("_where", None)
        f.topics.append("road")
    if f.damage:
        f.topics.append("damage")
    rescue_over = bool(_RESCUE_OVER.search(text))
    if _RESCUE.search(text):
        f.topics.append("rescue")
    if _OUTAGE.search(text) and not _OUTAGE_NOT.search(text):
        f.topics.append("outage")
        if _OUTAGE_OVER.search(text):
            f.topics.remove("outage")
    if f.road and f.road["status"] == "reopened":
        return f
    f.stay_clear = ("rescue" in f.topics and not rescue_over) or bool(f.topics and _STAY_CLEAR.search(text))
    return f
