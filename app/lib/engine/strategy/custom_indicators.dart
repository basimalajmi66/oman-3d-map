/// Indicators with user-chosen settings (Alligator, Momentum, MACD) — port of strategy/custom_indicators.py,
/// operation for operation (plain sequential sums), checked by the parity test. Strictly causal.
library;

import '../analysis/indicators.dart' as ind;
import 'features.dart';
import 'po_indicators.dart' as po;

const _nan = double.nan;

List<double> smma(List<double> x, int n) {
  final out = List<double>.filled(x.length, _nan);
  if (x.length < n) return out;
  var s = 0.0;
  for (var q = 0; q < n; q++) {
    s += x[q];
  }
  out[n - 1] = s / n;
  for (var i = n; i < x.length; i++) {
    out[i] = (out[i - 1] * (n - 1) + x[i]) / n;
  }
  return out;
}

(List<double>, List<double>, List<double>) alligator(FeatureSet fs, int jaw, int jawShift, int teeth, int teethShift, int lips, int lipsShift) {
  final key = 'alligator:$jaw:$jawShift:$teeth:$teethShift:$lips:$lipsShift';
  return fs.custom.putIfAbsent(key, () {
    final med = [for (var i = 0; i < fs.n; i++) (fs.h[i] + fs.l[i]) / 2];
    List<double> line(int n, int shift) {
      final s = smma(med, n);
      return [for (var i = 0; i < fs.n; i++) i - shift >= 0 ? s[i - shift] : _nan];
    }

    return (line(jaw, jawShift), line(teeth, teethShift), line(lips, lipsShift));
  }) as (List<double>, List<double>, List<double>);
}

List<double> momentum(FeatureSet fs, int period) => fs.custom.putIfAbsent(
    'momentum:$period', () => [for (var i = 0; i < fs.n; i++) i >= period ? fs.c[i] - fs.c[i - period] : _nan]) as List<double>;

(List<double>, List<double>) macd(FeatureSet fs, int fast, int slow, int signal) =>
    fs.custom.putIfAbsent('macd:$fast:$slow:$signal', () {
      final m = ind.macd(fs.c, fast: fast, slow: slow, signal: signal);
      return (m.line, m.signal);
    }) as (List<double>, List<double>);

int _i(Object? v) => (v as num).toInt();

bool alligatorDir(FeatureSet fs, int i, Map p, bool down) {
  if (i < 1) return false;
  final (j, t, l) = alligator(fs, _i(p['jaw']), _i(p['jaw_shift']), _i(p['teeth']), _i(p['teeth_shift']), _i(p['lips']), _i(p['lips_shift']));
  if ([j[i], t[i], l[i], j[i - 1], t[i - 1], l[i - 1]].any((v) => v.isNaN)) return false;
  if (down) return l[i] < t[i] && t[i] < j[i] && j[i] < j[i - 1] && t[i] < t[i - 1] && l[i] < l[i - 1];
  return l[i] > t[i] && t[i] > j[i] && j[i] > j[i - 1] && t[i] > t[i - 1] && l[i] > l[i - 1];
}

bool momentumBars(FeatureSet fs, int i, Map p, bool down) {
  final m = momentum(fs, _i(p['period']));
  final w = _i(p['window']);
  if (i < w) return false;
  for (var q = i - w; q <= i; q++) {
    if (m[q].isNaN) return false;
  }
  var falls = 0;
  for (var q = i - w + 1; q <= i; q++) {
    if (down ? m[q] < m[q - 1] : m[q] > m[q - 1]) falls++;
  }
  if (down) return m[i] < 0 && m[i] < m[i - 1] && falls >= w ~/ 2 + 1;
  return m[i] > 0 && m[i] > m[i - 1] && falls >= w ~/ 2 + 1;
}

bool macdSide(FeatureSet fs, int i, Map p, bool below) {
  final (line, sig) = macd(fs, _i(p['fast']), _i(p['slow']), _i(p['signal']));
  final w = _i(p['within']);
  if (i < w || line[i].isNaN || sig[i].isNaN) return false;
  if (below ? line[i] >= sig[i] : line[i] <= sig[i]) return false;
  for (var q = i - w + 1; q <= i; q++) {
    if (line[q - 1].isNaN || sig[q - 1].isNaN || line[q].isNaN || sig[q].isNaN) continue;
    if (below && line[q - 1] >= sig[q - 1] && line[q] < sig[q]) return true;
    if (!below && line[q - 1] <= sig[q - 1] && line[q] > sig[q]) return true;
  }
  return false;
}

