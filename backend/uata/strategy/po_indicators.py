"""Pocket Option indicators (batches 1 and 2): CCI, Williams %R, Awesome Oscillator, Accelerator Oscillator,
SuperTrend, Keltner Channel, Donchian Channel, Envelopes, Aroon, DeMarker, Bulls Power, Bears Power, Rate of Change,
OsMA — each with the settings the user writes, and the conditions strategies use them for.

Every series is computed with plain sequential loops (no cumulative sums) so the Dart port
(app/lib/engine/strategy/po_indicators.dart) gives identical numbers; values at bar i use data up to i only.
The parity test compares every condition on every bar.
"""

from __future__ import annotations

import math

from uata.analysis import indicators as ind

NAN = float("nan")


def _cache(fs) -> dict:
    return fs.__dict__.setdefault("_po_cache", {})


def _isnan(*v: float) -> bool:
    return any(math.isnan(x) for x in v)


def _cl(fs) -> list[float]:
    return [float(v) for v in fs.c]


def sma(x: list[float], n: int) -> list[float]:
    """Plain moving average, the window summed afresh at every bar (same order in both engines)."""
    out = [NAN] * len(x)
    for i in range(n - 1, len(x)):
        s = 0.0
        for q in range(i - n + 1, i + 1):
            s += x[q]
        out[i] = s / n
    return out


def ema(x: list[float], n: int) -> list[float]:
    """EMA seeded with the plain mean of the first n values; NaN values before the first valid one are skipped."""
    out = [NAN] * len(x)
    start = next((q for q, v in enumerate(x) if not math.isnan(v)), None)
    if start is None or len(x) - start < n:
        return out
    s = 0.0
    for q in range(start, start + n):
        s += x[q]
    out[start + n - 1] = s / n
    k = 2.0 / (n + 1)
    for i in range(start + n, len(x)):
        out[i] = x[i] * k + out[i - 1] * (1 - k)
    return out


def atr(fs, n: int) -> list[float]:
    """Wilder's ATR: the first value is the mean of the first n true ranges, then (prev * (n - 1) + tr) / n."""
    key = ("atr", n)
    c = _cache(fs)
    if key not in c:
        h, lo, cl = [float(v) for v in fs.h], [float(v) for v in fs.l], _cl(fs)
        tr = [h[0] - lo[0]] + [max(h[i] - lo[i], abs(h[i] - cl[i - 1]), abs(lo[i] - cl[i - 1])) for i in range(1, fs.n)]
        out = [NAN] * fs.n
        if fs.n >= n:
            s = 0.0
            for q in range(n):
                s += tr[q]
            out[n - 1] = s / n
            for i in range(n, fs.n):
                out[i] = (out[i - 1] * (n - 1) + tr[i]) / n
        c[key] = out
    return c[key]


# ------------------------------------------------------------------ series

def cci(fs, n: int) -> list[float]:
    key = ("cci", n)
    c = _cache(fs)
    if key not in c:
        tp = [(float(fs.h[i]) + float(fs.l[i]) + float(fs.c[i])) / 3 for i in range(fs.n)]
        m = sma(tp, n)
        out = [NAN] * fs.n
        for i in range(n - 1, fs.n):
            d = 0.0
            for q in range(i - n + 1, i + 1):
                d += abs(tp[q] - m[i])
            d /= n
            out[i] = 0.0 if d == 0 else (tp[i] - m[i]) / (0.015 * d)
        c[key] = out
    return c[key]


def williams_r(fs, n: int) -> list[float]:
    key = ("wpr", n)
    c = _cache(fs)
    if key not in c:
        out = [NAN] * fs.n
        for i in range(n - 1, fs.n):
            hh = max(float(fs.h[q]) for q in range(i - n + 1, i + 1))
            ll = min(float(fs.l[q]) for q in range(i - n + 1, i + 1))
            out[i] = -50.0 if hh == ll else (hh - float(fs.c[i])) / (hh - ll) * -100
        c[key] = out
    return c[key]


def awesome(fs, fast: int = 5, slow: int = 34) -> list[float]:
    key = ("ao", fast, slow)
    c = _cache(fs)
    if key not in c:
        med = [(float(fs.h[i]) + float(fs.l[i])) / 2 for i in range(fs.n)]
        a, b = sma(med, fast), sma(med, slow)
        c[key] = [a[i] - b[i] for i in range(fs.n)]
    return c[key]


