/// Indicators with user-chosen settings (Alligator, Momentum, MACD) — port of strategy/custom_indicators.py,
/// operation for operation (plain sequential sums), checked by the parity test. Strictly causal.
library;

import '../analysis/indicators.dart' as ind;
import 'features.dart';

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
