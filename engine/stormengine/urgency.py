"""Urgency ranking (same tiers as spec 04): 3 = life safety, 2 = damage and hazards, 1 = weather talk, 0 = other.

Keyword lists come from config.yaml ("urgency:"). A trailing * matches any ending ("injur*" → injured, injuries).
"No injuries" and "non-injury" don't count: a negation word just before a keyword cancels it.
"""
from __future__ import annotations

import re
from dataclasses import dataclass


def _pattern(phrase: str) -> re.Pattern[str]:
    stem = phrase.endswith("*")
    words = phrase.rstrip("*").strip().lower().split()
    body = r"[\s\-]+".join(re.escape(w) for w in words)
    return re.compile(rf"\b{body}" + (r"[a-z]*" if stem else r"(?:s|es)?\b"), re.IGNORECASE)


@dataclass
class UrgencyRules:
    tiers: list[tuple[int, list[tuple[str, re.Pattern[str]]]]]
    negations: set[str]

    @classmethod
    def from_config(cls, cfg: dict) -> "UrgencyRules":
        tiers = []
        for level, key in ((3, "top"), (2, "high"), (1, "weather")):
            phrases = [str(p) for p in cfg.get(key, []) if str(p).strip()]
            tiers.append((level, [(p.rstrip("*"), _pattern(p)) for p in phrases]))
        return cls(tiers=tiers, negations={str(n).lower() for n in cfg.get("negations", [])})

    def rank(self, text: str) -> tuple[int, list[str]]:
        """→ (urgency level, keywords that matched at that level)."""
        text = text or ""
        for level, patterns in self.tiers:
            hits: list[str] = []
            for label, pat in patterns:
                for m in pat.finditer(text):
                    if not self._negated(text, m.start()):
                        hits.append(label)
                        break
            if hits:
                hits = [h for h in hits if not any(h != o and h in o for o in hits)]
                return level, hits
        return 0, []

    def _negated(self, text: str, start: int) -> bool:
        before = text[max(0, start - 30):start].lower()
        before = re.split(r"[,.;:!?\n]", before)[-1]  # a negation doesn't reach past punctuation
        words = re.findall(r"[a-z]+", before)[-2:]
        if before.endswith("-") and words and words[-1] in self.negations:
            return True  # "non-injury"
        return any(w in self.negations for w in words)