def accelerator(fs, fast: int = 5, slow: int = 34, smooth: int = 5) -> list[float]:
    key = ("ac", fast, slow, smooth)
    c = _cache(fs)
    if key not in c:
        ao = awesome(fs, fast, slow)
        out = [NAN] * fs.n
        for i in range(fs.n):
            if i >= smooth - 1 and not _isnan(*ao[i - smooth + 1:i + 1]):
                s = 0.0
                for q in range(i - smooth + 1, i + 1):
                    s += ao[q]
                out[i] = ao[i] - s / smooth
        c[key] = out
    return c[key]


def supertrend(fs, n: int, mult: float) -> list[float]:
    """Direction of the SuperTrend line: +1 (line below the price), -1 (above), NaN before the ATR exists."""
    key = ("st", n, mult)
    c = _cache(fs)
    if key not in c:
        a = atr(fs, n)
        cl = _cl(fs)
        out = [NAN] * fs.n
        up = dn = NAN
        d = 1.0
        for i in range(fs.n):
            if math.isnan(a[i]):
                continue
            hl2 = (float(fs.h[i]) + float(fs.l[i])) / 2
            bu, bd = hl2 - mult * a[i], hl2 + mult * a[i]
            if math.isnan(up):
                up, dn = bu, bd
            else:
                pu, pd = up, dn
                up = max(bu, pu) if cl[i - 1] > pu else bu
                dn = min(bd, pd) if cl[i - 1] < pd else bd
                if d < 0 and cl[i] > pd:
                    d = 1.0
                elif d > 0 and cl[i] < pu:
                    d = -1.0
            out[i] = d
        c[key] = out
    return c[key]


def keltner(fs, n: int, mult: float) -> tuple[list[float], list[float]]:
    key = ("kc", n, mult)
    c = _cache(fs)
    if key not in c:
        mid, a = ema(_cl(fs), n), atr(fs, n)
        c[key] = ([mid[i] + mult * a[i] for i in range(fs.n)], [mid[i] - mult * a[i] for i in range(fs.n)])
    return c[key]


def envelopes(fs, n: int, deviation: float) -> tuple[list[float], list[float]]:
    key = ("env", n, deviation)
    c = _cache(fs)
    if key not in c:
        m = sma(_cl(fs), n)
        c[key] = ([v * (1 + deviation / 100) for v in m], [v * (1 - deviation / 100) for v in m])
    return c[key]


def aroon(fs, n: int) -> tuple[list[float], list[float]]:
    """(Aroon Up, Aroon Down) over the last n + 1 candles; ties go to the most recent extreme."""
    key = ("aroon", n)
    c = _cache(fs)
    if key not in c:
        upv, dnv = [NAN] * fs.n, [NAN] * fs.n
        for i in range(n, fs.n):
            hi_at, lo_at = i - n, i - n
            for q in range(i - n, i + 1):
                if float(fs.h[q]) >= float(fs.h[hi_at]):
                    hi_at = q
                if float(fs.l[q]) <= float(fs.l[lo_at]):
                    lo_at = q
            upv[i] = 100.0 * (n - (i - hi_at)) / n
            dnv[i] = 100.0 * (n - (i - lo_at)) / n
        c[key] = (upv, dnv)
    return c[key]


def demarker(fs, n: int) -> list[float]:
    key = ("dem", n)
    c = _cache(fs)
    if key not in c:
        mx, mn = [NAN] * fs.n, [NAN] * fs.n
        for i in range(1, fs.n):
            mx[i] = max(float(fs.h[i]) - float(fs.h[i - 1]), 0.0)
            mn[i] = max(float(fs.l[i - 1]) - float(fs.l[i]), 0.0)
        out = [NAN] * fs.n
        for i in range(n, fs.n):
            a = b = 0.0
            for q in range(i - n + 1, i + 1):
                a += mx[q]
                b += mn[q]
            a, b = a / n, b / n
            out[i] = 0.5 if a + b == 0 else a / (a + b)
        c[key] = out
    return c[key]


def power(fs, n: int, bulls: bool) -> list[float]:
    """Bulls Power = high - EMA(close, n); Bears Power = low - EMA(close, n)."""
    key = ("power", n, bulls)
    c = _cache(fs)
    if key not in c:
        e = ema(_cl(fs), n)
        c[key] = [(float(fs.h[i]) if bulls else float(fs.l[i])) - e[i] for i in range(fs.n)]
    return c[key]