// ---- Moving average + Parabolic SAR + Fractals — port of the same section of custom_indicators.py ----

List<double> maLine(FeatureSet fs, String kind, int period) =>
    fs.custom.putIfAbsent('ma:$kind:$period', () => kind == 'ema' ? ind.ema(fs.c, period) : ind.sma(fs.c, period)) as List<double>;

({List<double> sar, List<double> dir}) sarValues(FeatureSet fs, double step, double mx) =>
    fs.custom.putIfAbsent('sar:$step:$mx', () => ind.psar(fs.h, fs.l, step: step, maxAf: mx)) as ({List<double> sar, List<double> dir});

List<double> sarDir(FeatureSet fs, double step, double mx) => sarValues(fs, step, mx).dir;

/// Buy: at least `dots` dots below the price since the last flip, the last `dots` rising; sell: the mirror.
bool sarTrend(FeatureSet fs, int i, Map p, bool up) {
  final s = sarValues(fs, _d(p['step']), _d(p['max']));
  final want = up ? 1.0 : -1.0;
  final n = _i(p['dots']);
  if (i < n) return false;
  for (var q = i - n + 1; q <= i; q++) {
    if (s.dir[q] != want || s.sar[q].isNaN) return false;
  }
  for (var q = i - n + 2; q <= i; q++) {
    if (!(up ? s.sar[q] > s.sar[q - 1] : s.sar[q] < s.sar[q - 1])) return false;
  }
  return true;
}

double _d(Object? v) => (v as num).toDouble();
bool _green(FeatureSet fs, int q) => fs.c[q] > fs.o[q];
bool _red(FeatureSet fs, int q) => fs.c[q] < fs.o[q];
bool _colour(FeatureSet fs, int q, bool up) => up ? _green(fs, q) : _red(fs, q);
bool _above(FeatureSet fs, List<double> ma, int q, bool up) => up ? fs.c[q] > ma[q] : fs.c[q] < ma[q];

bool _sloped(List<double> ma, int i, int bars, bool up) {
  if (i < bars || ma[i].isNaN || ma[i - bars].isNaN) return false;
  return up ? ma[i] > ma[i - bars] : ma[i] < ma[i - bars];
}

double? _oppositeFractal(FeatureSet fs, int q, bool up) {
  final js = fs.confirmed(up ? fs.pivLo : fs.pivHi, q, 1);
  if (js.isEmpty) return null;
  return up ? fs.l[js.last] : fs.h[js.last];
}

bool _cancelled(FeatureSet fs, int q, bool up) {
  final f = q >= 1 ? _oppositeFractal(fs, q - 1, up) : null;
  if (f == null) return false;
  return up ? fs.c[q] < f : fs.c[q] > f;
}

bool maRetest(FeatureSet fs, int i, Map p, bool up) {
  final ma = maLine(fs, p['ma'] as String, _i(p['period']));
  final sd = sarDir(fs, _d(p['step']), _d(p['max']));
  final want = up ? 1.0 : -1.0;
  if (i < 2 || ma[i].isNaN || !_colour(fs, i, up) || !_above(fs, ma, i, up)) return false;
  if (!_sloped(ma, i, _i(p['slope']), up) || sd[i] != want) return false;
  final lo = i - _i(p['within']) > 1 ? i - _i(p['within']) : 1;
  for (var b = i - 1; b >= lo; b--) {
    if (ma[b].isNaN || ma[b - 1].isNaN) break;
    final broke = _colour(fs, b, up) && _above(fs, ma, b, up) && !_above(fs, ma, b - 1, up);
    if (!broke) {
      if (!_above(fs, ma, b, up)) return false;
      continue;
    }
    final f = _i(p['flip']);
    final from = b - f > 1 ? b - f : 1, to = b + f < i ? b + f : i;
    final flips = [for (var q = from; q <= to; q++) if (sd[q] == want && sd[q - 1] != want) q];
    if (flips.isEmpty) return false;
    for (var q = flips.first; q <= i; q++) {
      if (sd[q] != want) return false;
    }
    int? touch;
    for (var q = b + 1; q <= i; q++) {
      if (!_above(fs, ma, q, up) || _cancelled(fs, q, up)) return false;
      final hit = up ? fs.l[q] <= ma[q] : fs.h[q] >= ma[q];
      if (touch == null && !hit) continue;
      touch ??= q;
      if (q < i && _colour(fs, q, up)) return false;
    }
    return touch != null;
  }
  return false;
}

