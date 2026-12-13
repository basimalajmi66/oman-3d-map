/// Pocket Option indicators (batches 1 to 3) — port of strategy/po_indicators.py, operation for operation (plain
/// sequential loops), checked by the parity test. Strictly causal: values at bar i use data up to i only.
library;

import 'dart:math' as math;

import '../analysis/indicators.dart' as ind;
import 'features.dart';

const _nan = double.nan;

Map<String, Object> _cache(FeatureSet fs) => fs.custom;

double _d(Object? v) => (v as num).toDouble();
int _i(Object? v) => (v as num).toInt();

List<double> _cl(FeatureSet fs) => fs.c;

List<double> sma(List<double> x, int n) {
  final out = List<double>.filled(x.length, _nan);
  for (var i = n - 1; i < x.length; i++) {
    var s = 0.0;
    for (var q = i - n + 1; q <= i; q++) {
      s += x[q];
    }
    out[i] = s / n;
  }
  return out;
}

List<double> ema(List<double> x, int n) {
  final out = List<double>.filled(x.length, _nan);
  var start = -1;
  for (var q = 0; q < x.length; q++) {
    if (!x[q].isNaN) {
      start = q;
      break;
    }
  }
  if (start < 0 || x.length - start < n) return out;
  var s = 0.0;
  for (var q = start; q < start + n; q++) {
    s += x[q];
  }
  out[start + n - 1] = s / n;
  final k = 2.0 / (n + 1);
  for (var i = start + n; i < x.length; i++) {
    out[i] = x[i] * k + out[i - 1] * (1 - k);
  }
  return out;
}

List<double> atr(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_atr:$n', () {
      final h = fs.h, lo = fs.l, cl = fs.c;
      final tr = [
        h[0] - lo[0],
        for (var i = 1; i < fs.n; i++)
          [h[i] - lo[i], (h[i] - cl[i - 1]).abs(), (lo[i] - cl[i - 1]).abs()].reduce((a, b) => a > b ? a : b),
      ];
      final out = List<double>.filled(fs.n, _nan);
      if (fs.n >= n) {
        var s = 0.0;
        for (var q = 0; q < n; q++) {
          s += tr[q];
        }
        out[n - 1] = s / n;
        for (var i = n; i < fs.n; i++) {
          out[i] = (out[i - 1] * (n - 1) + tr[i]) / n;
        }
      }
      return out;
    }) as List<double>;

// ------------------------------------------------------------------ series

List<double> cci(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_cci:$n', () {
      final tp = [for (var i = 0; i < fs.n; i++) (fs.h[i] + fs.l[i] + fs.c[i]) / 3];
      final m = sma(tp, n);
      final out = List<double>.filled(fs.n, _nan);
      for (var i = n - 1; i < fs.n; i++) {
        var d = 0.0;
        for (var q = i - n + 1; q <= i; q++) {
          d += (tp[q] - m[i]).abs();
        }
        d /= n;
        out[i] = d == 0 ? 0.0 : (tp[i] - m[i]) / (0.015 * d);
      }
      return out;
    }) as List<double>;

List<double> williamsR(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_wpr:$n', () {
      final out = List<double>.filled(fs.n, _nan);
      for (var i = n - 1; i < fs.n; i++) {
        var hh = fs.h[i - n + 1], ll = fs.l[i - n + 1];
        for (var q = i - n + 1; q <= i; q++) {
          if (fs.h[q] > hh) hh = fs.h[q];
          if (fs.l[q] < ll) ll = fs.l[q];
        }
        out[i] = hh == ll ? -50.0 : (hh - fs.c[i]) / (hh - ll) * -100;
      }
      return out;
    }) as List<double>;

List<double> awesome(FeatureSet fs, [int fast = 5, int slow = 34]) => _cache(fs).putIfAbsent('po_ao:$fast:$slow', () {
      final med = [for (var i = 0; i < fs.n; i++) (fs.h[i] + fs.l[i]) / 2];
      final a = sma(med, fast), b = sma(med, slow);
      return [for (var i = 0; i < fs.n; i++) a[i] - b[i]];
    }) as List<double>;

List<double> accelerator(FeatureSet fs, [int fast = 5, int slow = 34, int smooth = 5]) =>
    _cache(fs).putIfAbsent('po_ac:$fast:$slow:$smooth', () {
      final ao = awesome(fs, fast, slow);
      final out = List<double>.filled(fs.n, _nan);
      for (var i = 0; i < fs.n; i++) {
        if (i < smooth - 1) continue;
        var ok = true;
        for (var q = i - smooth + 1; q <= i; q++) {
          if (ao[q].isNaN) ok = false;
        }
        if (!ok) continue;
        var s = 0.0;
        for (var q = i - smooth + 1; q <= i; q++) {
          s += ao[q];
        }
        out[i] = ao[i] - s / smooth;
      }
      return out;
    }) as List<double>;

List<double> supertrend(FeatureSet fs, int n, double mult) => _cache(fs).putIfAbsent('po_st:$n:$mult', () {
      final a = atr(fs, n);
      final cl = _cl(fs);
      final out = List<double>.filled(fs.n, _nan);
      var up = _nan, dn = _nan, d = 1.0;
      for (var i = 0; i < fs.n; i++) {
        if (a[i].isNaN) continue;
        final hl2 = (fs.h[i] + fs.l[i]) / 2;
        final bu = hl2 - mult * a[i], bd = hl2 + mult * a[i];
        if (up.isNaN) {
          up = bu;
          dn = bd;
        } else {
          final pu = up, pd = dn;
          up = cl[i - 1] > pu ? (bu > pu ? bu : pu) : bu;
          dn = cl[i - 1] < pd ? (bd < pd ? bd : pd) : bd;
          if (d < 0 && cl[i] > pd) {
            d = 1.0;
          } else if (d > 0 && cl[i] < pu) {
            d = -1.0;
          }
        }
        out[i] = d;
      }
      return out;
    }) as List<double>;

