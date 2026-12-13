"""Indicators with user-chosen settings, for strategies that name them (e.g. "Alligator 16/7, 9/6, 5/4",
"Momentum 11", "MACD 11"). Computed on demand and cached on the FeatureSet; strictly causal (value i uses data up to i).

Mirrored operation for operation in app/lib/engine/strategy/custom_indicators.dart (sums are plain sequential loops so
both engines give identical numbers); the parity test compares the conditions on every bar.
"""

from __future__ import annotations

import math

from uata.analysis import indicators as ind
from uata.strategy import po_indicators as po

NAN = float("nan")


def _cache(fs) -> dict:
    return fs.__dict__.setdefault("_custom_cache", {})


def smma(x: list[float], n: int) -> list[float]:
    """Smoothed moving average (the Alligator's average): the first value is the plain mean of n values, then
    (previous * (n - 1) + value) / n."""
    out = [NAN] * len(x)
    if len(x) < n:
        return out
    s = 0.0
    for v in x[:n]:
        s += v
    out[n - 1] = s / n
    for i in range(n, len(x)):
        out[i] = (out[i - 1] * (n - 1) + x[i]) / n
    return out


def alligator(fs, jaw: int, jaw_shift: int, teeth: int, teeth_shift: int, lips: int, lips_shift: int):
    """(jaw, teeth, lips): SMMAs of the median price, each drawn `shift` candles to the right — so the value at
    candle i is the average computed at candle i - shift (causal)."""
    key = ("alligator", jaw, jaw_shift, teeth, teeth_shift, lips, lips_shift)
    c = _cache(fs)
    if key not in c:
        med = [(float(fs.h[i]) + float(fs.l[i])) / 2 for i in range(fs.n)]

        def line(n: int, shift: int) -> list[float]:
            s = smma(med, n)
            return [s[i - shift] if i - shift >= 0 else NAN for i in range(fs.n)]

        c[key] = (line(jaw, jaw_shift), line(teeth, teeth_shift), line(lips, lips_shift))
    return c[key]


def momentum(fs, period: int) -> list[float]:
    """Momentum: close minus the close `period` candles before."""
    key = ("momentum", period)
    c = _cache(fs)
    if key not in c:
        cl = [float(v) for v in fs.c]
        c[key] = [cl[i] - cl[i - period] if i >= period else NAN for i in range(fs.n)]
    return c[key]


def macd(fs, fast: int, slow: int, signal: int):
    key = ("macd", fast, slow, signal)
    c = _cache(fs)
    if key not in c:
        line, sig, _ = ind.macd(fs.c, fast, slow, signal)
        c[key] = ([float(v) for v in line], [float(v) for v in sig])
    return c[key]


def _nan(*v: float) -> bool:
    return any(math.isnan(x) for x in v)


def alligator_dir(fs, i: int, p: dict, down: bool) -> bool:
    """The three lines in order in the move's direction (down: lips < teeth < jaw) and all three moving that way."""
    if i < 1:
        return False
    j, t, li = alligator(fs, p["jaw"], p["jaw_shift"], p["teeth"], p["teeth_shift"], p["lips"], p["lips_shift"])
    if _nan(j[i], t[i], li[i], j[i - 1], t[i - 1], li[i - 1]):
        return False
    if down:
        return li[i] < t[i] < j[i] and j[i] < j[i - 1] and t[i] < t[i - 1] and li[i] < li[i - 1]
    return li[i] > t[i] > j[i] and j[i] > j[i - 1] and t[i] > t[i - 1] and li[i] > li[i - 1]


def momentum_bars(fs, i: int, p: dict, down: bool) -> bool:
    """Momentum below zero and falling now (down), and most of the last `window` bars red (lower than the bar
    before) — selling pressure dominant, no bullish momentum appearing."""
    m = momentum(fs, p["period"])
    w = p["window"]
    if i < w or _nan(*m[i - w:i + 1]):
        return False
    falls = sum(1 for q in range(i - w + 1, i + 1) if (m[q] < m[q - 1] if down else m[q] > m[q - 1]))
    if down:
        return m[i] < 0 and m[i] < m[i - 1] and falls >= w // 2 + 1
    return m[i] > 0 and m[i] > m[i - 1] and falls >= w // 2 + 1


def macd_side(fs, i: int, p: dict, below: bool) -> bool:
    """The MACD line crossed the signal line (below / above) within the last `within` candles and is still there."""
    line, sig = macd(fs, p["fast"], p["slow"], p["signal"])
    w = p["within"]
    if i < w or _nan(line[i], sig[i]):
        return False
    if (line[i] >= sig[i]) if below else (line[i] <= sig[i]):
        return False
    for q in range(i - w + 1, i + 1):
        if _nan(line[q - 1], sig[q - 1], line[q], sig[q]):
            continue
        if below and line[q - 1] >= sig[q - 1] and line[q] < sig[q]:
            return True
        if not below and line[q - 1] <= sig[q - 1] and line[q] > sig[q]:
            return True
    return False


