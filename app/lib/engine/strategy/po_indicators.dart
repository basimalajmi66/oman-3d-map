/// Pocket Option indicators (batches 1 and 2) — port of strategy/po_indicators.py, operation for operation (plain
/// sequential loops), checked by the parity test. Strictly causal: values at bar i use data up to i only.
library;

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
  for (final k in const ['period', 'fast', 'slow', 'signal']) {
    final v = p[k];
    if (p.containsKey(k) && !(v is int && v >= 1 && v <= 300)) return '$k must be a whole number 1..300';
  }
  if (p.containsKey('fast') && !((p['fast'] as int) < (p['slow'] as int))) return 'fast must be lower than slow';
  if (p.containsKey('value') && !(_num(p['value']) && _d(p['value']) >= -1000 && _d(p['value']) <= 1000)) return 'value must be -1000..1000';
  if (p.containsKey('mult') && !(_num(p['mult']) && _d(p['mult']) >= 0.1 && _d(p['mult']) <= 10)) return 'mult must be 0.1..10';
  if (p.containsKey('deviation') && !(_num(p['deviation']) && _d(p['deviation']) > 0 && _d(p['deviation']) <= 20)) {
    return 'deviation must be above 0 and at most 20 (%)';
  }
  return null;
}
