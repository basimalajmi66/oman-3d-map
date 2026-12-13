"""Testable strategy conditions (a small, explicit DSL).

A condition is a JSON object ``{"id": "...", ...params}``. Every condition is
evaluated at a *closed* bar ``i`` using ``FeatureSet`` (causal). The catalogue is
closed on purpose: anything that cannot be expressed here is reported as
*untestable* instead of being guessed.

Strategy definition::

    {"long":  {"all": [cond, ...]},          # BUY when every condition holds
     "short": {"all": [cond, ...]},          # SELL when every condition holds
     "veto":  [cond, ...],                   # never enter when any holds
     "duration_sec": 120,
     "untestable": ["text of rules that could not be translated"]}
"""

from __future__ import annotations

from typing import Any, Callable

import numpy as np

from uata.analysis.patterns import detect_at  # noqa: F401  (documented dependency)
from uata.strategy import custom_indicators as ci
from uata.strategy import po_indicators as po
from uata.strategy.chart_patterns import CHART_PATTERNS
from uata.strategy.features import FeatureSet

PATTERNS = ("hammer", "hanging_man", "shooting_star", "inverted_hammer", "doji", "marubozu",
            "bullish_engulfing", "bearish_engulfing", "morning_star", "evening_star", "inside_bar")


def _nan(x) -> bool:
    return x is None or (isinstance(x, float) and np.isnan(x))


def _near(fs: FeatureSet, i: int, kind: str, atr_mult: float) -> bool:
    a = fs.atr[i]
    return any(k == kind and abs(p - fs.c[i]) <= atr_mult * a for p, k, _ in fs.levels(i))


def _room(fs: FeatureSet, i: int, kind: str, atr_mult: float) -> bool:
    """No level of `kind` between the close and atr_mult ATR beyond it (room for the trade to run)."""
    a, c = fs.atr[i], fs.c[i]
    if _nan(float(a)):
        return False
    for p, k, _ in fs.levels(i):
        if k == kind and (0 <= p - c <= atr_mult * a if kind == "resistance" else 0 <= c - p <= atr_mult * a):
            return False
    return True


def _cross(a, b, i: int, up: bool) -> bool:
    """a crosses b at bar i (all four values known)."""
    if i < 1 or any(_nan(float(x)) for x in (a[i - 1], b[i - 1], a[i], b[i])):
        return False
    return a[i - 1] <= b[i - 1] and a[i] > b[i] if up else a[i - 1] >= b[i - 1] and a[i] < b[i]


def _streak(fs: FeatureSet, i: int, n: int, up: bool) -> bool:
    if i < n - 1:
        return False
    return all((fs.c[j] > fs.o[j]) if up else (fs.c[j] < fs.o[j]) for j in range(i - n + 1, i + 1))


def _breakout(fs: FeatureSet, i: int, up: bool) -> bool:
    if i < 1:
        return False
    for p, _, _ in fs.levels(i - 1):  # levels known before this candle
        if up and fs.c[i - 1] < p < fs.c[i]:
            return True
        if not up and fs.c[i - 1] > p > fs.c[i]:
            return True
    return False


_MA = {"ma": "ema", "period": 20}
_SAR = {"step": 0.02, "max": 0.2}
_ALLIGATOR = {"jaw": 13, "jaw_shift": 8, "teeth": 8, "teeth_shift": 5, "lips": 5, "lips_shift": 3}

def _lt(x, i: int, v: float) -> bool:
    return not _nan(x[i]) and x[i] < v


def _gt(x, i: int, v: float) -> bool:
    return not _nan(x[i]) and x[i] > v


def _di(a: tuple, i: int, bull: bool) -> bool:
    _, pdi, mdi = a
    return not _nan(pdi[i]) and (pdi[i] > mdi[i] if bull else mdi[i] > pdi[i])