bool maPullback(FeatureSet fs, int i, Map p, bool up) {
  final ma = maLine(fs, p['ma'] as String, _i(p['period']));
  final sd = sarDir(fs, _d(p['step']), _d(p['max']));
  final want = up ? 1.0 : -1.0;
  if (i < 2 || ma[i].isNaN || !_colour(fs, i, up) || !_above(fs, ma, i, up)) return false;
  if (!_sloped(ma, i, _i(p['slope']), up)) return false;
  var k = 0;
  while (k < i && _colour(fs, i - 1 - k, !up)) {
    k++;
  }
  if (k < 1 || k > _i(p['pull'])) return false;
  final start = i - k - _i(p['trend']);
  if (start < 0) return false;
  for (var q = start; q <= i; q++) {
    if (ma[q].isNaN || !_above(fs, ma, q, up) || sd[q] != want) return false;
  }
  return true;
}

bool fractalBreak(FeatureSet fs, int i, bool up, [int k = 2]) {
  final js = po.confirmed(fs, k, up, i, 1);
  if (js.isEmpty) return false;
  final j = js.last;
  final lvl = up ? fs.h[j] : fs.l[j];
  for (var q = j + 1; q <= i; q++) {
    if (up ? fs.c[q] > lvl : fs.c[q] < lvl) return true;
  }
  return false;
}

bool fractalRoom(FeatureSet fs, int i, Map p, bool up) {
  final a = fs.atr[i];
  if (a.isNaN) return false;
  final c = fs.c[i];
  for (final j in po.confirmed(fs, _i(p['period'] ?? 2), up, i, 10)) {
    final d = up ? fs.h[j] - c : c - fs.l[j];
    if (d >= 0 && d <= _d(p['atr']) * a) return false;
  }
  return true;
}

bool maFlat(FeatureSet fs, int i, Map p) {
  final ma = maLine(fs, p['ma'] as String, _i(p['period']));
  final a = fs.atr[i];
  final slope = _i(p['slope']), window = _i(p['window']);
  if (i < (slope > window ? slope : window) || a.isNaN || ma[i].isNaN || ma[i - slope].isNaN) return false;
  if ((ma[i] - ma[i - slope]).abs() < _d(p['atr']) * a) return true;
  var n = 0;
  for (var q = i - window + 1; q <= i; q++) {
    if (ma[q].isNaN || ma[q - 1].isNaN) continue;
    if ((fs.c[q] > ma[q]) != (fs.c[q - 1] > ma[q - 1])) n++;
  }
  return n >= _i(p['crosses']);
}

bool sarChoppy(FeatureSet fs, int i, Map p) {
  final sd = sarDir(fs, _d(p['step']), _d(p['max']));
  final window = _i(p['window']);
  if (i < window) return false;
  var n = 0;
  for (var q = i - window + 1; q <= i; q++) {
    if (!sd[q].isNaN && !sd[q - 1].isNaN && sd[q] != sd[q - 1]) n++;
  }
  return n >= _i(p['flips']);
}

bool bigCandle(FeatureSet fs, int i, Map p) {
  final lb = _i(p['lookback']);
  if (i < lb + 2) return false;
  var avg = 0.0;
  for (var q = i - 1 - lb; q < i - 1; q++) {
    avg += (fs.c[q] - fs.o[q]).abs();
  }
  avg /= lb;
  return avg > 0 && [i - 1, i].any((q) => (fs.c[q] - fs.o[q]).abs() > _d(p['mult']) * avg);
}

bool maFar(FeatureSet fs, int i, Map p) {
  final ma = maLine(fs, p['ma'] as String, _i(p['period']));
  final a = fs.atr[i];
  if (a.isNaN || ma[i].isNaN) return false;
  return (fs.c[i] - ma[i]).abs() > _d(p['atr']) * a;
}