def roc(fs, n: int) -> list[float]:
    key = ("roc", n)
    c = _cache(fs)
    if key not in c:
        cl = _cl(fs)
        c[key] = [(cl[i] - cl[i - n]) / cl[i - n] * 100 if i >= n and cl[i - n] != 0 else NAN for i in range(fs.n)]
    return c[key]


def osma(fs, fast: int, slow: int, signal: int) -> list[float]:
    key = ("osma", fast, slow, signal)
    c = _cache(fs)
    if key not in c:
        line, sig, _ = ind.macd(fs.c, fast, slow, signal)
        c[key] = [float(line[i]) - float(sig[i]) for i in range(fs.n)]
    return c[key]


# ------------------------------------------------------------------ condition helpers

def _above(x: list[float], i: int, v: float) -> bool:
    return not math.isnan(x[i]) and x[i] > v


def _below(x: list[float], i: int, v: float) -> bool:
    return not math.isnan(x[i]) and x[i] < v


def _cross(x: list[float], i: int, v: float, up: bool) -> bool:
    if i < 1 or _isnan(x[i], x[i - 1]):
        return False
    return x[i - 1] <= v < x[i] if up else x[i - 1] >= v > x[i]


def _rising(x: list[float], i: int, up: bool) -> bool:
    if i < 1 or _isnan(x[i], x[i - 1]):
        return False
    return x[i] > x[i - 1] if up else x[i] < x[i - 1]


def _ac_bars(fs, i: int, up: bool) -> bool:
    """Two bars in a row of the move's colour (Accelerator: green = higher than the bar before)."""
    a = accelerator(fs)
    return _rising(a, i, up) and _rising(a, i - 1, up) if i >= 2 else False


def _aroon(fs, i: int, p: dict, up: bool) -> bool:
    u, d = aroon(fs, p["period"])
    if _isnan(u[i], d[i]):
        return False
    return u[i] >= p["value"] and u[i] > d[i] if up else d[i] >= p["value"] and d[i] > u[i]


def _donchian(fs, i: int, p: dict, up: bool) -> bool:
    """The close breaks out of the channel of the previous `period` candles."""
    n = p["period"]
    if i < n:
        return False
    if up:
        return float(fs.c[i]) > max(float(fs.h[q]) for q in range(i - n, i))
    return float(fs.c[i]) < min(float(fs.l[q]) for q in range(i - n, i))


def _outside(fs, i: int, band: list[float], up: bool) -> bool:
    """The close is beyond the band (above the upper one / below the lower one)."""
    if math.isnan(band[i]):
        return False
    return float(fs.c[i]) > band[i] if up else float(fs.c[i]) < band[i]


def _st(fs, i: int, p: dict) -> list[float]:
    return supertrend(fs, p["period"], p["mult"])


_OSMA = {"fast": 12, "slow": 26, "signal": 9}