CATALOG: dict[str, dict[str, Any]] = {
    "rsi_below": {"params": {"value": 30}, "ar": "RSI أقل من {value}", "en": "RSI below {value}",
                  "fn": lambda fs, i, p: _lt(po.rsi_s(fs, p), i, p["value"])},
    "rsi_above": {"params": {"value": 70}, "ar": "RSI أعلى من {value}", "en": "RSI above {value}",
                  "fn": lambda fs, i, p: _gt(po.rsi_s(fs, p), i, p["value"])},
    "macd_cross_up": {"params": {}, "ar": "تقاطع MACD صاعد", "en": "MACD bullish cross",
                      "fn": lambda fs, i, p: i > 0 and fs.macd_hist[i - 1] <= 0 < fs.macd_hist[i]},
    "macd_cross_down": {"params": {}, "ar": "تقاطع MACD هابط", "en": "MACD bearish cross",
                        "fn": lambda fs, i, p: i > 0 and fs.macd_hist[i - 1] >= 0 > fs.macd_hist[i]},
    "macd_positive": {"params": {}, "ar": "هيستوجرام MACD موجب", "en": "MACD histogram positive",
                      "fn": lambda fs, i, p: fs.macd_hist[i] > 0},
    "macd_negative": {"params": {}, "ar": "هيستوجرام MACD سالب", "en": "MACD histogram negative",
                      "fn": lambda fs, i, p: fs.macd_hist[i] < 0},
    "price_above_ema": {"params": {"period": 21}, "ar": "السعر فوق EMA {period}", "en": "price above EMA {period}",
                        "fn": lambda fs, i, p: fs.c[i] > fs.ema[p["period"]][i]},
    "price_below_ema": {"params": {"period": 21}, "ar": "السعر تحت EMA {period}", "en": "price below EMA {period}",
                        "fn": lambda fs, i, p: fs.c[i] < fs.ema[p["period"]][i]},
    "ema_bull_alignment": {"params": {}, "ar": "EMA 9 > 21 > 50", "en": "EMA 9 > 21 > 50",
                           "fn": lambda fs, i, p: fs.ema[9][i] > fs.ema[21][i] > fs.ema[50][i]},
    "ema_bear_alignment": {"params": {}, "ar": "EMA 9 < 21 < 50", "en": "EMA 9 < 21 < 50",
                           "fn": lambda fs, i, p: fs.ema[9][i] < fs.ema[21][i] < fs.ema[50][i]},
    "bb_below_lower": {"params": {}, "ar": "الإغلاق تحت بولينجر السفلي", "en": "close below lower Bollinger",
                       "fn": lambda fs, i, p: fs.c[i] < po.bb_s(fs, p)[0][i]},
    "bb_above_upper": {"params": {}, "ar": "الإغلاق فوق بولينجر العلوي", "en": "close above upper Bollinger",
                       "fn": lambda fs, i, p: fs.c[i] > po.bb_s(fs, p)[1][i]},
    "trend_up": {"params": {}, "ar": "اتجاه صاعد", "en": "uptrend", "fn": lambda fs, i, p: fs.trend(i) == "up"},
    "trend_down": {"params": {}, "ar": "اتجاه هابط", "en": "downtrend", "fn": lambda fs, i, p: fs.trend(i) == "down"},
    "trend_sideways": {"params": {}, "ar": "سوق عرضي", "en": "sideways",
                       "fn": lambda fs, i, p: fs.trend(i) == "sideways"},
    "near_support": {"params": {"atr": 0.6}, "ar": "قرب دعم ({atr} ATR)", "en": "near support ({atr} ATR)",
                     "fn": lambda fs, i, p: _near(fs, i, "support", p["atr"])},
    "near_resistance": {"params": {"atr": 0.6}, "ar": "قرب مقاومة ({atr} ATR)", "en": "near resistance ({atr} ATR)",
                        "fn": lambda fs, i, p: _near(fs, i, "resistance", p["atr"])},
    "breakout_up": {"params": {}, "ar": "اختراق مقاومة", "en": "breakout above a level",
                    "fn": lambda fs, i, p: _breakout(fs, i, True)},
    "breakdown": {"params": {}, "ar": "كسر دعم", "en": "breakdown below a level",
                  "fn": lambda fs, i, p: _breakout(fs, i, False)},
    "pattern": {"params": {"name": "bullish_engulfing"}, "ar": "نمط {name}", "en": "pattern {name}",
                "fn": lambda fs, i, p: p["name"] in fs.patterns(i)},
    "chart_pattern": {"params": {"name": "double_bottom"}, "ar": "كسر نموذج {name}", "en": "{name} break",
                      "fn": lambda fs, i, p: CHART_PATTERNS[p["name"]](fs, i)},
    "room_above": {"params": {"atr": 1.0}, "ar": "لا مقاومة خلال {atr} ATR فوق السعر", "en": "no resistance within {atr} ATR above",
                   "fn": lambda fs, i, p: _room(fs, i, "resistance", p["atr"])},
    "room_below": {"params": {"atr": 1.0}, "ar": "لا دعم خلال {atr} ATR تحت السعر", "en": "no support within {atr} ATR below",
                   "fn": lambda fs, i, p: _room(fs, i, "support", p["atr"])},
    "alligator_down": {"params": dict(_ALLIGATOR), "ar": "التمساح هابط ({jaw}/{jaw_shift}، {teeth}/{teeth_shift}، {lips}/{lips_shift})",
                       "en": "Alligator down ({jaw}/{jaw_shift}, {teeth}/{teeth_shift}, {lips}/{lips_shift})",
                       "fn": lambda fs, i, p: ci.alligator_dir(fs, i, p, True)},
    "alligator_up": {"params": dict(_ALLIGATOR), "ar": "التمساح صاعد ({jaw}/{jaw_shift}، {teeth}/{teeth_shift}، {lips}/{lips_shift})",
                     "en": "Alligator up ({jaw}/{jaw_shift}, {teeth}/{teeth_shift}, {lips}/{lips_shift})",
                     "fn": lambda fs, i, p: ci.alligator_dir(fs, i, p, False)},
    "momentum_bars_down": {"params": {"period": 11, "window": 5}, "ar": "أعمدة الزخم ({period}) حمراء وهابطة",
                           "en": "Momentum ({period}) bars red and falling",
                           "fn": lambda fs, i, p: ci.momentum_bars(fs, i, p, True)},
    "momentum_bars_up": {"params": {"period": 11, "window": 5}, "ar": "أعمدة الزخم ({period}) خضراء وصاعدة",
                         "en": "Momentum ({period}) bars green and rising",
                         "fn": lambda fs, i, p: ci.momentum_bars(fs, i, p, False)},
    "macd_below": {"params": {"fast": 12, "slow": 26, "signal": 9, "within": 3},
                   "ar": "خط MACD ({fast},{slow},{signal}) قطع خط الإشارة للأسفل وبقي تحته",
                   "en": "MACD ({fast},{slow},{signal}) crossed below its signal line and stays below",
                   "fn": lambda fs, i, p: ci.macd_side(fs, i, p, True)},
    "macd_above": {"params": {"fast": 12, "slow": 26, "signal": 9, "within": 3},
                   "ar": "خط MACD ({fast},{slow},{signal}) قطع خط الإشارة للأعلى وبقي فوقه",
                   "en": "MACD ({fast},{slow},{signal}) crossed above its signal line and stays above",
                   "fn": lambda fs, i, p: ci.macd_side(fs, i, p, False)},
    "ma_retest_up": {"params": {**_MA, "slope": 3, "flip": 3, "within": 10, **_SAR},
                     "ar": "اختراق {ma} {period} للأعلى ثم أول عودة تلمسه وشمعة خضراء (SAR تحت الشموع)",
                     "en": "{ma} {period} breakout up, first retest touch, then a green candle (SAR below)",
                     "fn": lambda fs, i, p: ci.ma_retest(fs, i, p, True)},
    "ma_retest_down": {"params": {**_MA, "slope": 3, "flip": 3, "within": 10, **_SAR},
                       "ar": "اختراق {ma} {period} للأسفل ثم أول عودة تلمسه وشمعة حمراء (SAR فوق الشموع)",
                       "en": "{ma} {period} breakout down, first retest touch, then a red candle (SAR above)",
                       "fn": lambda fs, i, p: ci.ma_retest(fs, i, p, False)},
    "ma_pullback_up": {"params": {**_MA, "slope": 3, "trend": 5, "pull": 3, **_SAR},
                       "ar": "تصحيح 1-{pull} شموع حمراء فوق {ma} {period} الصاعد ثم شمعة خضراء (SAR تحت الشموع)",
                       "en": "1-{pull} red candles pull back above a rising {ma} {period}, then a green candle (SAR below)",
                       "fn": lambda fs, i, p: ci.ma_pullback(fs, i, p, True)},
    "ma_pullback_down": {"params": {**_MA, "slope": 3, "trend": 5, "pull": 3, **_SAR},
                         "ar": "تصحيح 1-{pull} شموع خضراء تحت {ma} {period} الهابط ثم شمعة حمراء (SAR فوق الشموع)",
                         "en": "1-{pull} green candles pull back below a falling {ma} {period}, then a red candle (SAR above)",
                         "fn": lambda fs, i, p: ci.ma_pullback(fs, i, p, False)},
    "sar_trend_up": {"params": {"dots": 2, **_SAR}, "ar": "{dots} نقاط SAR على الأقل تحت السعر وصاعدة ({step}/{max})",
                     "en": "at least {dots} SAR dots below price, rising ({step}/{max})",
                     "fn": lambda fs, i, p: ci.sar_trend(fs, i, p, True)},
    "sar_trend_down": {"params": {"dots": 2, **_SAR}, "ar": "{dots} نقاط SAR على الأقل فوق السعر وهابطة ({step}/{max})",
                       "en": "at least {dots} SAR dots above price, falling ({step}/{max})",
                       "fn": lambda fs, i, p: ci.sar_trend(fs, i, p, False)},
    "fractal_break_up": {"params": {}, "ar": "أغلق السعر فوق آخر فراكتل علوي", "en": "closed above the last high fractal",
                         "fn": lambda fs, i, p: ci.fractal_break(fs, i, True, p.get("period", 2))},
    "fractal_break_down": {"params": {}, "ar": "أغلق السعر تحت آخر فراكتل سفلي", "en": "closed below the last low fractal",
                           "fn": lambda fs, i, p: ci.fractal_break(fs, i, False, p.get("period", 2))},
    "fractal_room_above": {"params": {"atr": 0.5}, "ar": "لا فراكتل علوي خلال {atr} ATR فوق السعر",
                           "en": "no high fractal within {atr} ATR above", "fn": lambda fs, i, p: ci.fractal_room(fs, i, p, True)},
    "fractal_room_below": {"params": {"atr": 0.5}, "ar": "لا فراكتل سفلي خلال {atr} ATR تحت السعر",
                           "en": "no low fractal within {atr} ATR below", "fn": lambda fs, i, p: ci.fractal_room(fs, i, p, False)},
    "ma_flat": {"params": {**_MA, "slope": 3, "atr": 0.1, "window": 10, "crosses": 3},
                "ar": "{ma} {period} مسطح أو قطعته الشموع {crosses} مرات في آخر {window}",
                "en": "{ma} {period} flat or crossed {crosses} times in the last {window} candles",
                "fn": lambda fs, i, p: ci.ma_flat(fs, i, p)},
    "sar_choppy": {"params": {"window": 10, "flips": 2, **_SAR}, "ar": "SAR انقلب {flips} مرات أو أكثر في آخر {window} شموع",
                   "en": "SAR flipped {flips}+ times in the last {window} candles", "fn": lambda fs, i, p: ci.sar_choppy(fs, i, p)},
    "big_candle": {"params": {"mult": 2.0, "lookback": 10}, "ar": "شمعة ضخمة (أكبر من {mult}× متوسط الأجسام)",
                   "en": "huge candle (body over {mult}x the average)", "fn": lambda fs, i, p: ci.big_candle(fs, i, p)},
    "ma_far": {"params": {**_MA, "atr": 1.5}, "ar": "السعر بعيد أكثر من {atr} ATR عن {ma} {period}",
               "en": "price more than {atr} ATR away from {ma} {period}", "fn": lambda fs, i, p: ci.ma_far(fs, i, p)},
    "market": {"params": {"condition": "trending"}, "ar": "سوق {condition}", "en": "market {condition}",
               "fn": lambda fs, i, p: fs.market_condition(i) == p["condition"]},
    "bullish_candle": {"params": {}, "ar": "شمعة صاعدة", "en": "bullish candle", "fn": lambda fs, i, p: fs.c[i] > fs.o[i]},
    "bearish_candle": {"params": {}, "ar": "شمعة هابطة", "en": "bearish candle", "fn": lambda fs, i, p: fs.c[i] < fs.o[i]},
    "stoch_below": {"params": {"value": 20}, "ar": "ستوكاستيك أقل من {value}", "en": "Stochastic below {value}",
                    "fn": lambda fs, i, p: _lt(po.stoch_s(fs, p)[0], i, p["value"])},
    "stoch_above": {"params": {"value": 80}, "ar": "ستوكاستيك أعلى من {value}", "en": "Stochastic above {value}",
                    "fn": lambda fs, i, p: _gt(po.stoch_s(fs, p)[0], i, p["value"])},
    "stoch_cross_up": {"params": {}, "ar": "تقاطع ستوكاستيك صاعد", "en": "Stochastic bullish cross",
                       "fn": lambda fs, i, p: _cross(*po.stoch_s(fs, p), i, True)},
    "stoch_cross_down": {"params": {}, "ar": "تقاطع ستوكاستيك هابط", "en": "Stochastic bearish cross",
                         "fn": lambda fs, i, p: _cross(*po.stoch_s(fs, p), i, False)},
    "adx_above": {"params": {"value": 25}, "ar": "ADX أعلى من {value} (اتجاه قوي)", "en": "ADX above {value} (strong trend)",
                  "fn": lambda fs, i, p: _gt(po.adx_s(fs, p)[0], i, p["value"])},
    "adx_below": {"params": {"value": 20}, "ar": "ADX أقل من {value} (لا اتجاه)", "en": "ADX below {value} (no trend)",
                  "fn": lambda fs, i, p: _lt(po.adx_s(fs, p)[0], i, p["value"])},
    "di_bull": {"params": {}, "ar": "+DI فوق -DI", "en": "+DI above -DI",
                "fn": lambda fs, i, p: _di(po.adx_s(fs, p), i, True)},
    "di_bear": {"params": {}, "ar": "-DI فوق +DI", "en": "-DI above +DI",
                "fn": lambda fs, i, p: _di(po.adx_s(fs, p), i, False)},
    "sar_bull": {"params": {}, "ar": "Parabolic SAR تحت السعر", "en": "Parabolic SAR below price",
                 "fn": lambda fs, i, p: fs.sar_dir[i] == 1.0},
    "sar_bear": {"params": {}, "ar": "Parabolic SAR فوق السعر", "en": "Parabolic SAR above price",
                 "fn": lambda fs, i, p: fs.sar_dir[i] == -1.0},
    "sar_flip_up": {"params": {}, "ar": "انقلاب SAR للأعلى", "en": "SAR flips up",
                    "fn": lambda fs, i, p: i > 0 and fs.sar_dir[i] == 1.0 and fs.sar_dir[i - 1] == -1.0},
    "sar_flip_down": {"params": {}, "ar": "انقلاب SAR للأسفل", "en": "SAR flips down",
                      "fn": lambda fs, i, p: i > 0 and fs.sar_dir[i] == -1.0 and fs.sar_dir[i - 1] == 1.0},
    "ema_cross_up": {"params": {"fast": 5, "slow": 13}, "ar": "تقاطع EMA {fast} فوق EMA {slow}",
                     "en": "EMA {fast} crosses above EMA {slow}",
                     "fn": lambda fs, i, p: _cross(fs.ema[p["fast"]], fs.ema[p["slow"]], i, True)},
    "ema_cross_down": {"params": {"fast": 5, "slow": 13}, "ar": "تقاطع EMA {fast} تحت EMA {slow}",
                       "en": "EMA {fast} crosses below EMA {slow}",
                       "fn": lambda fs, i, p: _cross(fs.ema[p["fast"]], fs.ema[p["slow"]], i, False)},
    "candle_streak_up": {"params": {"n": 3}, "ar": "{n} شموع صاعدة متتالية", "en": "{n} bullish candles in a row",
                         "fn": lambda fs, i, p: _streak(fs, i, p["n"], True)},
    "candle_streak_down": {"params": {"n": 3}, "ar": "{n} شموع هابطة متتالية", "en": "{n} bearish candles in a row",
                           "fn": lambda fs, i, p: _streak(fs, i, p["n"], False)},
    "momentum_up": {"params": {"atr": 1.0}, "ar": "زخم صاعد", "en": "upward momentum",
                    "fn": lambda fs, i, p: i >= 10 and (fs.c[i] - fs.c[i - 10]) > p["atr"] * fs.atr[i]},
    "momentum_down": {"params": {"atr": 1.0}, "ar": "زخم هابط", "en": "downward momentum",
                      "fn": lambda fs, i, p: i >= 10 and (fs.c[i - 10] - fs.c[i]) > p["atr"] * fs.atr[i]},
}