# ---- Moving average + Parabolic SAR + Fractals (the user's trend-following strategy) ----
# The moving average is the "white line", the Parabolic SAR the "yellow dots", the fractals the confirmed swing pivots
# (2 candles on each side, as the FeatureSet already finds them: a pivot is used only once j + 2 <= i).


def ma_line(fs, kind: str, period: int) -> list[float]:
    key = ("ma", kind, period)
    c = _cache(fs)
    if key not in c:
        f = ind.ema if kind == "ema" else ind.sma
        c[key] = [float(v) for v in f(fs.c, period)]
    return c[key]


def sar_values(fs, step: float, mx: float) -> tuple[list[float], list[float]]:
    """(SAR value, direction) with the user's acceleration settings."""
    key = ("sar", step, mx)
    c = _cache(fs)
    if key not in c:
        v, d = ind.psar(fs.h, fs.l, step, mx)
        c[key] = ([float(x) for x in v], [float(x) for x in d])
    return c[key]


def sar_dir(fs, step: float, mx: float) -> list[float]:
    return sar_values(fs, step, mx)[1]


def sar_trend(fs, i: int, p: dict, up: bool) -> bool:
    """Buy: at least `dots` dots below the price since the last flip, the last `dots` of them rising (sloping up).
    Sell: at least `dots` dots above the price, the last `dots` falling."""
    v, d = sar_values(fs, p["step"], p["max"])
    want = 1.0 if up else -1.0
    n = p["dots"]
    if i < n:
        return False
    for q in range(i - n + 1, i + 1):
        if d[q] != want or _nan(v[q]):
            return False
    for q in range(i - n + 2, i + 1):
        if not (v[q] > v[q - 1] if up else v[q] < v[q - 1]):
            return False
    return True


def _green(fs, q: int) -> bool:
    return float(fs.c[q]) > float(fs.o[q])


def _red(fs, q: int) -> bool:
    return float(fs.c[q]) < float(fs.o[q])


def _above(fs, ma: list[float], q: int, up: bool) -> bool:
    """The candle's close (its body) is on the trade's side of the line."""
    return float(fs.c[q]) > ma[q] if up else float(fs.c[q]) < ma[q]


def _sloped(ma: list[float], i: int, bars: int, up: bool) -> bool:
    if i < bars or _nan(ma[i], ma[i - bars]):
        return False
    return ma[i] > ma[i - bars] if up else ma[i] < ma[i - bars]


def _opposite_fractal(fs, q: int, up: bool) -> float | None:
    """The most recent fractal on the other side, confirmed at bar q: the last low fractal for a buy, high for a sell."""
    js = fs._confirmed(fs.piv_lo if up else fs.piv_hi, q, 1)
    if not js:
        return None
    return float(fs.l[js[-1]]) if up else float(fs.h[js[-1]])


def _cancelled(fs, q: int, up: bool) -> bool:
    """The idea is cancelled at bar q when the price closes beyond the most recent opposite fractal."""
    f = _opposite_fractal(fs, q - 1, up) if q >= 1 else None
    if f is None:
        return False
    return float(fs.c[q]) < f if up else float(fs.c[q]) > f


def ma_retest(fs, i: int, p: dict, up: bool) -> bool:
    """Setup 1 — breakout of the line, then the first return that touches it, then the first candle of the trade's
    colour (buy: a green candle's body closes above the line (breakout), the SAR dots flip below the candles within
    `flip` candles of it and stay there, the line slopes up; within `within` candles the price comes back and its low
    touches the line while closing above it; the first green candle closing at or after that touch is the signal).
    Cancelled by a close on the other side of the line, the dots flipping against the trade, or a close beyond the most
    recent opposite fractal."""
    ma = ma_line(fs, p["ma"], p["period"])
    sd = sar_dir(fs, p["step"], p["max"])
    want = 1.0 if up else -1.0
    if i < 2 or _nan(ma[i]) or not (_green(fs, i) if up else _red(fs, i)) or not _above(fs, ma, i, up):
        return False
    if not _sloped(ma, i, p["slope"], up) or sd[i] != want:
        return False
    for b in range(i - 1, max(1, i - p["within"]) - 1, -1):  # the most recent breakout first
        if _nan(ma[b], ma[b - 1]):
            break
        broke = (_green(fs, b) if up else _red(fs, b)) and _above(fs, ma, b, up) and not _above(fs, ma, b - 1, up)
        if not broke:
            if not _above(fs, ma, b, up):
                return False  # a close on the other side of the line since: no breakout in the window
            continue
        # the dots flipped to the trade's side within `flip` candles of the breakout, and never flipped back since
        flips = [q for q in range(max(1, b - p["flip"]), min(i, b + p["flip"]) + 1) if sd[q] == want and sd[q - 1] != want]
        if not flips or any(sd[q] != want for q in range(flips[0], i + 1)):
            return False
        touch = None
        for q in range(b + 1, i + 1):
            if not _above(fs, ma, q, up) or _cancelled(fs, q, up):
                return False
            hit = float(fs.l[q]) <= ma[q] if up else float(fs.h[q]) >= ma[q]
            if touch is None and not hit:
                continue
            if touch is None:
                touch = q
            if q < i and (_green(fs, q) if up else _red(fs, q)):
                return False  # the signal candle came earlier: no late signal
        return touch is not None
    return False


