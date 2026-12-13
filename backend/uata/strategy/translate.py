"""Translate extracted rules (concepts + actions, Phases 5–6) into testable conditions.

Deterministic mapping, no guessing: a rule is translated only if every concept it
mentions has a testable equivalent. Anything else is kept as *untestable* text so
the user sees exactly what the backtest does not cover (e.g. "news").
"""

from __future__ import annotations

# concept -> condition(s) per trade direction
CONCEPT_MAP: dict[str, dict[str, list[dict]]] = {
    "rsi": {"long": [], "short": []},  # needs overbought/oversold to be meaningful
    "oversold": {"long": [{"id": "rsi_below", "value": 30}], "short": [{"id": "rsi_below", "value": 30}]},
    "overbought": {"long": [{"id": "rsi_above", "value": 70}], "short": [{"id": "rsi_above", "value": 70}]},
    "support": {"long": [{"id": "near_support"}], "short": [{"id": "near_support"}]},
    "resistance": {"long": [{"id": "near_resistance"}], "short": [{"id": "near_resistance"}]},
    "uptrend": {"long": [{"id": "trend_up"}], "short": [{"id": "trend_up"}]},
    "downtrend": {"long": [{"id": "trend_down"}], "short": [{"id": "trend_down"}]},
    "trend": {"long": [{"id": "trend_up"}], "short": [{"id": "trend_down"}]},  # "with the trend"
    "engulfing": {"long": [{"id": "pattern", "name": "bullish_engulfing"}],
                  "short": [{"id": "pattern", "name": "bearish_engulfing"}]},
    "hammer": {"long": [{"id": "pattern", "name": "hammer"}], "short": [{"id": "pattern", "name": "hanging_man"}]},
    "shooting_star": {"long": [{"id": "pattern", "name": "inverted_hammer"}],
                      "short": [{"id": "pattern", "name": "shooting_star"}]},
    "doji": {"long": [{"id": "pattern", "name": "doji"}], "short": [{"id": "pattern", "name": "doji"}]},
    "morning_star": {"long": [{"id": "pattern", "name": "morning_star"}], "short": []},
    "evening_star": {"long": [], "short": [{"id": "pattern", "name": "evening_star"}]},
    "macd": {"long": [{"id": "macd_cross_up"}], "short": [{"id": "macd_cross_down"}]},
    "bollinger": {"long": [{"id": "bb_below_lower"}], "short": [{"id": "bb_above_upper"}]},
    "moving_average": {"long": [{"id": "price_above_ema", "period": 21}], "short": [{"id": "price_below_ema", "period": 21}]},
    "breakout": {"long": [{"id": "breakout_up"}], "short": [{"id": "breakdown"}]},
    "momentum": {"long": [{"id": "momentum_up"}], "short": [{"id": "momentum_down"}]},
    "volatility": {"long": [{"id": "market", "condition": "volatile"}], "short": [{"id": "market", "condition": "volatile"}]},
    "candle_close": {"long": [], "short": []},
    "double_top": {"long": [], "short": [{"id": "chart_pattern", "name": "double_top"}]},
    "double_bottom": {"long": [{"id": "chart_pattern", "name": "double_bottom"}], "short": []},
    "head_shoulders": {"long": [], "short": [{"id": "chart_pattern", "name": "head_shoulders"}]},
    "bull_flag": {"long": [{"id": "chart_pattern", "name": "bull_flag"}], "short": []},
    "ascending_triangle": {"long": [{"id": "chart_pattern", "name": "ascending_triangle"}], "short": []},
    "three_white_soldiers": {"long": [{"id": "chart_pattern", "name": "three_white_soldiers"}], "short": []},
    "three_black_crows": {"long": [], "short": [{"id": "chart_pattern", "name": "three_black_crows"}]},
    # "check for nearby resistance / support": the trade needs room — no level within 1 ATR in its way
    "resistance_check": {"long": [{"id": "room_above"}], "short": [{"id": "room_above"}]},
    "alligator": {"long": [{"id": "alligator_up"}], "short": [{"id": "alligator_down"}]},
    "momentum_bars": {"long": [{"id": "momentum_bars_up"}], "short": [{"id": "momentum_bars_down"}]},
    "macd_signal": {"long": [{"id": "macd_above"}], "short": [{"id": "macd_below"}]},
    "sideways": {"long": [{"id": "trend_sideways"}], "short": [{"id": "trend_sideways"}]},
    "cci": {"long": [{"id": "cci_below"}], "short": [{"id": "cci_above"}]},
    "williams_r": {"long": [{"id": "wpr_below"}], "short": [{"id": "wpr_above"}]},
    "awesome": {"long": [{"id": "ao_bull"}], "short": [{"id": "ao_bear"}]},
    "accelerator": {"long": [{"id": "ac_bull"}], "short": [{"id": "ac_bear"}]},
    "supertrend": {"long": [{"id": "supertrend_up"}], "short": [{"id": "supertrend_down"}]},
    "keltner": {"long": [{"id": "keltner_below"}], "short": [{"id": "keltner_above"}]},
    "donchian": {"long": [{"id": "donchian_break_up"}], "short": [{"id": "donchian_break_down"}]},
    "envelopes": {"long": [{"id": "envelope_below"}], "short": [{"id": "envelope_above"}]},
    "aroon": {"long": [{"id": "aroon_bull"}], "short": [{"id": "aroon_bear"}]},
    "demarker": {"long": [{"id": "demarker_below"}], "short": [{"id": "demarker_above"}]},
    "bulls_power": {"long": [{"id": "bulls_power_above_zero"}], "short": [{"id": "bulls_power_falling"}]},
    "bears_power": {"long": [{"id": "bears_power_rising"}], "short": [{"id": "bears_power_below_zero"}]},
    "roc": {"long": [{"id": "roc_above"}], "short": [{"id": "roc_below"}]},
    "osma": {"long": [{"id": "osma_above_zero"}], "short": [{"id": "osma_below_zero"}]},
    "stochastic": {"long": [{"id": "stoch_below", "value": 20}], "short": [{"id": "stoch_above", "value": 80}]},
    "sar": {"long": [{"id": "sar_bull"}], "short": [{"id": "sar_bear"}]},
    "adx": {"long": [{"id": "adx_above", "value": 25}], "short": [{"id": "adx_above", "value": 25}]},
    "fractal": {"long": [{"id": "fractal_break_up"}], "short": [{"id": "fractal_break_down"}]},
    "vortex": {"long": [{"id": "vortex_bull"}], "short": [{"id": "vortex_bear"}]},
    "schaff": {"long": [{"id": "stc_cross_up"}], "short": [{"id": "stc_cross_down"}]},
    "ichimoku": {"long": [{"id": "ichimoku_above_cloud"}], "short": [{"id": "ichimoku_below_cloud"}]},
    "zigzag": {"long": [{"id": "zigzag_up"}], "short": [{"id": "zigzag_down"}]},
    "fractal_chaos": {"long": [{"id": "fcb_break_up"}], "short": [{"id": "fcb_break_down"}]},
    "bb_width": {"long": [{"id": "bbw_expanding"}], "short": [{"id": "bbw_expanding"}]},
    "squeeze": {"long": [{"id": "bbw_squeeze"}], "short": [{"id": "bbw_squeeze"}]},
    "support_check": {"long": [{"id": "room_below"}], "short": [{"id": "room_below"}]},
    "gap_retest": {"long": [{"id": "chart_pattern", "name": "gap_retest_bull"}],
                   "short": [{"id": "chart_pattern", "name": "gap_retest_bear"}]},  # every condition is already evaluated on a closed candle
}
UNTESTABLE = {"news", "liquidity", "supply_demand", "volume", "atr", "pin_bar"}
# a chart pattern's own break replaces the generic "breakout above/below a level"
PATTERN_CONCEPTS = {"double_top", "double_bottom", "head_shoulders", "bull_flag", "ascending_triangle", "gap_retest",
                    "three_white_soldiers", "three_black_crows"}