CATALOG.update(po.catalog_entries())  # Pocket Option indicators (CCI, Williams %R, SuperTrend, …)

EMA_PERIODS = (5, 9, 13, 21, 50, 200)


def validate(cond: dict) -> dict:
    cid = cond.get("id")
    if cid not in CATALOG:
        raise ValueError(f"unknown condition '{cid}'")
    params = {**CATALOG[cid]["params"], **{k: v for k, v in cond.items() if k != "id"}}
    unknown = set(params) - set(CATALOG[cid]["params"]) - set(po.OPTIONAL.get(cid, {}))
    if unknown:
        raise ValueError(f"unknown parameters for {cid}: {sorted(unknown)}")
    if cid == "pattern" and params["name"] not in PATTERNS:
        raise ValueError(f"unknown pattern '{params['name']}'")
    if cid == "chart_pattern" and params["name"] not in CHART_PATTERNS:
        raise ValueError(f"unknown chart pattern '{params['name']}'")
    if cid == "market" and params["condition"] not in ("trending", "ranging", "volatile"):
        raise ValueError("market condition must be trending, ranging or volatile")
    if cid in ("price_above_ema", "price_below_ema") and params["period"] not in EMA_PERIODS:
        raise ValueError("EMA period must be one of 5, 9, 13, 21, 50, 200")
    if cid in ("ema_cross_up", "ema_cross_down") and not (
            params["fast"] in EMA_PERIODS and params["slow"] in EMA_PERIODS and params["fast"] < params["slow"]):
        raise ValueError("EMA cross needs fast < slow, both in 5, 9, 13, 21, 50, 200")
    if cid in ("alligator_down", "alligator_up"):
        if not all(isinstance(params[k], int) and 1 <= params[k] <= 300 for k in ("jaw", "teeth", "lips")) or \
                not all(isinstance(params[k], int) and 0 <= params[k] <= 100 for k in ("jaw_shift", "teeth_shift", "lips_shift")):
            raise ValueError("Alligator periods must be 1..300 and shifts 0..100")
    if cid in ("momentum_bars_down", "momentum_bars_up") and not (
            isinstance(params["period"], int) and 1 <= params["period"] <= 200 and isinstance(params["window"], int)
            and 1 <= params["window"] <= 20):
        raise ValueError("Momentum period must be 1..200 and window 1..20")
    if cid in ("macd_below", "macd_above") and not (
            all(isinstance(params[k], int) for k in ("fast", "slow", "signal", "within"))
            and 1 <= params["fast"] < params["slow"] <= 300 and 1 <= params["signal"] <= 100 and 1 <= params["within"] <= 10):
        raise ValueError("MACD needs 1 <= fast < slow <= 300, signal 1..100, within 1..10")
    _check_ma_sar(cid, params)
    po.check(cid, params)
    po.check_optional(cid, params)
    if cid in ("candle_streak_up", "candle_streak_down") and params["n"] not in (2, 3, 4, 5, 6):
        raise ValueError("candle streak length must be 2..6")
    return {"id": cid, **params}