(List<double>, List<double>) keltner(FeatureSet fs, int n, double mult) => _cache(fs).putIfAbsent('po_kc:$n:$mult', () {
      final mid = ema(_cl(fs), n), a = atr(fs, n);
      return ([for (var i = 0; i < fs.n; i++) mid[i] + mult * a[i]], [for (var i = 0; i < fs.n; i++) mid[i] - mult * a[i]]);
    }) as (List<double>, List<double>);

(List<double>, List<double>) envelopes(FeatureSet fs, int n, double deviation) =>
    _cache(fs).putIfAbsent('po_env:$n:$deviation', () {
      final m = sma(_cl(fs), n);
      return ([for (final v in m) v * (1 + deviation / 100)], [for (final v in m) v * (1 - deviation / 100)]);
    }) as (List<double>, List<double>);

(List<double>, List<double>) aroon(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_aroon:$n', () {
      final upv = List<double>.filled(fs.n, _nan), dnv = List<double>.filled(fs.n, _nan);
      for (var i = n; i < fs.n; i++) {
        var hiAt = i - n, loAt = i - n;
        for (var q = i - n; q <= i; q++) {
          if (fs.h[q] >= fs.h[hiAt]) hiAt = q;
          if (fs.l[q] <= fs.l[loAt]) loAt = q;
        }
        upv[i] = 100.0 * (n - (i - hiAt)) / n;
        dnv[i] = 100.0 * (n - (i - loAt)) / n;
      }
      return (upv, dnv);
    }) as (List<double>, List<double>);

List<double> demarker(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_dem:$n', () {
      final mx = List<double>.filled(fs.n, _nan), mn = List<double>.filled(fs.n, _nan);
      for (var i = 1; i < fs.n; i++) {
        final a = fs.h[i] - fs.h[i - 1], b = fs.l[i - 1] - fs.l[i];
        mx[i] = a > 0.0 ? a : 0.0;
        mn[i] = b > 0.0 ? b : 0.0;
      }
      final out = List<double>.filled(fs.n, _nan);
      for (var i = n; i < fs.n; i++) {
        var a = 0.0, b = 0.0;
        for (var q = i - n + 1; q <= i; q++) {
          a += mx[q];
          b += mn[q];
        }
        a = a / n;
        b = b / n;
        out[i] = a + b == 0 ? 0.5 : a / (a + b);
      }
      return out;
    }) as List<double>;

List<double> power(FeatureSet fs, int n, bool bulls) => _cache(fs).putIfAbsent('po_power:$n:$bulls', () {
      final e = ema(_cl(fs), n);
      return [for (var i = 0; i < fs.n; i++) (bulls ? fs.h[i] : fs.l[i]) - e[i]];
    }) as List<double>;

List<double> roc(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_roc:$n', () {
      final cl = _cl(fs);
      return [for (var i = 0; i < fs.n; i++) i >= n && cl[i - n] != 0 ? (cl[i] - cl[i - n]) / cl[i - n] * 100 : _nan];
    }) as List<double>;

List<double> osma(FeatureSet fs, int fast, int slow, int signal) => _cache(fs).putIfAbsent('po_osma:$fast:$slow:$signal', () {
      final m = ind.macd(fs.c, fast: fast, slow: slow, signal: signal);
      return [for (var i = 0; i < fs.n; i++) m.line[i] - m.signal[i]];
    }) as List<double>;

// ------------------------------------------------------------------ condition helpers

// ------------------------------------------------------------------ batch 3

bool _nanAny(List<double> x, int from, int to) {
  for (var q = from; q <= to; q++) {
    if (x[q].isNaN) return true;
  }
  return false;
}

double _max(double a, double b) => a > b ? a : b;
double _min(double a, double b) => a < b ? a : b;

(List<double>, List<double>) vortex(FeatureSet fs, int n) => _cache(fs).putIfAbsent('po_vortex:$n', () {
      final h = fs.h, lo = fs.l, cl = fs.c;
      final vp = List<double>.filled(fs.n, _nan), vm = List<double>.filled(fs.n, _nan);
      for (var i = n; i < fs.n; i++) {
        var a = 0.0, b = 0.0, t = 0.0;
        for (var q = i - n + 1; q <= i; q++) {
          a += (h[q] - lo[q - 1]).abs();
          b += (lo[q] - h[q - 1]).abs();
          t += _max(_max(h[q] - lo[q], (h[q] - cl[q - 1]).abs()), (lo[q] - cl[q - 1]).abs());
        }
        if (t > 0) {
          vp[i] = a / t;
          vm[i] = b / t;
        }
      }
      return (vp, vm);
    }) as (List<double>, List<double>);

double _stochStep(List<double> x, int i, int n, double prev) {
  var lo = x[i - n + 1], hi = x[i - n + 1];
  for (var q = i - n + 1; q <= i; q++) {
    lo = _min(lo, x[q]);
    hi = _max(hi, x[q]);
  }
  if (hi > lo) return (x[i] - lo) / (hi - lo) * 100;
  return prev.isNaN ? 0.0 : prev;
}