# id -> (default params, Arabic, English, fn(fs, i, p))
SPECS: dict[str, tuple] = {
    "cci_above": ({"period": 20, "value": 100}, "CCI ({period}) فوق {value}", "CCI ({period}) above {value}",
                  lambda fs, i, p: _above(cci(fs, p["period"]), i, p["value"])),
    "cci_below": ({"period": 20, "value": -100}, "CCI ({period}) تحت {value}", "CCI ({period}) below {value}",
                  lambda fs, i, p: _below(cci(fs, p["period"]), i, p["value"])),
    "cci_cross_up": ({"period": 20, "value": -100}, "CCI ({period}) يقطع {value} للأعلى", "CCI ({period}) crosses above {value}",
                     lambda fs, i, p: _cross(cci(fs, p["period"]), i, p["value"], True)),
    "cci_cross_down": ({"period": 20, "value": 100}, "CCI ({period}) يقطع {value} للأسفل", "CCI ({period}) crosses below {value}",
                       lambda fs, i, p: _cross(cci(fs, p["period"]), i, p["value"], False)),
    "wpr_above": ({"period": 14, "value": -20}, "ويليامز %R ({period}) فوق {value}", "Williams %R ({period}) above {value}",
                  lambda fs, i, p: _above(williams_r(fs, p["period"]), i, p["value"])),
    "wpr_below": ({"period": 14, "value": -80}, "ويليامز %R ({period}) تحت {value}", "Williams %R ({period}) below {value}",
                  lambda fs, i, p: _below(williams_r(fs, p["period"]), i, p["value"])),
    "ao_bull": ({}, "Awesome فوق الصفر وعموده أخضر", "Awesome Oscillator above zero, green bar",
                lambda fs, i, p: _above(awesome(fs), i, 0.0) and _rising(awesome(fs), i, True)),
    "ao_bear": ({}, "Awesome تحت الصفر وعموده أحمر", "Awesome Oscillator below zero, red bar",
                lambda fs, i, p: _below(awesome(fs), i, 0.0) and _rising(awesome(fs), i, False)),
    "ao_cross_up": ({}, "Awesome يقطع الصفر للأعلى", "Awesome Oscillator crosses above zero",
                    lambda fs, i, p: _cross(awesome(fs), i, 0.0, True)),
    "ao_cross_down": ({}, "Awesome يقطع الصفر للأسفل", "Awesome Oscillator crosses below zero",
                      lambda fs, i, p: _cross(awesome(fs), i, 0.0, False)),
    "ac_bull": ({}, "Accelerator عمودان أخضران", "Accelerator Oscillator two green bars",
                lambda fs, i, p: _ac_bars(fs, i, True)),
    "ac_bear": ({}, "Accelerator عمودان أحمران", "Accelerator Oscillator two red bars",
                lambda fs, i, p: _ac_bars(fs, i, False)),
    "supertrend_up": ({"period": 10, "mult": 3.0}, "SuperTrend ({period}، {mult}) صاعد", "SuperTrend ({period}, {mult}) up",
                      lambda fs, i, p: _st(fs, i, p)[i] == 1.0),
    "supertrend_down": ({"period": 10, "mult": 3.0}, "SuperTrend ({period}، {mult}) هابط", "SuperTrend ({period}, {mult}) down",
                        lambda fs, i, p: _st(fs, i, p)[i] == -1.0),
    "supertrend_flip_up": ({"period": 10, "mult": 3.0}, "SuperTrend ({period}، {mult}) انقلب صاعداً",
                           "SuperTrend ({period}, {mult}) flips up",
                           lambda fs, i, p: i > 0 and _st(fs, i, p)[i] == 1.0 and _st(fs, i, p)[i - 1] == -1.0),
    "supertrend_flip_down": ({"period": 10, "mult": 3.0}, "SuperTrend ({period}، {mult}) انقلب هابطاً",
                             "SuperTrend ({period}, {mult}) flips down",
                             lambda fs, i, p: i > 0 and _st(fs, i, p)[i] == -1.0 and _st(fs, i, p)[i - 1] == 1.0),
    "keltner_above": ({"period": 20, "mult": 2.0}, "إغلاق فوق قناة كيلتنر ({period}، {mult})", "close above the Keltner Channel ({period}, {mult})",
                      lambda fs, i, p: _outside(fs, i, keltner(fs, p["period"], p["mult"])[0], True)),
    "keltner_below": ({"period": 20, "mult": 2.0}, "إغلاق تحت قناة كيلتنر ({period}، {mult})", "close below the Keltner Channel ({period}, {mult})",
                      lambda fs, i, p: _outside(fs, i, keltner(fs, p["period"], p["mult"])[1], False)),
    "donchian_break_up": ({"period": 20}, "اختراق قناة دونشيان ({period}) للأعلى", "breakout above the Donchian Channel ({period})",
                          lambda fs, i, p: _donchian(fs, i, p, True)),
    "donchian_break_down": ({"period": 20}, "كسر قناة دونشيان ({period}) للأسفل", "breakdown below the Donchian Channel ({period})",
                            lambda fs, i, p: _donchian(fs, i, p, False)),
    "envelope_above": ({"period": 14, "deviation": 0.1}, "إغلاق فوق الغلاف العلوي ({period}، {deviation}%)",
                       "close above the upper envelope ({period}, {deviation}%)",
                       lambda fs, i, p: _outside(fs, i, envelopes(fs, p["period"], p["deviation"])[0], True)),
    "envelope_below": ({"period": 14, "deviation": 0.1}, "إغلاق تحت الغلاف السفلي ({period}، {deviation}%)",
                       "close below the lower envelope ({period}, {deviation}%)",
                       lambda fs, i, p: _outside(fs, i, envelopes(fs, p["period"], p["deviation"])[1], False)),
    "aroon_bull": ({"period": 14, "value": 70}, "Aroon ({period}): الصاعد ≥ {value} وفوق الهابط", "Aroon ({period}) Up >= {value} and above Down",
                   lambda fs, i, p: _aroon(fs, i, p, True)),
    "aroon_bear": ({"period": 14, "value": 70}, "Aroon ({period}): الهابط ≥ {value} وفوق الصاعد", "Aroon ({period}) Down >= {value} and above Up",
                   lambda fs, i, p: _aroon(fs, i, p, False)),
    "demarker_above": ({"period": 14, "value": 0.7}, "DeMarker ({period}) فوق {value}", "DeMarker ({period}) above {value}",
                       lambda fs, i, p: _above(demarker(fs, p["period"]), i, p["value"])),
    "demarker_below": ({"period": 14, "value": 0.3}, "DeMarker ({period}) تحت {value}", "DeMarker ({period}) below {value}",
                       lambda fs, i, p: _below(demarker(fs, p["period"]), i, p["value"])),
    "bulls_power_above_zero": ({"period": 13}, "قوة الثيران ({period}) فوق الصفر", "Bulls Power ({period}) above zero",
                               lambda fs, i, p: _above(power(fs, p["period"], True), i, 0.0)),
    "bulls_power_falling": ({"period": 13}, "قوة الثيران ({period}) موجبة وتهبط", "Bulls Power ({period}) positive and falling",
                            lambda fs, i, p: _above(power(fs, p["period"], True), i, 0.0) and _rising(power(fs, p["period"], True), i, False)),
    "bears_power_below_zero": ({"period": 13}, "قوة الدببة ({period}) تحت الصفر", "Bears Power ({period}) below zero",
                               lambda fs, i, p: _below(power(fs, p["period"], False), i, 0.0)),
    "bears_power_rising": ({"period": 13}, "قوة الدببة ({period}) سالبة وتصعد", "Bears Power ({period}) negative and rising",
                           lambda fs, i, p: _below(power(fs, p["period"], False), i, 0.0) and _rising(power(fs, p["period"], False), i, True)),
    "roc_above": ({"period": 12, "value": 0}, "معدل التغير ({period}) فوق {value}", "Rate of Change ({period}) above {value}",
                  lambda fs, i, p: _above(roc(fs, p["period"]), i, p["value"])),
    "roc_below": ({"period": 12, "value": 0}, "معدل التغير ({period}) تحت {value}", "Rate of Change ({period}) below {value}",
                  lambda fs, i, p: _below(roc(fs, p["period"]), i, p["value"])),
    "osma_above_zero": (dict(_OSMA), "OsMA ({fast},{slow},{signal}) فوق الصفر", "OsMA ({fast},{slow},{signal}) above zero",
                        lambda fs, i, p: _above(osma(fs, p["fast"], p["slow"], p["signal"]), i, 0.0)),
    "osma_below_zero": (dict(_OSMA), "OsMA ({fast},{slow},{signal}) تحت الصفر", "OsMA ({fast},{slow},{signal}) below zero",
                        lambda fs, i, p: _below(osma(fs, p["fast"], p["slow"], p["signal"]), i, 0.0)),
    "osma_rising": (dict(_OSMA), "OsMA ({fast},{slow},{signal}) يصعد", "OsMA ({fast},{slow},{signal}) rising",
                    lambda fs, i, p: _rising(osma(fs, p["fast"], p["slow"], p["signal"]), i, True)),
    "osma_falling": (dict(_OSMA), "OsMA ({fast},{slow},{signal}) يهبط", "OsMA ({fast},{slow},{signal}) falling",
                     lambda fs, i, p: _rising(osma(fs, p["fast"], p["slow"], p["signal"]), i, False)),
}


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and not math.isnan(float(v))


def check(cid: str, p: dict) -> None:
    """Raises ValueError for settings outside sensible ranges."""
    if cid not in SPECS:
        return
    for k in ("period", "fast", "slow", "signal"):
        if k in p and not (isinstance(p[k], int) and not isinstance(p[k], bool) and 1 <= p[k] <= 300):
            raise ValueError(f"{k} must be a whole number 1..300")
    if "fast" in p and not p["fast"] < p["slow"]:
        raise ValueError("fast must be lower than slow")
    if "value" in p and not (_num(p["value"]) and -1000 <= p["value"] <= 1000):
        raise ValueError("value must be -1000..1000")
    if "mult" in p and not (_num(p["mult"]) and 0.1 <= p["mult"] <= 10):
        raise ValueError("mult must be 0.1..10")
    if "deviation" in p and not (_num(p["deviation"]) and 0 < p["deviation"] <= 20):
        raise ValueError("deviation must be above 0 and at most 20 (%)")


def catalog_entries() -> dict:
    return {cid: {"params": dict(p), "ar": ar, "en": en, "fn": fn} for cid, (p, ar, en, fn) in SPECS.items()}
