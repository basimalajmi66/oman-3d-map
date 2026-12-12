"""Pocket Option indicators: hand-checked values and validation (the Dart twin is checked by the parity test)."""

import math

import numpy as np
import pytest

from uata.strategy import conditions as cd
from uata.strategy import po_indicators as po
from uata.strategy.features import FeatureSet


def _fs(c, spread=0.5):
    c = np.asarray(c, float)
    o = np.r_[c[0], c[:-1]]
    return FeatureSet(o, np.maximum(o, c) + spread, np.minimum(o, c) - spread, c)


def test_williams_r_and_roc_by_hand():
    fs = _fs([10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24])
    w = po.williams_r(fs, 14)
    hh, ll = max(fs.h[1:15]), min(fs.l[1:15])
    assert math.isclose(w[14], (hh - fs.c[14]) / (hh - ll) * -100)
    assert math.isnan(w[12])
    r = po.roc(fs, 4)
    assert math.isclose(r[14], (24 - 20) / 20 * 100)


def test_aroon_and_donchian_on_a_steady_rise():
    fs = _fs(list(range(100, 160)))
    up, dn = po.aroon(fs, 14)
    assert up[-1] == 100.0 and dn[-1] == 0.0  # the high is the last candle, the low 14 candles back
    v = cd.validate({"id": "aroon_bull"})
    assert cd.holds(fs, fs.n - 1, v) and not cd.holds(fs, fs.n - 1, cd.validate({"id": "aroon_bear"}))
    assert cd.holds(fs, fs.n - 1, cd.validate({"id": "donchian_break_up"}))


def test_supertrend_follows_a_trend_and_flips_once():
    c = list(np.linspace(100, 130, 60)) + list(np.linspace(130, 95, 60))
    fs = _fs(c)
    d = po.supertrend(fs, 10, 3.0)
    assert d[55] == 1.0 and d[-1] == -1.0
    flips = [i for i in range(1, fs.n) if not math.isnan(d[i - 1]) and d[i] != d[i - 1]]
    assert len(flips) == 1


def test_cci_is_zero_on_a_flat_market_and_settings_are_checked():
    fs = _fs([100.0] * 40, spread=0)
    assert po.cci(fs, 20)[-1] == 0.0
    assert po.demarker(fs, 14)[-1] == 0.5
    with pytest.raises(ValueError):
        cd.validate({"id": "osma_rising", "fast": 26, "slow": 12})
    with pytest.raises(ValueError):
        cd.validate({"id": "supertrend_up", "mult": 0})
    assert cd.describe(cd.validate({"id": "keltner_below"}), "ar") == "إغلاق تحت قناة كيلتنر (20، 2.0)"