/// Schaff Trend Cycle: a double-smoothed stochastic of the MACD line (0..100).
List<double> schaff(FeatureSet fs, int fast, int slow, int cycle, [double factor = 0.5]) =>
    _cache(fs).putIfAbsent('po_stc:$fast:$slow:$cycle:$factor', () {
      final cl = _cl(fs);
      final ef = ema(cl, fast), es = ema(cl, slow);
      final m = [for (var i = 0; i < fs.n; i++) ef[i] - es[i]];
      final d1 = List<double>.filled(fs.n, _nan), out = List<double>.filled(fs.n, _nan);
      var k1 = _nan, k2 = _nan;
      for (var i = 0; i < fs.n; i++) {
        if (i < cycle - 1 || _nanAny(m, i - cycle + 1, i)) continue;
        k1 = _stochStep(m, i, cycle, k1);
        d1[i] = d1[i - 1].isNaN ? k1 : d1[i - 1] + factor * (k1 - d1[i - 1]);
        if (_nanAny(d1, i - cycle + 1, i)) continue;
        k2 = _stochStep(d1, i, cycle, k2);
        out[i] = out[i - 1].isNaN ? k2 : out[i - 1] + factor * (k2 - out[i - 1]);
      }
      return out;
    }) as List<double>;

double _mid(FeatureSet fs, int n, int i) {
  if (i < n - 1) return _nan;
  var hi = fs.h[i - n + 1], lo = fs.l[i - n + 1];
  for (var q = i - n + 1; q <= i; q++) {
    hi = _max(hi, fs.h[q]);
    lo = _min(lo, fs.l[q]);
  }
  return (hi + lo) / 2;
}

/// (Tenkan-sen, Kijun-sen, cloud top, cloud bottom); the cloud at candle i is the one drawn `kijun` candles ahead of
/// candle i - kijun (so it is known at i).
(List<double>, List<double>, List<double>, List<double>) ichimoku(FeatureSet fs, int tenkan, int kijun, int senkou) =>
    _cache(fs).putIfAbsent('po_ichi:$tenkan:$kijun:$senkou', () {
      final t = [for (var i = 0; i < fs.n; i++) _mid(fs, tenkan, i)];
      final k = [for (var i = 0; i < fs.n; i++) _mid(fs, kijun, i)];
      final a = [for (var i = 0; i < fs.n; i++) (t[i] + k[i]) / 2];
      final b = [for (var i = 0; i < fs.n; i++) _mid(fs, senkou, i)];
      final top = List<double>.filled(fs.n, _nan), bot = List<double>.filled(fs.n, _nan);
      for (var i = kijun; i < fs.n; i++) {
        final j = i - kijun;
        if (!a[j].isNaN && !b[j].isNaN) {
          top[i] = _max(a[j], b[j]);
          bot[i] = _min(a[j], b[j]);
        }
      }
      return (t, k, top, bot);
    }) as (List<double>, List<double>, List<double>, List<double>);

/// Fractals with k candles on each side (the same rule as the FeatureSet's pivots for k = 2).
(List<int>, List<int>) pivots(FeatureSet fs, int k) => _cache(fs).putIfAbsent('po_piv:$k', () {
      final hi = <int>[], lo = <int>[];
      for (var j = k; j < fs.n - k; j++) {
        var isHi = true, isLo = true;
        for (var q = j - k; q < j; q++) {
          if (!(fs.h[q] < fs.h[j])) isHi = false;
          if (!(fs.l[q] > fs.l[j])) isLo = false;
        }
        for (var q = j + 1; q <= j + k; q++) {
          if (!(fs.h[q] <= fs.h[j])) isHi = false;
          if (!(fs.l[q] >= fs.l[j])) isLo = false;
        }
        if (isHi) hi.add(j);
        if (isLo) lo.add(j);
      }
      return (hi, lo);
    }) as (List<int>, List<int>);

/// The last `last` fractals (k candles each side) confirmed at bar i (j + k <= i), oldest first.
List<int> confirmed(FeatureSet fs, int k, bool high, int i, int last) {
  if (k == 2) return fs.confirmed(high ? fs.pivHi : fs.pivLo, i, last);
  final ps = high ? pivots(fs, k).$1 : pivots(fs, k).$2;
  final out = [for (final j in ps) if (j + k <= i) j];
  return out.length > last ? out.sublist(out.length - last) : out;
}

/// Direction of the last CONFIRMED ZigZag leg (+1 up after a confirmed low, -1 down after a confirmed high); never
/// redraws (zigzag() in po_indicators.py).
List<double> zigzag(FeatureSet fs, int depth, int backstep) => _cache(fs).putIfAbsent('po_zz:$depth:$backstep', () {
      final h = fs.h, lo = fs.l;
      final out = List<double>.filled(fs.n, _nan);
      var lastHi = -1, lastLo = -1;
      for (var i = 0; i < fs.n; i++) {
        final j = i - backstep;
        if (j >= depth) {
          var isHi = true, isLo = true;
          for (var q = j - depth; q < j; q++) {
            if (!(h[q] < h[j])) isHi = false;
            if (!(lo[q] > lo[j])) isLo = false;
          }
          for (var q = j + 1; q <= i; q++) {
            if (!(h[q] <= h[j])) isHi = false;
            if (!(lo[q] >= lo[j])) isLo = false;
          }
          if (isHi) lastHi = j;
          if (isLo) lastLo = j;
        }
        if (lastHi < 0 && lastLo < 0 || lastHi == lastLo) {
          out[i] = i > 0 ? out[i - 1] : _nan;
        } else {
          out[i] = lastLo > lastHi ? 1.0 : -1.0;
        }
      }
      return out;
    }) as List<double>;

/// Fractal Chaos Bands: the last confirmed fractal high (upper) and low (lower).
(List<double>, List<double>) chaosBands(FeatureSet fs, int k) => _cache(fs).putIfAbsent('po_fcb:$k', () {
      final up = List<double>.filled(fs.n, _nan), dn = List<double>.filled(fs.n, _nan);
      for (var i = 0; i < fs.n; i++) {
        final a = confirmed(fs, k, true, i, 1), b = confirmed(fs, k, false, i, 1);
        if (a.isNotEmpty) up[i] = fs.h[a.last];
        if (b.isNotEmpty) dn[i] = fs.l[b.last];
      }
      return (up, dn);
    }) as (List<double>, List<double>);

