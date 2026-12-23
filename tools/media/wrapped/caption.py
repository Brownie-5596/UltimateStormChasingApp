"""The Instagram caption: plain facts from the chase, ready to edit."""

from __future__ import annotations

from .export import Season
from .slides import Facts, rating_text, survey_text
from .theme import clock, day, duration, number

MAX_CHARS = 2200
MAX_TAGS = 5  # Instagram's limit per post since December 2025


def _tags(wanted: list[str], extra: list[str] | None) -> str:
    out: list[str] = []
    for t in (extra or []) + wanted:
        t = "#" + "".join(ch for ch in t if ch.isalnum() or ch == "_")
        if len(t) > 1 and t.lower() not in (o.lower() for o in out):
            out.append(t)
    return " ".join(out[:MAX_TAGS])


def _fit(paragraphs: list[str], tags: str) -> str:
    body = "\n\n".join(p for p in paragraphs if p)
    room = MAX_CHARS - len(tags) - 2
    if len(body) > room:
        body = body[: room - 1].rstrip() + "…"
    return f"{body}\n\n{tags}\n"


_STATE_TAGS = {"ND": "ndwx", "SD": "sdwx", "NE": "newx", "MN": "mnwx", "IA": "iawx", "KS": "kswx", "MT": "mtwx", "WY": "wywx", "CO": "cowx",
               "OK": "okwx", "TX": "txwx", "MO": "mowx", "WI": "wiwx", "IL": "ilwx"}


def _count(n: int, one: str, many: str) -> str:
    return f"{n} {one if n == 1 else many}"


def for_chase(f: Facts, extra_tags: list[str] | None = None, usgs: bool = True) -> str:
    c = f.chase
    when = c.local(c.start)
    first = ("SAMPLE DATA, not a real chase.\n" if c.sample else "") + f"{c.title.removeprefix('SAMPLE: ')}, {day(when)}."
    facts = f"{c.miles:,.0f} miles and {number(c.hours, 1)} hours" + (f" across {', '.join(c.states)}" if c.states else "") + "."
    if c.inside:
        tor = sum(i.event == "Tornado Warning" for i in c.inside)
        facts += f" I was inside {_count(len(c.inside), 'warning', 'warnings')}" + (f" ({_count(tor, 'tornado warning', 'tornado warnings')})" if tor else "") \
            + f" for a total of {duration(c.warned_seconds)}."
    if c.tornadoes:
        facts += f" {_count(c.tornadoes, 'tornado', 'tornadoes')}."
    if f.approach:
        a = f.approach
        about = f"{number(a.miles, 1)} miles" if a.miles >= 0.1 else "under a tenth of a mile"
        facts += f" Closest I got to {'a reported tornado' if not a.surveyed else 'the tornado' if len(f.data.surveys) == 1 else 'a tornado'}: about {about}, at {clock(c.local(a.time))}."
    if c.hail:
        facts += f' Largest hail: {number(c.hail)}".'
    freed = sum(r.get("outcome") == "freed" for r in c.recoveries)
    if freed:
        facts += f" Pulled out {_count(freed, 'stuck driver', 'stuck drivers')}."
    surveys = "\n".join(f"NWS survey: {rating_text(s)}" + (f", {survey_text(s)}" if survey_text(s) else "") + "." for s in f.data.surveys)
    tags = [_STATE_TAGS[s] for s in c.states if s in _STATE_TAGS][:2]
    tags = (["blizzard", "winterstorm"] if c.winter else ["stormchasing", "tornado" if c.tornadoes or f.data.surveys else "supercell"]) + tags + ["weather"]
    return _fit([first, facts, surveys, "Warnings and surveys: National Weather Service." + (" Maps: USGS The National Map." if usgs else "")], _tags(tags, extra_tags))


def for_season(s: Season, extra_tags: list[str] | None = None, usgs: bool = True) -> str:
    t = s.totals
    first = ("SAMPLE DATA, not a real season.\n" if s.sample else "") + f"{s.year} chase season, wrapped."
    facts = f"{_count(int(t['chases']), 'chase', 'chases')}, {t['miles']:,.0f} miles, {t['hours']:,.0f} hours"
    facts += f", {_count(len(t['states']), 'state', 'states')}." if t.get("states") else "."
    if t.get("tornadoes"):
        facts += f" {_count(int(t['tornadoes']), 'tornado', 'tornadoes')}."
    if t.get("warningsInside"):
        facts += f" Inside {_count(int(t['warningsInside']), 'warning', 'warnings')} for {duration(t.get('warningMinutes', 0) * 60)}."
    if t.get("largestHailInches"):
        facts += f' Largest hail: {number(t["largestHailInches"])}".'
    freed = sum(r.get("outcome") == "freed" for c in s.chases for r in c.recoveries)
    if freed:
        facts += f" Pulled out {_count(freed, 'stuck driver', 'stuck drivers')}."
    return _fit([first, facts, "Maps: USGS The National Map." if usgs else ""], _tags(["stormchasing", "stormchaser", "wrapped", "weather", f"{s.year}season"], extra_tags))