_RANGES = {"period": (1, 300), "slope": (1, 20), "flip": (0, 10), "within": (1, 30), "trend": (1, 30), "pull": (1, 5),
           "window": (2, 50), "crosses": (1, 50), "flips": (1, 50), "lookback": (2, 50),
           "dots": (1, 20)}
_MA_SAR_IDS = {"ma_retest_up", "ma_retest_down", "ma_pullback_up", "ma_pullback_down", "fractal_room_above",
               "fractal_room_below", "ma_flat", "sar_choppy", "big_candle", "ma_far", "sar_trend_up", "sar_trend_down"}


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def _check_ma_sar(cid: str, params: dict) -> None:
    if cid not in _MA_SAR_IDS:
        return
    if "ma" in params and params["ma"] not in ("ema", "sma"):
        raise ValueError("moving average type must be ema or sma")
    for k, (lo, hi) in _RANGES.items():
        if k in params and not (isinstance(params[k], int) and not isinstance(params[k], bool) and lo <= params[k] <= hi):
            raise ValueError(f"{k} must be a whole number {lo}..{hi}")
    if "step" in params and not (_num(params["step"]) and _num(params["max"]) and 0.001 <= params["step"] <= params["max"] <= 1):
        raise ValueError("SAR needs 0.001 <= step <= max <= 1")
    if "atr" in params and not (_num(params["atr"]) and 0 <= params["atr"] <= 10):
        raise ValueError("atr must be 0..10")
    if "mult" in params and not (_num(params["mult"]) and 1 <= params["mult"] <= 10):
        raise ValueError("mult must be 1..10")