/// Bollinger Bands Width in % of the middle band.
List<double> bbWidth(FeatureSet fs, int n, double dev) => _cache(fs).putIfAbsent('po_bbw:$n:$dev', () {
      final cl = _cl(fs);
      final m = sma(cl, n);
      final out = List<double>.filled(fs.n, _nan);
      for (var i = n - 1; i < fs.n; i++) {
        var v = 0.0;
        for (var q = i - n + 1; q <= i; q++) {
          v += (cl[q] - m[i]) * (cl[q] - m[i]);
        }
        final sd = math.sqrt(v / n);
        out[i] = m[i] == 0 ? _nan : 2 * dev * sd / m[i] * 100;
      }
      return out;
    }) as List<double>;

// --- the built-in indicators with the user's settings (default settings → the FeatureSet's own series)

List<double> rsiS(FeatureSet fs, Map p) {
  final n = _i(p['period'] ?? 14);
  if (n == 14) return fs.rsi;
  return _cache(fs).putIfAbsent('po_rsi:$n', () => ind.rsi(fs.c, n)) as List<double>;
}

(List<double>, List<double>) bbS(FeatureSet fs, Map p) {
  final n = _i(p['period'] ?? 20), k = _d(p['deviation'] ?? 2.0);
  if (n == 20 && k == 2.0) return (fs.bbLo, fs.bbHi);
  return _cache(fs).putIfAbsent('po_bb:$n:$k', () {
    final b = ind.bollinger(fs.c, n: n, k: k);
    return (b.lower, b.upper);
  }) as (List<double>, List<double>);
}

(List<double>, List<double>) stochS(FeatureSet fs, Map p) {
  final k = _i(p['k'] ?? 14), d = _i(p['d'] ?? 3), sm = _i(p['smooth'] ?? 3);
  if (k == 14 && d == 3 && sm == 3) return (fs.stochK, fs.stochD);
  return _cache(fs).putIfAbsent('po_stoch:$k:$d:$sm', () {
    final s = ind.stochastic(fs.h, fs.l, fs.c, k: k, d: d, smooth: sm);
    return (s.k, s.d);
  }) as (List<double>, List<double>);
}

(List<double>, List<double>, List<double>) adxS(FeatureSet fs, Map p) {
  final n = _i(p['period'] ?? 14);
  if (n == 14) return (fs.adx, fs.pdi, fs.mdi);
  return _cache(fs).putIfAbsent('po_adx:$n', () {
    final a = ind.adx(fs.h, fs.l, fs.c, n);
    return (a.adx, a.pdi, a.mdi);
  }) as (List<double>, List<double>, List<double>);
}

const _stochO = {'k': 14, 'd': 3, 'smooth': 3};

/// Optional settings of built-in conditions (OPTIONAL in po_indicators.py): given → used and shown, absent → as before.
const Map<String, Map<String, Object>> optional = {
  'rsi_below': {'period': 14}, 'rsi_above': {'period': 14}, //
  'bb_below_lower': {'period': 20, 'deviation': 2.0}, 'bb_above_upper': {'period': 20, 'deviation': 2.0},
  'stoch_below': _stochO, 'stoch_above': _stochO, 'stoch_cross_up': _stochO, 'stoch_cross_down': _stochO,
  'adx_above': {'period': 14}, 'adx_below': {'period': 14}, 'di_bull': {'period': 14}, 'di_bear': {'period': 14},
  'fractal_break_up': {'period': 2}, 'fractal_break_down': {'period': 2},
  'fractal_room_above': {'period': 2}, 'fractal_room_below': {'period': 2},
};

String optionalSuffix(Map cond) {
  final given = [for (final k in (optional[cond['id']] ?? const {}).keys) if (cond.containsKey(k)) '$k ${cond[k]}'];
  return given.isEmpty ? '' : ' (${given.join(', ')})';
}

String? checkOptional(String cid, Map<String, dynamic> p) {
  for (final k in (optional[cid] ?? const {}).keys) {
    if (!p.containsKey(k)) continue;
    final v = p[k];
    if (k == 'deviation') {
      if (!(_num(v) && _d(v) >= 0.1 && _d(v) <= 10)) return 'deviation must be 0.1..10';
    } else if (!(v is int && v >= 1 && v <= (cid.startsWith('fractal') ? 10 : 300))) {
      return '$k must be a whole number in range';
    }
  }
  return null;
}

// ------------------------------------------------------------------ condition helpers

bool _above(List<double> x, int i, double v) => !x[i].isNaN && x[i] > v;
bool _below(List<double> x, int i, double v) => !x[i].isNaN && x[i] < v;

bool _cross(List<double> x, int i, double v, bool up) {
  if (i < 1 || x[i].isNaN || x[i - 1].isNaN) return false;
  return up ? x[i - 1] <= v && v < x[i] : x[i - 1] >= v && v > x[i];
}

bool _rising(List<double> x, int i, bool up) {
  if (i < 1 || x[i].isNaN || x[i - 1].isNaN) return false;
  return up ? x[i] > x[i - 1] : x[i] < x[i - 1];
}

bool _acBars(FeatureSet fs, int i, bool up) {
  final a = accelerator(fs);
  return i >= 2 && _rising(a, i, up) && _rising(a, i - 1, up);
}

