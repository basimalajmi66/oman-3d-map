"""Rules from texts that do not say "buy" / "sell" in a rule sentence (UATA and UATA Lite, all three stages).

1. A sentence names a condition but no action, or an action without "if / when":
   * the side comes from the condition itself: oversold → buy, overbought → sell; an oscillator "below" its level
     or a close below a lower band → buy, "above" → sell; otherwise direction words: up / above / green / صاعد / فوق → buy,
     down / below / red / هابط / تحت → sell; a trend, support or resistance, or a chart pattern gives its own side;
   * a sentence that states buy / sell without "if / when" ("Buy: RSI oversold") keeps its stated action.
2. (Videos: the on-screen text is read too — that is the readers' job; it arrives here as text.)
3. A picture or text with indicator names only ("RSI 14", "Alligator 13, 8, 5"): a buy rule and a sell rule are
   PROPOSED from the indicators' usual reading.

Every rule made here is marked ``inferred`` in its location, is only a candidate, and is never used before the user
approves it. Twin of app/lib/engine/strategy/infer_rules.dart (checked by the parity test).
"""

from __future__ import annotations

import re

from uata.knowledge.rules import ACTIONS, CHART_PATTERN_SIDE, SENTENCE_SPLIT, TF_RE, CandidateRule, extract_rules
from uata.knowledge.textnorm import concepts, normalize
from uata.strategy.translate import translate_rules

INFERRED = "inferred"
OSCILLATORS = {"rsi", "stochastic", "cci", "williams_r", "demarker", "schaff"}
BANDS = {"bollinger", "keltner", "envelopes"}  # read like oscillators: a close below the lower band is a buy
# indicators that can be read from a chart's labels, in the order the proposal lists them
INDICATORS = ("alligator", "moving_average", "ichimoku", "supertrend", "sar", "macd", "macd_signal", "momentum_bars",
              "awesome", "accelerator", "osma", "rsi", "stochastic", "cci", "williams_r", "demarker", "schaff", "roc",
              "bollinger", "keltner", "donchian", "envelopes", "fractal", "fractal_chaos", "zigzag", "aroon", "vortex",
              "bulls_power", "bears_power", "adx")
_FILTERS = {"adx"}  # the same on both sides: never a proposal on its own

_AR = r"(?<![؀-ۿ])(?:[وفبلك]?(?:ال)?)(?:{})(?![؀-ۿ])"
_UP = re.compile(r"\b(?:up|upward|upwards|rising|rises|rise|above|over|bullish|green|higher|uptrend)\b|"
                 + _AR.format("صاعد|صاعده|صعود|يصعد|فوق|اعلي|اخضر|خضراء|ارتفاع|يرتفع") + "|[↑⬆▲]")
_DOWN = re.compile(r"\b(?:down|downward|downwards|falling|falls|fall|below|under|bearish|red|lower|downtrend)\b|"
                   + _AR.format("هابط|هابطه|هبوط|يهبط|تحت|اسفل|احمر|حمراء|انخفاض|ينخفض") + "|[↓⬇▼]")
_ABOVE = re.compile(r"\b(?:above|over)\b|" + _AR.format("فوق|اعلي"))
_BELOW = re.compile(r"\b(?:below|under)\b|" + _AR.format("تحت|اسفل"))
_NATURAL = {"uptrend": "act_buy", "support": "act_buy", "downtrend": "act_sell", "resistance": "act_sell",
            **CHART_PATTERN_SIDE}


def _loc(location: str) -> str:
    return f"{location} · {INFERRED}" if location else INFERRED


def _side(cs: set[str], t: str) -> tuple[str, set[str]] | None:
    """(action, concepts to add) for a sentence without an action word, or None when the side is not clear."""
    if "oversold" in cs or "overbought" in cs:
        if "oversold" in cs and "overbought" in cs:
            return None
        return ("act_buy", set()) if "oversold" in cs else ("act_sell", set())
    if cs & (OSCILLATORS | BANDS):
        above, below = bool(_ABOVE.search(t)), bool(_BELOW.search(t))
        if above != below:  # below an oscillator's level / a lower band = oversold (buy), above = overbought (sell)
            osc = bool(cs & OSCILLATORS)
            return ("act_buy", {"oversold"} if osc else set()) if below else ("act_sell", {"overbought"} if osc else set())
    up, down = bool(_UP.search(t)), bool(_DOWN.search(t))
    if up != down:
        return ("act_buy", set()) if up else ("act_sell", set())
    nat = {_NATURAL[c] for c in cs if c in _NATURAL}
    if len(nat) == 1:
        return nat.pop(), set()
    return None


def _testable(rule: CandidateRule) -> bool:
    d = translate_rules([rule.to_dict()])
    return bool(d["long"]["all"] or d["short"]["all"] or d["veto"])


def infer_rules(text: str, location: str = "", taken: list[CandidateRule] | None = None) -> list[CandidateRule]:
    """Stage 1: rules from the sentences ``extract_rules`` left out (``taken``: what it found, default: run it)."""
    taken = extract_rules(text, location) if taken is None else taken
    done = [r.text for r in taken]
    out = []
    for sent in SENTENCE_SPLIT.split(text):
        s = sent.strip(" -•*\t")
        if len(s) < 8 or len(s) > 400 or any(d == s or d.endswith(s) for d in done):
            continue
        t = normalize(s)
        cs = concepts(s)
        acts = sorted(c for c in cs if c in ACTIONS)
        conds = {c for c in cs if c not in ACTIONS}
        if not conds:
            continue
        if not acts:
            side = _side(conds, t)
            if side is None:
                continue
            acts, conds = [side[0]], conds | side[1]
        elif "act_avoid" in acts and "act_enter" in acts:
            acts.remove("act_enter")
        rule = CandidateRule(s, acts, sorted(conds), [m.group(0) for m in TF_RE.finditer(t)], _loc(location))
        # a heading such as "BUY – Three White Soldiers" repeats a rule already read: nothing new
        if any(set(r.actions) == set(acts) and conds <= set(r.conditions) for r in taken + out):
            continue
        if _testable(rule):
            out.append(rule)
    return out


def propose_from_indicators(text: str, location: str = "") -> list[CandidateRule]:
    """Stage 3: a buy and a sell proposal from the indicators named in a text (e.g. a chart's labels)."""
    cs = concepts(text)
    found = [c for c in INDICATORS if c in cs]
    if "fractal_chaos" in found and "fractal" in found:
        found.remove("fractal")
    if not [c for c in found if c not in _FILTERS]:
        return []
    names = ", ".join(found)
    out = []
    for act, extra, word in (("act_buy", "oversold", "buy"), ("act_sell", "overbought", "sell")):
        conds = sorted(set(found) | ({extra} if "rsi" in found else set()))
        rule = CandidateRule(f"{word}: {names}", [act], conds, [], _loc(location))
        if _testable(rule):
            out.append(rule)
    return out


def read_rules(text: str, location: str = "") -> list[CandidateRule]:
    """All three stages on one text: the stated rules, then the inferred ones, and the indicator proposal only when
    nothing else was found."""
    rules = extract_rules(text, location)
    rules += infer_rules(text, location, rules)
    return rules or propose_from_indicators(text, location)