SOLDIER_CONCEPTS = {"three_white_soldiers", "three_black_crows"}
OSC_CONCEPTS = {"cci", "williams_r", "demarker", "schaff", "stochastic"}
# a named Bollinger setup replaces the plain "Bollinger" (close outside the bands)
BBW_CONCEPTS = {"bb_width", "squeeze"}


def _dedup(conds: list[dict]) -> list[dict]:
    seen, out = set(), []
    for c in conds:
        key = tuple(sorted(c.items()))
        if key not in seen:
            seen.add(key)
            out.append(c)
    return out


def translate_rules(rules: list[dict], duration_sec: int = 120) -> dict:
    """``rules``: [{'text', 'actions', 'conditions'}] (approved rule items). Returns a strategy definition."""
    long_c, short_c, veto, untestable, used = [], [], [], [], []
    for r in rules:
        acts = set(r.get("actions", []))
        concepts = sorted(set(r.get("conditions", [])))  # deterministic order
        if PATTERN_CONCEPTS & set(concepts):
            concepts = [c for c in concepts if c not in ("breakout", "trend")]
        if SOLDIER_CONCEPTS & set(concepts):  # the pattern includes the move before it
            concepts = [c for c in concepts if c not in ("uptrend", "downtrend")]
        # a named indicator setting replaces the generic word: "momentum bars" → the Momentum indicator, not the
        # price-change momentum; "signal line" → MACD below / above its signal line, not the one-candle cross
        for specific, generic in (("momentum_bars", "momentum"), ("macd_signal", "macd")):
            if specific in concepts:
                concepts = [c for c in concepts if c != generic]
        # an oscillator named with "overbought / oversold" means ITS levels, not RSI's; "SuperTrend" is not "the trend"
        if OSC_CONCEPTS & set(concepts):
            concepts = [c for c in concepts if c not in ("overbought", "oversold")]
        if "supertrend" in concepts or "schaff" in concepts:
            concepts = [c for c in concepts if c != "trend"]
        if "fractal_chaos" in concepts:  # "Fractal Chaos Bands" is not the plain fractal break
            concepts = [c for c in concepts if c != "fractal"]
        if BBW_CONCEPTS & set(concepts):
            concepts = [c for c in concepts if c != "bollinger" and not (c == "bb_width" and "squeeze" in concepts)]
        for check, level in (("resistance_check", "resistance"), ("support_check", "support")):
            if check in concepts:  # "nearby resistance" is the check, not "trade at the resistance"
                concepts = [c for c in concepts if c != level]
        bad = (set(concepts) & UNTESTABLE) | {c for c in concepts if c not in CONCEPT_MAP and c not in UNTESTABLE}
        if bad or not concepts:
            untestable.append(r["text"])
            continue
        if "act_avoid" in acts:
            # a no-entry rule vetoes trades when its condition holds (direction-agnostic)
            veto += [c for k in concepts for c in CONCEPT_MAP[k]["long"]]
        elif "act_buy" in acts and "act_sell" not in acts:
            long_c += [c for k in concepts for c in CONCEPT_MAP[k]["long"]]
        elif "act_sell" in acts and "act_buy" not in acts:
            short_c += [c for k in concepts for c in CONCEPT_MAP[k]["short"]]
        elif acts == {"act_enter"} and all(CONCEPT_MAP[k]["long"] and CONCEPT_MAP[k]["short"]
                                           and CONCEPT_MAP[k]["long"] != CONCEPT_MAP[k]["short"] for k in concepts):
            # "enter" without a side, on a setup that has a side of its own (gap retest: with the move)
            long_c += [c for k in concepts for c in CONCEPT_MAP[k]["long"]]
            short_c += [c for k in concepts for c in CONCEPT_MAP[k]["short"]]
        else:
            untestable.append(r["text"])  # exit-only or ambiguous direction
            continue
        used.append(r["text"])
    return {"long": {"all": _dedup(long_c)}, "short": {"all": _dedup(short_c)}, "veto": _dedup(veto),
            "duration_sec": duration_sec, "untestable": untestable, "translated_rules": used}