bool _aroon(FeatureSet fs, int i, Map p, bool up) {
  final (u, d) = aroon(fs, _i(p['period']));
  if (u[i].isNaN || d[i].isNaN) return false;
  final v = _d(p['value']);
  return up ? u[i] >= v && u[i] > d[i] : d[i] >= v && d[i] > u[i];
}

bool _donchian(FeatureSet fs, int i, Map p, bool up) {
  final n = _i(p['period']);
  if (i < n) return false;
  if (up) {
    var m = fs.h[i - n];
    for (var q = i - n; q < i; q++) {
      if (fs.h[q] > m) m = fs.h[q];
    }
    return fs.c[i] > m;
  }
  var m = fs.l[i - n];
  for (var q = i - n; q < i; q++) {
    if (fs.l[q] < m) m = fs.l[q];
  }
  return fs.c[i] < m;
}

bool _outside(FeatureSet fs, int i, List<double> band, bool up) {
  if (band[i].isNaN) return false;
  return up ? fs.c[i] > band[i] : fs.c[i] < band[i];
}

List<double> _st(FeatureSet fs, Map p) => supertrend(fs, _i(p['period']), _d(p['mult']));
List<double> _os(FeatureSet fs, Map p) => osma(fs, _i(p['fast']), _i(p['slow']), _i(p['signal']));

const _osmaP = {'fast': 12, 'slow': 26, 'signal': 9};
const _stcP = {'fast': 23, 'slow': 50, 'cycle': 10};
const _ichiP = {'tenkan': 9, 'kijun': 26, 'senkou': 52};
const _zzP = {'depth': 12, 'backstep': 3};

bool _pair((List<double>, List<double>) x, int i, bool up) {
  final (a, b) = x;
  if (a[i].isNaN || b[i].isNaN) return false;
  return up ? a[i] > b[i] : b[i] > a[i];
}

bool _pairCross((List<double>, List<double>) x, int i, bool up) {
  final (a, b) = x;
  if (i < 1 || a[i].isNaN || b[i].isNaN || a[i - 1].isNaN || b[i - 1].isNaN) return false;
  return up ? a[i - 1] <= b[i - 1] && a[i] > b[i] : a[i - 1] >= b[i - 1] && a[i] < b[i];
}

List<double> _stc(FeatureSet fs, Map p) => schaff(fs, _i(p['fast']), _i(p['slow']), _i(p['cycle']));

(List<double>, List<double>, List<double>, List<double>) _ichi(FeatureSet fs, Map p) =>
    ichimoku(fs, _i(p['tenkan']), _i(p['kijun']), _i(p['senkou']));

bool _cloud(FeatureSet fs, int i, Map p, bool up) {
  final (_, _, top, bot) = _ichi(fs, p);
  if (top[i].isNaN || bot[i].isNaN) return false;
  return up ? fs.c[i] > top[i] : fs.c[i] < bot[i];
}

List<double> _zz(FeatureSet fs, Map p) => zigzag(fs, _i(p['depth']), _i(p['backstep']));

bool _zzTurn(FeatureSet fs, int i, Map p, bool up) {
  final z = _zz(fs, p);
  final want = up ? 1.0 : -1.0;
  return i > 0 && z[i] == want && z[i - 1] != want;
}

bool _fcb(FeatureSet fs, int i, Map p, bool up) {
  final (u, d) = chaosBands(fs, _i(p['period']));
  final band = up ? u : d;
  if (i < 1 || band[i].isNaN || band[i - 1].isNaN) return false;
  final c0 = fs.c[i - 1], c1 = fs.c[i];
  return up ? c0 <= band[i - 1] && c1 > band[i] : c0 >= band[i - 1] && c1 < band[i];
}

List<double> _bbw(FeatureSet fs, Map p) => bbWidth(fs, _i(p['period']), _d(p['deviation']));

bool _squeeze(FeatureSet fs, int i, Map p) {
  final w = _bbw(fs, p);
  final lb = _i(p['lookback']);
  if (i < lb - 1 || _nanAny(w, i - lb + 1, i)) return false;
  for (var q = i - lb + 1; q <= i; q++) {
    if (w[q] < w[i]) return false;
  }
  return true;
}

/// x moved the same way on each of the last `bars` candles.
bool _run(List<double> x, int i, int bars, bool up) {
  if (i < bars) return false;
  for (var q = i - bars + 1; q <= i; q++) {
    if (!_rising(x, q, up)) return false;
  }
  return true;
}

typedef PoFn = bool Function(FeatureSet fs, int i, Map p);