def validate_definition(d: dict) -> dict:
    out = {"long": {"all": []}, "short": {"all": []}, "veto": [], "duration_sec": int(d.get("duration_sec", 120)),
           "untestable": list(d.get("untestable", []))}
    for side in ("long", "short"):
        out[side]["all"] = [validate(c) for c in (d.get(side) or {}).get("all", [])]
    out["veto"] = [validate(c) for c in d.get("veto", [])]
    if not out["long"]["all"] and not out["short"]["all"]:
        raise ValueError("a strategy needs at least one long or short entry condition")
    if not 5 <= out["duration_sec"] <= 86400:
        raise ValueError("duration_sec must be between 5 and 86400")
    return out


def holds(fs: FeatureSet, i: int, cond: dict) -> bool:
    fn: Callable = CATALOG[cond["id"]]["fn"]
    return bool(fn(fs, i, cond))


def describe(cond: dict, lang: str = "en") -> str:
    tpl = CATALOG[cond["id"]][lang]
    return tpl.format(**{k: v for k, v in cond.items() if k != "id"}) + po.optional_suffix(cond)


EXPENSIVE = {"near_support": 3, "near_resistance": 3, "breakout_up": 3, "breakdown": 3, "pattern": 2, "chart_pattern": 3, "room_above": 3, "room_below": 3,
             "alligator_down": 1, "alligator_up": 1, "ma_retest_up": 1, "ma_retest_down": 1, "ma_pullback_up": 1,
             "ma_pullback_down": 1, "fractal_room_above": 1, "fractal_room_below": 1, "macd_below": 1, "macd_above": 1,
             "trend_up": 2, "trend_down": 2, "trend_sideways": 2, "market": 2}


def _by_cost(conds: list[dict]) -> list[dict]:
    """Cheap conditions first: all() short-circuits, the result is identical (AND is order-independent)."""
    return sorted(conds, key=lambda c: EXPENSIVE.get(c["id"], 0))


def signal_at(fs: FeatureSet, i: int, definition: dict) -> str | None:
    """'BUY' / 'SELL' / None at closed bar i. Vetoes block both sides; a bar matching both sides is skipped."""
    if not fs.ready(i):
        return None
    if any(holds(fs, i, c) for c in definition["veto"]):
        return None
    long_ok = bool(definition["long"]["all"]) and all(holds(fs, i, c) for c in _by_cost(definition["long"]["all"]))
    short_ok = bool(definition["short"]["all"]) and all(holds(fs, i, c) for c in _by_cost(definition["short"]["all"]))
    if long_ok and not short_ok:
        return "BUY"
    if short_ok and not long_ok:
        return "SELL"
    return None
