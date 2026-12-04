"""Indicators with user-chosen settings, for strategies that name them (e.g. "Alligator 16/7, 9/6, 5/4",
"Momentum 11", "MACD 11"). Computed on demand and cached on the FeatureSet; strictly causal (value i uses data up to i).

Mirrored operation for operation in app/lib/engine/strategy/custom_indicators.dart (sums are plain sequential loops so
both engines give identical numbers); the parity test compares the conditions on every bar.
"""

from __future__ import annotations

import math

from uata.analysis import indicators as ind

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