/// id → (default params, Arabic, English, fn) — the same table as SPECS in po_indicators.py, in the same order.
final Map<String, (Map<String, dynamic>, String, String, PoFn)> poSpecs = {
  'cci_above': ({'period': 20, 'value': 100}, 'CCI ({period}) فوق {value}', 'CCI ({period}) above {value}',
      (fs, i, p) => _above(cci(fs, _i(p['period'])), i, _d(p['value']))),
  'cci_below': ({'period': 20, 'value': -100}, 'CCI ({period}) تحت {value}', 'CCI ({period}) below {value}',
      (fs, i, p) => _below(cci(fs, _i(p['period'])), i, _d(p['value']))),
  'cci_cross_up': ({'period': 20, 'value': -100}, 'CCI ({period}) يقطع {value} للأعلى', 'CCI ({period}) crosses above {value}',
      (fs, i, p) => _cross(cci(fs, _i(p['period'])), i, _d(p['value']), true)),
  'cci_cross_down': ({'period': 20, 'value': 100}, 'CCI ({period}) يقطع {value} للأسفل', 'CCI ({period}) crosses below {value}',
      (fs, i, p) => _cross(cci(fs, _i(p['period'])), i, _d(p['value']), false)),
  'wpr_above': ({'period': 14, 'value': -20}, 'ويليامز %R ({period}) فوق {value}', 'Williams %R ({period}) above {value}',
      (fs, i, p) => _above(williamsR(fs, _i(p['period'])), i, _d(p['value']))),
  'wpr_below': ({'period': 14, 'value': -80}, 'ويليامز %R ({period}) تحت {value}', 'Williams %R ({period}) below {value}',
      (fs, i, p) => _below(williamsR(fs, _i(p['period'])), i, _d(p['value']))),
  'ao_bull': (<String, dynamic>{}, 'Awesome فوق الصفر وعموده أخضر', 'Awesome Oscillator above zero, green bar',
      (fs, i, p) => _above(awesome(fs), i, 0.0) && _rising(awesome(fs), i, true)),
  'ao_bear': (<String, dynamic>{}, 'Awesome تحت الصفر وعموده أحمر', 'Awesome Oscillator below zero, red bar',
      (fs, i, p) => _below(awesome(fs), i, 0.0) && _rising(awesome(fs), i, false)),
  'ao_cross_up': (<String, dynamic>{}, 'Awesome يقطع الصفر للأعلى', 'Awesome Oscillator crosses above zero',
      (fs, i, p) => _cross(awesome(fs), i, 0.0, true)),
  'ao_cross_down': (<String, dynamic>{}, 'Awesome يقطع الصفر للأسفل', 'Awesome Oscillator crosses below zero',
      (fs, i, p) => _cross(awesome(fs), i, 0.0, false)),
  'ac_bull': (<String, dynamic>{}, 'Accelerator عمودان أخضران', 'Accelerator Oscillator two green bars', (fs, i, p) => _acBars(fs, i, true)),
  'ac_bear': (<String, dynamic>{}, 'Accelerator عمودان أحمران', 'Accelerator Oscillator two red bars', (fs, i, p) => _acBars(fs, i, false)),
  'supertrend_up': ({'period': 10, 'mult': 3.0}, 'SuperTrend ({period}، {mult}) صاعد', 'SuperTrend ({period}, {mult}) up',
      (fs, i, p) => _st(fs, p)[i] == 1.0),
  'supertrend_down': ({'period': 10, 'mult': 3.0}, 'SuperTrend ({period}، {mult}) هابط', 'SuperTrend ({period}, {mult}) down',
      (fs, i, p) => _st(fs, p)[i] == -1.0),
  'supertrend_flip_up': ({'period': 10, 'mult': 3.0}, 'SuperTrend ({period}، {mult}) انقلب صاعداً', 'SuperTrend ({period}, {mult}) flips up',
      (fs, i, p) => i > 0 && _st(fs, p)[i] == 1.0 && _st(fs, p)[i - 1] == -1.0),
  'supertrend_flip_down': ({'period': 10, 'mult': 3.0}, 'SuperTrend ({period}، {mult}) انقلب هابطاً', 'SuperTrend ({period}, {mult}) flips down',
      (fs, i, p) => i > 0 && _st(fs, p)[i] == -1.0 && _st(fs, p)[i - 1] == 1.0),
  'keltner_above': ({'period': 20, 'mult': 2.0}, 'إغلاق فوق قناة كيلتنر ({period}، {mult})', 'close above the Keltner Channel ({period}, {mult})',
      (fs, i, p) => _outside(fs, i, keltner(fs, _i(p['period']), _d(p['mult'])).$1, true)),
  'keltner_below': ({'period': 20, 'mult': 2.0}, 'إغلاق تحت قناة كيلتنر ({period}، {mult})', 'close below the Keltner Channel ({period}, {mult})',
      (fs, i, p) => _outside(fs, i, keltner(fs, _i(p['period']), _d(p['mult'])).$2, false)),
  'donchian_break_up': ({'period': 20}, 'اختراق قناة دونشيان ({period}) للأعلى', 'breakout above the Donchian Channel ({period})',
      (fs, i, p) => _donchian(fs, i, p, true)),
  'donchian_break_down': ({'period': 20}, 'كسر قناة دونشيان ({period}) للأسفل', 'breakdown below the Donchian Channel ({period})',
      (fs, i, p) => _donchian(fs, i, p, false)),
  'envelope_above': ({'period': 14, 'deviation': 0.1}, 'إغلاق فوق الغلاف العلوي ({period}، {deviation}%)',
      'close above the upper envelope ({period}, {deviation}%)',
      (fs, i, p) => _outside(fs, i, envelopes(fs, _i(p['period']), _d(p['deviation'])).$1, true)),
  'envelope_below': ({'period': 14, 'deviation': 0.1}, 'إغلاق تحت الغلاف السفلي ({period}، {deviation}%)',
      'close below the lower envelope ({period}, {deviation}%)',
      (fs, i, p) => _outside(fs, i, envelopes(fs, _i(p['period']), _d(p['deviation'])).$2, false)),
  'aroon_bull': ({'period': 14, 'value': 70}, 'Aroon ({period}): الصاعد ≥ {value} وفوق الهابط', 'Aroon ({period}) Up >= {value} and above Down',
      (fs, i, p) => _aroon(fs, i, p, true)),
  'aroon_bear': ({'period': 14, 'value': 70}, 'Aroon ({period}): الهابط ≥ {value} وفوق الصاعد', 'Aroon ({period}) Down >= {value} and above Up',
      (fs, i, p) => _aroon(fs, i, p, false)),
  'demarker_above': ({'period': 14, 'value': 0.7}, 'DeMarker ({period}) فوق {value}', 'DeMarker ({period}) above {value}',
      (fs, i, p) => _above(demarker(fs, _i(p['period'])), i, _d(p['value']))),
  'demarker_below': ({'period': 14, 'value': 0.3}, 'DeMarker ({period}) تحت {value}', 'DeMarker ({period}) below {value}',
      (fs, i, p) => _below(demarker(fs, _i(p['period'])), i, _d(p['value']))),
  'bulls_power_above_zero': ({'period': 13}, 'قوة الثيران ({period}) فوق الصفر', 'Bulls Power ({period}) above zero',
      (fs, i, p) => _above(power(fs, _i(p['period']), true), i, 0.0)),
  'bulls_power_falling': ({'period': 13}, 'قوة الثيران ({period}) موجبة وتهبط', 'Bulls Power ({period}) positive and falling',
      (fs, i, p) => _above(power(fs, _i(p['period']), true), i, 0.0) && _rising(power(fs, _i(p['period']), true), i, false)),
  'bears_power_below_zero': ({'period': 13}, 'قوة الدببة ({period}) تحت الصفر', 'Bears Power ({period}) below zero',
      (fs, i, p) => _below(power(fs, _i(p['period']), false), i, 0.0)),
  'bears_power_rising': ({'period': 13}, 'قوة الدببة ({period}) سالبة وتصعد', 'Bears Power ({period}) negative and rising',
      (fs, i, p) => _below(power(fs, _i(p['period']), false), i, 0.0) && _rising(power(fs, _i(p['period']), false), i, true)),
  'roc_above': ({'period': 12, 'value': 0}, 'معدل التغير ({period}) فوق {value}', 'Rate of Change ({period}) above {value}',
      (fs, i, p) => _above(roc(fs, _i(p['period'])), i, _d(p['value']))),
  'roc_below': ({'period': 12, 'value': 0}, 'معدل التغير ({period}) تحت {value}', 'Rate of Change ({period}) below {value}',
      (fs, i, p) => _below(roc(fs, _i(p['period'])), i, _d(p['value']))),
  'vortex_bull': ({'period': 14}, 'Vortex ({period}): VI+ فوق VI-', 'Vortex ({period}) VI+ above VI-',
      (fs, i, p) => _pair(vortex(fs, _i(p['period'])), i, true)),
  'vortex_bear': ({'period': 14}, 'Vortex ({period}): VI- فوق VI+', 'Vortex ({period}) VI- above VI+',
      (fs, i, p) => _pair(vortex(fs, _i(p['period'])), i, false)),
  'vortex_cross_up': ({'period': 14}, 'Vortex ({period}): VI+ يقطع VI- للأعلى', 'Vortex ({period}) VI+ crosses above VI-',
      (fs, i, p) => _pairCross(vortex(fs, _i(p['period'])), i, true)),
  'vortex_cross_down': ({'period': 14}, 'Vortex ({period}): VI- يقطع VI+ للأعلى', 'Vortex ({period}) VI- crosses above VI+',
      (fs, i, p) => _pairCross(vortex(fs, _i(p['period'])), i, false)),
  'stc_above': ({..._stcP, 'value': 75}, 'Schaff ({fast},{slow},{cycle}) فوق {value}', 'Schaff Trend Cycle ({fast},{slow},{cycle}) above {value}',
      (fs, i, p) => _above(_stc(fs, p), i, _d(p['value']))),
  'stc_below': ({..._stcP, 'value': 25}, 'Schaff ({fast},{slow},{cycle}) تحت {value}', 'Schaff Trend Cycle ({fast},{slow},{cycle}) below {value}',
      (fs, i, p) => _below(_stc(fs, p), i, _d(p['value']))),
  'stc_cross_up': ({..._stcP, 'value': 25}, 'Schaff ({fast},{slow},{cycle}) يقطع {value} للأعلى',
      'Schaff Trend Cycle ({fast},{slow},{cycle}) crosses above {value}', (fs, i, p) => _cross(_stc(fs, p), i, _d(p['value']), true)),
  'stc_cross_down': ({..._stcP, 'value': 75}, 'Schaff ({fast},{slow},{cycle}) يقطع {value} للأسفل',
      'Schaff Trend Cycle ({fast},{slow},{cycle}) crosses below {value}', (fs, i, p) => _cross(_stc(fs, p), i, _d(p['value']), false)),
  'ichimoku_above_cloud': ({..._ichiP}, 'إغلاق فوق سحابة إيشيموكو ({tenkan},{kijun},{senkou})',
      'close above the Ichimoku cloud ({tenkan},{kijun},{senkou})', (fs, i, p) => _cloud(fs, i, p, true)),
  'ichimoku_below_cloud': ({..._ichiP}, 'إغلاق تحت سحابة إيشيموكو ({tenkan},{kijun},{senkou})',
      'close below the Ichimoku cloud ({tenkan},{kijun},{senkou})', (fs, i, p) => _cloud(fs, i, p, false)),
  'ichimoku_tk_cross_up': ({..._ichiP}, 'إيشيموكو: تنكن يقطع كيجن للأعلى ({tenkan},{kijun})',
      'Ichimoku Tenkan crosses above Kijun ({tenkan},{kijun})', (fs, i, p) => _pairCross((_ichi(fs, p).$1, _ichi(fs, p).$2), i, true)),
  'ichimoku_tk_cross_down': ({..._ichiP}, 'إيشيموكو: تنكن يقطع كيجن للأسفل ({tenkan},{kijun})',
      'Ichimoku Tenkan crosses below Kijun ({tenkan},{kijun})', (fs, i, p) => _pairCross((_ichi(fs, p).$1, _ichi(fs, p).$2), i, false)),
  'zigzag_up': ({..._zzP}, 'ZigZag ({depth},{backstep}): آخر ضلع مؤكد صاعد', 'ZigZag ({depth},{backstep}) last confirmed leg up',
      (fs, i, p) => _zz(fs, p)[i] == 1.0),
  'zigzag_down': ({..._zzP}, 'ZigZag ({depth},{backstep}): آخر ضلع مؤكد هابط', 'ZigZag ({depth},{backstep}) last confirmed leg down',
      (fs, i, p) => _zz(fs, p)[i] == -1.0),
  'zigzag_turn_up': ({..._zzP}, 'ZigZag ({depth},{backstep}): تأكد قاع جديد (انعطاف صاعد)', 'ZigZag ({depth},{backstep}) new confirmed low (turn up)',
      (fs, i, p) => _zzTurn(fs, i, p, true)),
  'zigzag_turn_down': ({..._zzP}, 'ZigZag ({depth},{backstep}): تأكدت قمة جديدة (انعطاف هابط)',
      'ZigZag ({depth},{backstep}) new confirmed high (turn down)', (fs, i, p) => _zzTurn(fs, i, p, false)),
  'fcb_break_up': ({'period': 2}, 'إغلاق فوق نطاق Fractal Chaos العلوي ({period})', 'close breaks above the upper Fractal Chaos Band ({period})',
      (fs, i, p) => _fcb(fs, i, p, true)),
  'fcb_break_down': ({'period': 2}, 'إغلاق تحت نطاق Fractal Chaos السفلي ({period})', 'close breaks below the lower Fractal Chaos Band ({period})',
      (fs, i, p) => _fcb(fs, i, p, false)),
  'bbw_squeeze': ({'period': 20, 'deviation': 2.0, 'lookback': 50}, 'عرض بولينجر ({period}، {deviation}) في أضيق حالاته خلال {lookback} شمعة',
      'Bollinger Bands Width ({period}, {deviation}) at its narrowest of {lookback} candles', (fs, i, p) => _squeeze(fs, i, p)),
  'bbw_expanding': ({'period': 20, 'deviation': 2.0, 'bars': 3}, 'عرض بولينجر ({period}، {deviation}) يتسع منذ {bars} شموع',
      'Bollinger Bands Width ({period}, {deviation}) widening for {bars} candles', (fs, i, p) => _run(_bbw(fs, p), i, _i(p['bars']), true)),
  'atr_rising': ({'period': 14, 'bars': 3}, 'ATR ({period}) يرتفع منذ {bars} شموع', 'ATR ({period}) rising for {bars} candles',
      (fs, i, p) => _run(atr(fs, _i(p['period'])), i, _i(p['bars']), true)),
  'atr_falling': ({'period': 14, 'bars': 3}, 'ATR ({period}) ينخفض منذ {bars} شموع', 'ATR ({period}) falling for {bars} candles',
      (fs, i, p) => _run(atr(fs, _i(p['period'])), i, _i(p['bars']), false)),
  'osma_above_zero': ({..._osmaP}, 'OsMA ({fast},{slow},{signal}) فوق الصفر', 'OsMA ({fast},{slow},{signal}) above zero',
      (fs, i, p) => _above(_os(fs, p), i, 0.0)),
  'osma_below_zero': ({..._osmaP}, 'OsMA ({fast},{slow},{signal}) تحت الصفر', 'OsMA ({fast},{slow},{signal}) below zero',
      (fs, i, p) => _below(_os(fs, p), i, 0.0)),
  'osma_rising': ({..._osmaP}, 'OsMA ({fast},{slow},{signal}) يصعد', 'OsMA ({fast},{slow},{signal}) rising',
      (fs, i, p) => _rising(_os(fs, p), i, true)),
  'osma_falling': ({..._osmaP}, 'OsMA ({fast},{slow},{signal}) يهبط', 'OsMA ({fast},{slow},{signal}) falling',
      (fs, i, p) => _rising(_os(fs, p), i, false)),
};