def ma_pullback(fs, i: int, p: dict, up: bool) -> bool:
    """Setup 2 — pullback in a trend (buy: the `trend` candles before the pullback closed above an upward-sloping line,
    the dots below the candles; then 1..`pull` red candles toward the line, all still closing above it; the green
    candle that closes after them is the signal). Sell is the mirror."""
    ma = ma_line(fs, p["ma"], p["period"])
    sd = sar_dir(fs, p["step"], p["max"])
    want = 1.0 if up else -1.0
    if i < 2 or _nan(ma[i]) or not (_green(fs, i) if up else _red(fs, i)) or not _above(fs, ma, i, up):
        return False
    if not _sloped(ma, i, p["slope"], up):
        return False
    k = 0
    while k < i and (_red(fs, i - 1 - k) if up else _green(fs, i - 1 - k)):
        k += 1
    if not 1 <= k <= p["pull"]:
        return False
    start = i - k - p["trend"]
    if start < 0:
        return False
    for q in range(start, i + 1):
        if _nan(ma[q]) or not _above(fs, ma, q, up) or sd[q] != want:
            return False
    return True


def fractal_break(fs, i: int, up: bool, k: int = 2) -> bool:
    """The price has closed beyond the most recent fractal on the trade's side (buy: above the last high fractal).
    k: candles on each side of a fractal (Pocket Option's "period"; 2 = the usual Bill Williams fractal)."""
    js = po.confirmed(fs, k, up, i, 1)
    if not js:
        return False
    j = js[-1]
    lvl = float(fs.h[j]) if up else float(fs.l[j])
    return any((float(fs.c[q]) > lvl) if up else (float(fs.c[q]) < lvl) for q in range(j + 1, i + 1))


def fractal_room(fs, i: int, p: dict, up: bool) -> bool:
    """No recent fractal high (buy) / low (sell) within `atr` ATR beyond the close: the price is not pressed against a
    previous high or low in the trade's direction."""
    a = float(fs.atr[i])
    if _nan(a):
        return False
    c = float(fs.c[i])
    for j in po.confirmed(fs, p.get("period", 2), up, i, 10):
        d = float(fs.h[j]) - c if up else c - float(fs.l[j])
        if 0 <= d <= p["atr"] * a:
            return False
    return True


def ma_flat(fs, i: int, p: dict) -> bool:
    """The line is flat (moved less than `atr` ATR over `slope` candles) or the closes crossed it `crosses` times or
    more in the last `window` candles."""
    ma = ma_line(fs, p["ma"], p["period"])
    a = float(fs.atr[i])
    if i < max(p["slope"], p["window"]) or _nan(a, ma[i], ma[i - p["slope"]]):
        return False
    if abs(ma[i] - ma[i - p["slope"]]) < p["atr"] * a:
        return True
    n = 0
    for q in range(i - p["window"] + 1, i + 1):
        if _nan(ma[q], ma[q - 1]):
            continue
        if (float(fs.c[q]) > ma[q]) != (float(fs.c[q - 1]) > ma[q - 1]):
            n += 1
    return n >= p["crosses"]


def sar_choppy(fs, i: int, p: dict) -> bool:
    """The dots flipped sides `flips` times or more in the last `window` candles."""
    sd = sar_dir(fs, p["step"], p["max"])
    if i < p["window"]:
        return False
    n = sum(1 for q in range(i - p["window"] + 1, i + 1) if not _nan(sd[q], sd[q - 1]) and sd[q] != sd[q - 1])
    return n >= p["flips"]


def big_candle(fs, i: int, p: dict) -> bool:
    """One of the last two candles has a body more than `mult` times the average body of the `lookback` before them."""
    lb = p["lookback"]
    if i < lb + 2:
        return False
    avg = 0.0
    for q in range(i - 1 - lb, i - 1):
        avg += abs(float(fs.c[q]) - float(fs.o[q]))
    avg /= lb
    return avg > 0 and any(abs(float(fs.c[q]) - float(fs.o[q])) > p["mult"] * avg for q in (i - 1, i))


def ma_far(fs, i: int, p: dict) -> bool:
    """The close is more than `atr` ATR away from the line (stretched)."""
    ma = ma_line(fs, p["ma"], p["period"])
    a = float(fs.atr[i])
    if _nan(a, ma[i]):
        return False
    return abs(float(fs.c[i]) - ma[i]) > p["atr"] * a