bool _num(Object? v) => v is num && !v.isNaN;

/// The error message for settings outside sensible ranges, or null (same rules as check() in po_indicators.py).
String? poCheck(String cid, Map<String, dynamic> p) {
  if (!poSpecs.containsKey(cid)) return null;
  for (final k in const ['period', 'fast', 'slow', 'signal', 'cycle', 'tenkan', 'kijun', 'senkou', 'depth', 'lookback']) {
    final v = p[k];
    if (p.containsKey(k) && !(v is int && v >= 1 && v <= 300)) return '$k must be a whole number 1..300';
  }
  for (final k in const ['backstep', 'bars']) {
    final v = p[k];
    if (p.containsKey(k) && !(v is int && v >= 1 && v <= 50)) return '$k must be a whole number 1..50';
  }
  if (cid.startsWith('fcb') && !((p['period'] as int) <= 10)) return 'fractal period must be 1..10';
  if (p.containsKey('lookback') && (p['lookback'] as int) < 2) return 'lookback must be at least 2';
  if (p.containsKey('fast') && !((p['fast'] as int) < (p['slow'] as int))) return 'fast must be lower than slow';
  if (p.containsKey('value') && !(_num(p['value']) && _d(p['value']) >= -1000 && _d(p['value']) <= 1000)) return 'value must be -1000..1000';
  if (p.containsKey('mult') && !(_num(p['mult']) && _d(p['mult']) >= 0.1 && _d(p['mult']) <= 10)) return 'mult must be 0.1..10';
  if (p.containsKey('tenkan') && !((p['tenkan'] as int) < (p['kijun'] as int) && (p['kijun'] as int) < (p['senkou'] as int))) {
    return 'Ichimoku needs tenkan < kijun < senkou';
  }
  if (p.containsKey('deviation') && !(_num(p['deviation']) && _d(p['deviation']) > 0 && _d(p['deviation']) <= 20)) {
    return 'deviation must be above 0 and at most 20 (%)';
  }
  return null;
}
