/// Testable strategy conditions — the same closed catalogue as strategy/conditions.py.
///
/// Anything that cannot be expressed here is reported as *untestable* instead of being guessed.
library;

import 'chart_patterns.dart';
import 'custom_indicators.dart' as ci;
import 'po_indicators.dart' as po;
import 'features.dart';

typedef Cond = Map<String, dynamic>;

const patternNames = [
  'hammer', 'hanging_man', 'shooting_star', 'inverted_hammer', 'doji', 'marubozu', //
  'bullish_engulfing', 'bearish_engulfing', 'morning_star', 'evening_star', 'inside_bar',
];

double _n(Object? v) => (v as num).toDouble();
int _i(Object? v) => (v as num).toInt();

bool _lt(List<double> x, int i, double v) => !x[i].isNaN && x[i] < v;
bool _gt(List<double> x, int i, double v) => !x[i].isNaN && x[i] > v;

bool _di((List<double>, List<double>, List<double>) a, int i, bool bull) {
  final (_, pdi, mdi) = a;
  return !pdi[i].isNaN && (bull ? pdi[i] > mdi[i] : mdi[i] > pdi[i]);
}

bool _near(FeatureSet fs, int i, String kind, double atrMult) {
  final a = fs.atr[i];
  return fs.levels(i).any((lv) => lv.$2 == kind && (lv.$1 - fs.c[i]).abs() <= atrMult * a);
}

bool _breakout(FeatureSet fs, int i, bool up) {
  if (i < 1) return false;
  for (final lv in fs.levels(i - 1)) {
    final p = lv.$1; // levels known before this candle
    if (up && fs.c[i - 1] < p && p < fs.c[i]) return true;
    if (!up && fs.c[i - 1] > p && p > fs.c[i]) return true;
  }
  return false;
}

/// No level of `kind` between the close and atrMult ATR beyond it (room for the trade to run).
bool _room(FeatureSet fs, int i, String kind, double atrMult) {
  final a = fs.atr[i], c = fs.c[i];
  if (a.isNaN) return false;
  for (final lv in fs.levels(i)) {
    if (lv.$2 != kind) continue;
    final d = kind == 'resistance' ? lv.$1 - c : c - lv.$1;
    if (0 <= d && d <= atrMult * a) return false;
  }
  return true;
}

bool _cross(List<double> a, List<double> b, int i, bool up) {
  if (i < 1 || a[i - 1].isNaN || b[i - 1].isNaN || a[i].isNaN || b[i].isNaN) return false;
  return up ? a[i - 1] <= b[i - 1] && a[i] > b[i] : a[i - 1] >= b[i - 1] && a[i] < b[i];
}

bool _streak(FeatureSet fs, int i, int n, bool up) {
  if (i < n - 1) return false;
  for (var j = i - n + 1; j <= i; j++) {
    if (up ? !(fs.c[j] > fs.o[j]) : !(fs.c[j] < fs.o[j])) return false;
  }
  return true;
}

const emaPeriods = [5, 9, 13, 21, 50, 200];

const _ma = {'ma': 'ema', 'period': 20};
const _sar = {'step': 0.02, 'max': 0.2};
const _alligator = {'jaw': 13, 'jaw_shift': 8, 'teeth': 8, 'teeth_shift': 5, 'lips': 5, 'lips_shift': 3};

bool _ints(Map p, List<String> keys, int lo, int hi) => keys.every((k) => p[k] is int && (p[k] as int) >= lo && (p[k] as int) <= hi);

class CondSpec {
  const CondSpec(this.params, this.ar, this.en, this.fn);
  final Map<String, dynamic> params;
  final String ar, en;
  final bool Function(FeatureSet fs, int i, Cond p) fn;
}

final Map<String, CondSpec> catalog = {
  'rsi_below': CondSpec({'value': 30}, 'RSI أقل من {value}', 'RSI below {value}',
      (fs, i, p) => _lt(po.rsiS(fs, p), i, _n(p['value']))),
  'rsi_above': CondSpec({'value': 70}, 'RSI أعلى من {value}', 'RSI above {value}',
      (fs, i, p) => _gt(po.rsiS(fs, p), i, _n(p['value']))),
  'macd_cross_up': CondSpec({}, 'تقاطع MACD صاعد', 'MACD bullish cross',
      (fs, i, p) => i > 0 && fs.macdHist[i - 1] <= 0 && 0 < fs.macdHist[i]),
  'macd_cross_down': CondSpec({}, 'تقاطع MACD هابط', 'MACD bearish cross',
      (fs, i, p) => i > 0 && fs.macdHist[i - 1] >= 0 && 0 > fs.macdHist[i]),
  'macd_positive': CondSpec({}, 'هيستوجرام MACD موجب', 'MACD histogram positive', (fs, i, p) => fs.macdHist[i] > 0),
  'macd_negative': CondSpec({}, 'هيستوجرام MACD سالب', 'MACD histogram negative', (fs, i, p) => fs.macdHist[i] < 0),
  'price_above_ema': CondSpec({'period': 21}, 'السعر فوق EMA {period}', 'price above EMA {period}',
      (fs, i, p) => fs.c[i] > fs.ema[(p['period'] as num).toInt()]![i]),
  'price_below_ema': CondSpec({'period': 21}, 'السعر تحت EMA {period}', 'price below EMA {period}',
      (fs, i, p) => fs.c[i] < fs.ema[(p['period'] as num).toInt()]![i]),
  'ema_bull_alignment': CondSpec({}, 'EMA 9 > 21 > 50', 'EMA 9 > 21 > 50',
      (fs, i, p) => fs.ema[9]![i] > fs.ema[21]![i] && fs.ema[21]![i] > fs.ema[50]![i]),
  'ema_bear_alignment': CondSpec({}, 'EMA 9 < 21 < 50', 'EMA 9 < 21 < 50',
      (fs, i, p) => fs.ema[9]![i] < fs.ema[21]![i] && fs.ema[21]![i] < fs.ema[50]![i]),
  'bb_below_lower': CondSpec({}, 'الإغلاق تحت بولينجر السفلي', 'close below lower Bollinger', (fs, i, p) => fs.c[i] < po.bbS(fs, p).$1[i]),
  'bb_above_upper': CondSpec({}, 'الإغلاق فوق بولينجر العلوي', 'close above upper Bollinger', (fs, i, p) => fs.c[i] > po.bbS(fs, p).$2[i]),
  'trend_up': CondSpec({}, 'اتجاه صاعد', 'uptrend', (fs, i, p) => fs.trend(i) == 'up'),
  'trend_down': CondSpec({}, 'اتجاه هابط', 'downtrend', (fs, i, p) => fs.trend(i) == 'down'),
  'trend_sideways': CondSpec({}, 'سوق عرضي', 'sideways', (fs, i, p) => fs.trend(i) == 'sideways'),
  'near_support': CondSpec({'atr': 0.6}, 'قرب دعم ({atr} ATR)', 'near support ({atr} ATR)',
      (fs, i, p) => _near(fs, i, 'support', _n(p['atr']))),
  'near_resistance': CondSpec({'atr': 0.6}, 'قرب مقاومة ({atr} ATR)', 'near resistance ({atr} ATR)',
      (fs, i, p) => _near(fs, i, 'resistance', _n(p['atr']))),
  'breakout_up': CondSpec({}, 'اختراق مقاومة', 'breakout above a level', (fs, i, p) => _breakout(fs, i, true)),
  'breakdown': CondSpec({}, 'كسر دعم', 'breakdown below a level', (fs, i, p) => _breakout(fs, i, false)),
  'pattern': CondSpec({'name': 'bullish_engulfing'}, 'نمط {name}', 'pattern {name}',
      (fs, i, p) => fs.patterns(i).contains(p['name'])),
  'chart_pattern': CondSpec({'name': 'double_bottom'}, 'كسر نموذج {name}', '{name} break',
      (fs, i, p) => chartPatterns[p['name']]!(fs, i)),
  'room_above': CondSpec({'atr': 1.0}, 'لا مقاومة خلال {atr} ATR فوق السعر', 'no resistance within {atr} ATR above',
      (fs, i, p) => _room(fs, i, 'resistance', _n(p['atr']))),
  'room_below': CondSpec({'atr': 1.0}, 'لا دعم خلال {atr} ATR تحت السعر', 'no support within {atr} ATR below',
      (fs, i, p) => _room(fs, i, 'support', _n(p['atr']))),
  'ma_retest_up': CondSpec({..._ma, 'slope': 3, 'flip': 3, 'within': 10, ..._sar},
      'اختراق {ma} {period} للأعلى ثم أول عودة تلمسه وشمعة خضراء (SAR تحت الشموع)',
      '{ma} {period} breakout up, first retest touch, then a green candle (SAR below)', (fs, i, p) => ci.maRetest(fs, i, p, true)),
  'ma_retest_down': CondSpec({..._ma, 'slope': 3, 'flip': 3, 'within': 10, ..._sar},
      'اختراق {ma} {period} للأسفل ثم أول عودة تلمسه وشمعة حمراء (SAR فوق الشموع)',
      '{ma} {period} breakout down, first retest touch, then a red candle (SAR above)', (fs, i, p) => ci.maRetest(fs, i, p, false)),
  'ma_pullback_up': CondSpec({..._ma, 'slope': 3, 'trend': 5, 'pull': 3, ..._sar},
      'تصحيح 1-{pull} شموع حمراء فوق {ma} {period} الصاعد ثم شمعة خضراء (SAR تحت الشموع)',
      '1-{pull} red candles pull back above a rising {ma} {period}, then a green candle (SAR below)', (fs, i, p) => ci.maPullback(fs, i, p, true)),
  'ma_pullback_down': CondSpec({..._ma, 'slope': 3, 'trend': 5, 'pull': 3, ..._sar},
      'تصحيح 1-{pull} شموع خضراء تحت {ma} {period} الهابط ثم شمعة حمراء (SAR فوق الشموع)',
      '1-{pull} green candles pull back below a falling {ma} {period}, then a red candle (SAR above)', (fs, i, p) => ci.maPullback(fs, i, p, false)),
  'sar_trend_up': CondSpec({'dots': 2, ..._sar}, '{dots} نقاط SAR على الأقل تحت السعر وصاعدة ({step}/{max})',
      'at least {dots} SAR dots below price, rising ({step}/{max})', (fs, i, p) => ci.sarTrend(fs, i, p, true)),
  'sar_trend_down': CondSpec({'dots': 2, ..._sar}, '{dots} نقاط SAR على الأقل فوق السعر وهابطة ({step}/{max})',
      'at least {dots} SAR dots above price, falling ({step}/{max})', (fs, i, p) => ci.sarTrend(fs, i, p, false)),
  'fractal_break_up': CondSpec({}, 'أغلق السعر فوق آخر فراكتل علوي', 'closed above the last high fractal', (fs, i, p) => ci.fractalBreak(fs, i, true, _i(p['period'] ?? 2))),
  'fractal_break_down': CondSpec({}, 'أغلق السعر تحت آخر فراكتل سفلي', 'closed below the last low fractal', (fs, i, p) => ci.fractalBreak(fs, i, false, _i(p['period'] ?? 2))),
  'fractal_room_above': CondSpec({'atr': 0.5}, 'لا فراكتل علوي خلال {atr} ATR فوق السعر', 'no high fractal within {atr} ATR above',
      (fs, i, p) => ci.fractalRoom(fs, i, p, true)),
  'fractal_room_below': CondSpec({'atr': 0.5}, 'لا فراكتل سفلي خلال {atr} ATR تحت السعر', 'no low fractal within {atr} ATR below',
      (fs, i, p) => ci.fractalRoom(fs, i, p, false)),
  'ma_flat': CondSpec({..._ma, 'slope': 3, 'atr': 0.1, 'window': 10, 'crosses': 3}, '{ma} {period} مسطح أو قطعته الشموع {crosses} مرات في آخر {window}',
      '{ma} {period} flat or crossed {crosses} times in the last {window} candles', (fs, i, p) => ci.maFlat(fs, i, p)),
  'sar_choppy': CondSpec({'window': 10, 'flips': 2, ..._sar}, 'SAR انقلب {flips} مرات أو أكثر في آخر {window} شموع',
      'SAR flipped {flips}+ times in the last {window} candles', (fs, i, p) => ci.sarChoppy(fs, i, p)),
  'big_candle': CondSpec({'mult': 2.0, 'lookback': 10}, 'شمعة ضخمة (أكبر من {mult}× متوسط الأجسام)', 'huge candle (body over {mult}x the average)',
      (fs, i, p) => ci.bigCandle(fs, i, p)),
  'ma_far': CondSpec({..._ma, 'atr': 1.5}, 'السعر بعيد أكثر من {atr} ATR عن {ma} {period}', 'price more than {atr} ATR away from {ma} {period}',
      (fs, i, p) => ci.maFar(fs, i, p)),
  'alligator_down': CondSpec({..._alligator}, 'التمساح هابط ({jaw}/{jaw_shift}، {teeth}/{teeth_shift}، {lips}/{lips_shift})',
      'Alligator down ({jaw}/{jaw_shift}, {teeth}/{teeth_shift}, {lips}/{lips_shift})', (fs, i, p) => ci.alligatorDir(fs, i, p, true)),
  'alligator_up': CondSpec({..._alligator}, 'التمساح صاعد ({jaw}/{jaw_shift}، {teeth}/{teeth_shift}، {lips}/{lips_shift})',
      'Alligator up ({jaw}/{jaw_shift}, {teeth}/{teeth_shift}, {lips}/{lips_shift})', (fs, i, p) => ci.alligatorDir(fs, i, p, false)),
  'momentum_bars_down': CondSpec({'period': 11, 'window': 5}, 'أعمدة الزخم ({period}) حمراء وهابطة', 'Momentum ({period}) bars red and falling',
      (fs, i, p) => ci.momentumBars(fs, i, p, true)),
  'momentum_bars_up': CondSpec({'period': 11, 'window': 5}, 'أعمدة الزخم ({period}) خضراء وصاعدة', 'Momentum ({period}) bars green and rising',
      (fs, i, p) => ci.momentumBars(fs, i, p, false)),
  'macd_below': CondSpec({'fast': 12, 'slow': 26, 'signal': 9, 'within': 3}, 'خط MACD ({fast},{slow},{signal}) قطع خط الإشارة للأسفل وبقي تحته',
      'MACD ({fast},{slow},{signal}) crossed below its signal line and stays below', (fs, i, p) => ci.macdSide(fs, i, p, true)),
  'macd_above': CondSpec({'fast': 12, 'slow': 26, 'signal': 9, 'within': 3}, 'خط MACD ({fast},{slow},{signal}) قطع خط الإشارة للأعلى وبقي فوقه',
      'MACD ({fast},{slow},{signal}) crossed above its signal line and stays above', (fs, i, p) => ci.macdSide(fs, i, p, false)),
  'market': CondSpec({'condition': 'trending'}, 'سوق {condition}', 'market {condition}',
      (fs, i, p) => fs.marketCondition(i) == p['condition']),
  'bullish_candle': CondSpec({}, 'شمعة صاعدة', 'bullish candle', (fs, i, p) => fs.c[i] > fs.o[i]),
  'bearish_candle': CondSpec({}, 'شمعة هابطة', 'bearish candle', (fs, i, p) => fs.c[i] < fs.o[i]),
  'stoch_below': CondSpec({'value': 20}, 'ستوكاستيك أقل من {value}', 'Stochastic below {value}',
      (fs, i, p) => _lt(po.stochS(fs, p).$1, i, _n(p['value']))),
  'stoch_above': CondSpec({'value': 80}, 'ستوكاستيك أعلى من {value}', 'Stochastic above {value}',
      (fs, i, p) => _gt(po.stochS(fs, p).$1, i, _n(p['value']))),
  'stoch_cross_up': CondSpec({}, 'تقاطع ستوكاستيك صاعد', 'Stochastic bullish cross',
      (fs, i, p) => _cross(po.stochS(fs, p).$1, po.stochS(fs, p).$2, i, true)),
  'stoch_cross_down': CondSpec({}, 'تقاطع ستوكاستيك هابط', 'Stochastic bearish cross',
      (fs, i, p) => _cross(po.stochS(fs, p).$1, po.stochS(fs, p).$2, i, false)),
  'adx_above': CondSpec({'value': 25}, 'ADX أعلى من {value} (اتجاه قوي)', 'ADX above {value} (strong trend)',
      (fs, i, p) => _gt(po.adxS(fs, p).$1, i, _n(p['value']))),
  'adx_below': CondSpec({'value': 20}, 'ADX أقل من {value} (لا اتجاه)', 'ADX below {value} (no trend)',
      (fs, i, p) => _lt(po.adxS(fs, p).$1, i, _n(p['value']))),
  'di_bull': CondSpec({}, '+DI فوق -DI', '+DI above -DI', (fs, i, p) => _di(po.adxS(fs, p), i, true)),
  'di_bear': CondSpec({}, '-DI فوق +DI', '-DI above +DI', (fs, i, p) => _di(po.adxS(fs, p), i, false)),
  'sar_bull': CondSpec({}, 'Parabolic SAR تحت السعر', 'Parabolic SAR below price', (fs, i, p) => fs.sarDir[i] == 1.0),
  'sar_bear': CondSpec({}, 'Parabolic SAR فوق السعر', 'Parabolic SAR above price', (fs, i, p) => fs.sarDir[i] == -1.0),
  'sar_flip_up': CondSpec({}, 'انقلاب SAR للأعلى', 'SAR flips up',
      (fs, i, p) => i > 0 && fs.sarDir[i] == 1.0 && fs.sarDir[i - 1] == -1.0),
  'sar_flip_down': CondSpec({}, 'انقلاب SAR للأسفل', 'SAR flips down',
      (fs, i, p) => i > 0 && fs.sarDir[i] == -1.0 && fs.sarDir[i - 1] == 1.0),
  'ema_cross_up': CondSpec({'fast': 5, 'slow': 13}, 'تقاطع EMA {fast} فوق EMA {slow}', 'EMA {fast} crosses above EMA {slow}',
      (fs, i, p) => _cross(fs.ema[(p['fast'] as num).toInt()]!, fs.ema[(p['slow'] as num).toInt()]!, i, true)),
  'ema_cross_down': CondSpec({'fast': 5, 'slow': 13}, 'تقاطع EMA {fast} تحت EMA {slow}', 'EMA {fast} crosses below EMA {slow}',
      (fs, i, p) => _cross(fs.ema[(p['fast'] as num).toInt()]!, fs.ema[(p['slow'] as num).toInt()]!, i, false)),
  'candle_streak_up': CondSpec({'n': 3}, '{n} شموع صاعدة متتالية', '{n} bullish candles in a row',
      (fs, i, p) => _streak(fs, i, (p['n'] as num).toInt(), true)),
  'candle_streak_down': CondSpec({'n': 3}, '{n} شموع هابطة متتالية', '{n} bearish candles in a row',
      (fs, i, p) => _streak(fs, i, (p['n'] as num).toInt(), false)),
  'momentum_up': CondSpec({'atr': 1.0}, 'زخم صاعد', 'upward momentum',
      (fs, i, p) => i >= 10 && (fs.c[i] - fs.c[i - 10]) > _n(p['atr']) * fs.atr[i]),
  'momentum_down': CondSpec({'atr': 1.0}, 'زخم هابط', 'downward momentum',
      (fs, i, p) => i >= 10 && (fs.c[i - 10] - fs.c[i]) > _n(p['atr']) * fs.atr[i]),
  // Pocket Option indicators (CCI, Williams %R, SuperTrend, …) — po_indicators.dart
  for (final e in po.poSpecs.entries) e.key: CondSpec(e.value.$1, e.value.$2, e.value.$3, e.value.$4),
};

/// Raised for an invalid strategy definition (the API maps it to 400, like Python's ValueError).
class StrategyError implements Exception {
  StrategyError(this.message);
  final String message;
  @override
  String toString() => message;
}

Cond validate(Map cond) {
  final cid = cond['id'];
  final spec = catalog[cid];
  if (spec == null) throw StrategyError("unknown condition '$cid'");
  final params = {...spec.params, for (final e in cond.entries) if (e.key != 'id') e.key as String: e.value};
  final unknown = params.keys.toSet().difference(spec.params.keys.toSet()).difference((po.optional[cid] ?? const {}).keys.toSet()).toList()
    ..sort();
  if (unknown.isNotEmpty) throw StrategyError('unknown parameters for $cid: $unknown');
  if (cid == 'pattern' && !patternNames.contains(params['name'])) throw StrategyError("unknown pattern '${params['name']}'");
  if (cid == 'chart_pattern' && !chartPatternNames.contains(params['name'])) {
    throw StrategyError("unknown chart pattern '${params['name']}'");
  }
  if (cid == 'market' && !const ['trending', 'ranging', 'volatile'].contains(params['condition'])) {
    throw StrategyError('market condition must be trending, ranging or volatile');
  }
  if ((cid == 'price_above_ema' || cid == 'price_below_ema') && !emaPeriods.contains(params['period'])) {
    throw StrategyError('EMA period must be one of 5, 9, 13, 21, 50, 200');
  }
  if ((cid == 'ema_cross_up' || cid == 'ema_cross_down') &&
      !(emaPeriods.contains(params['fast']) && emaPeriods.contains(params['slow']) &&
          (params['fast'] as num) < (params['slow'] as num))) {
    throw StrategyError('EMA cross needs fast < slow, both in 5, 9, 13, 21, 50, 200');
  }
  if ((cid == 'alligator_down' || cid == 'alligator_up') &&
      !(_ints(params, const ['jaw', 'teeth', 'lips'], 1, 300) && _ints(params, const ['jaw_shift', 'teeth_shift', 'lips_shift'], 0, 100))) {
    throw StrategyError('Alligator periods must be 1..300 and shifts 0..100');
  }
  if ((cid == 'momentum_bars_down' || cid == 'momentum_bars_up') &&
      !(_ints(params, const ['period'], 1, 200) && _ints(params, const ['window'], 1, 20))) {
    throw StrategyError('Momentum period must be 1..200 and window 1..20');
  }
  if ((cid == 'macd_below' || cid == 'macd_above') &&
      !(_ints(params, const ['fast', 'slow'], 1, 300) && (params['fast'] as int) < (params['slow'] as int) &&
          _ints(params, const ['signal'], 1, 100) && _ints(params, const ['within'], 1, 10))) {
    throw StrategyError('MACD needs 1 <= fast < slow <= 300, signal 1..100, within 1..10');
  }
  _checkMaSar(cid, params);
  final poError = po.poCheck(cid, params) ?? po.checkOptional(cid, params);
  if (poError != null) throw StrategyError(poError);
  if ((cid == 'candle_streak_up' || cid == 'candle_streak_down') && !const [2, 3, 4, 5, 6].contains(params['n'])) {
    throw StrategyError('candle streak length must be 2..6');
  }
  return {'id': cid, ...params};
}

Map<String, dynamic> validateDefinition(Map d) {
  List<Cond> side(String s) => [for (final c in ((d[s] as Map?)?['all'] as List? ?? const [])) validate(c as Map)];
  final out = <String, dynamic>{
    'long': {'all': side('long')},
    'short': {'all': side('short')},
    'veto': [for (final c in (d['veto'] as List? ?? const [])) validate(c as Map)],
    'duration_sec': (d['duration_sec'] as num? ?? 120).toInt(),
    'untestable': [...(d['untestable'] as List? ?? const [])],
  };
  if ((out['long']['all'] as List).isEmpty && (out['short']['all'] as List).isEmpty) {
    throw StrategyError('a strategy needs at least one long or short entry condition');
  }
  final dur = out['duration_sec'] as int;
  if (dur < 5 || dur > 86400) throw StrategyError('duration_sec must be between 5 and 86400');
  return out;
}

bool holds(FeatureSet fs, int i, Cond cond) => catalog[cond['id']]!.fn(fs, i, cond);

const _chartPatternAr = {
  'double_top': 'القمة المزدوجة (بيع)', 'double_bottom': 'القاع المزدوج (شراء)', 'head_shoulders': 'الرأس والكتفين (بيع)', //
  'bull_flag': 'العلم الصاعد (شراء)', 'ascending_triangle': 'المثلث الصاعد (شراء)',
  'gap_retest_bull': 'الفجوة الصاعدة: عودة السعر إليها (شراء)', 'gap_retest_bear': 'الفجوة الهابطة: عودة السعر إليها (بيع)',
  'three_white_soldiers': 'الجنود البيض الثلاثة (شراء)', 'three_black_crows': 'الغربان السود الثلاثة (بيع)',
};

String describe(Cond cond, [String lang = 'en']) {
  if (lang == 'ar' && cond['id'] == 'chart_pattern') {
    final n = cond['name'];
    final soldiers = n == 'three_white_soldiers' || n == 'three_black_crows'; // a candle pattern, not a break
    return '${soldiers ? 'نموذج' : 'كسر نموذج'} ${_chartPatternAr[n] ?? n}';
  }
  var tpl = lang == 'ar' ? catalog[cond['id']]!.ar : catalog[cond['id']]!.en;
  for (final e in cond.entries) {
    if (e.key != 'id') tpl = tpl.replaceAll('{${e.key}}', '${e.value}');
  }
  return tpl + po.optionalSuffix(cond);
}

const _ranges = {
  'period': (1, 300), 'slope': (1, 20), 'flip': (0, 10), 'within': (1, 30), 'trend': (1, 30), 'pull': (1, 5), //
  'window': (2, 50), 'crosses': (1, 50), 'flips': (1, 50), 'lookback': (2, 50), 'dots': (1, 20),
};
const _maSarIds = {
  'ma_retest_up', 'ma_retest_down', 'ma_pullback_up', 'ma_pullback_down', 'fractal_room_above', 'fractal_room_below', //
  'ma_flat', 'sar_choppy', 'big_candle', 'ma_far', 'sar_trend_up', 'sar_trend_down',
};

void _checkMaSar(String cid, Map<String, dynamic> params) {
  if (!_maSarIds.contains(cid)) return;
  if (params.containsKey('ma') && !const ['ema', 'sma'].contains(params['ma'])) {
    throw StrategyError('moving average type must be ema or sma');
  }
  for (final e in _ranges.entries) {
    final v = params[e.key];
    if (params.containsKey(e.key) && !(v is int && v >= e.value.$1 && v <= e.value.$2)) {
      throw StrategyError('${e.key} must be a whole number ${e.value.$1}..${e.value.$2}');
    }
  }
  if (params.containsKey('step') &&
      !(params['step'] is num && params['max'] is num && _n(params['step']) >= 0.001 && _n(params['step']) <= _n(params['max']) && _n(params['max']) <= 1)) {
    throw StrategyError('SAR needs 0.001 <= step <= max <= 1');
  }
  if (params.containsKey('atr') && !(params['atr'] is num && _n(params['atr']) >= 0 && _n(params['atr']) <= 10)) {
    throw StrategyError('atr must be 0..10');
  }
  if (params.containsKey('mult') && !(params['mult'] is num && _n(params['mult']) >= 1 && _n(params['mult']) <= 10)) {
    throw StrategyError('mult must be 1..10');
  }
}

const _expensive = {
  'near_support': 3, 'near_resistance': 3, 'breakout_up': 3, 'breakdown': 3, 'pattern': 2, 'chart_pattern': 3, 'room_above': 3, 'room_below': 3, 'alligator_down': 1, 'alligator_up': 1, 'ma_retest_up': 1, 'ma_retest_down': 1, 'ma_pullback_up': 1, 'ma_pullback_down': 1, //
  'fractal_room_above': 1, 'fractal_room_below': 1, 'macd_below': 1, 'macd_above': 1, //
  'trend_up': 2, 'trend_down': 2, 'trend_sideways': 2, 'market': 2,
};

/// Cheap conditions first (AND is order-independent, so the result is identical).
List<Cond> _byCost(List conds) {
  final l = [for (final c in conds) c as Cond];
  final idx = {for (var q = 0; q < l.length; q++) l[q]: q};
  l.sort((a, b) {
    final x = (_expensive[a['id']] ?? 0).compareTo(_expensive[b['id']] ?? 0);
    return x != 0 ? x : idx[a]!.compareTo(idx[b]!);
  });
  return l;
}

/// 'BUY' / 'SELL' / null at closed bar i. Vetoes block both sides; a bar matching both sides is skipped.
String? signalAt(FeatureSet fs, int i, Map definition) {
  if (!fs.ready(i)) return null;
  if ((definition['veto'] as List).any((c) => holds(fs, i, c as Cond))) return null;
  final longAll = definition['long']['all'] as List, shortAll = definition['short']['all'] as List;
  final longOk = longAll.isNotEmpty && _byCost(longAll).every((c) => holds(fs, i, c));
  final shortOk = shortAll.isNotEmpty && _byCost(shortAll).every((c) => holds(fs, i, c));
  if (longOk && !shortOk) return 'BUY';
  if (shortOk && !longOk) return 'SELL';
  return null;
}
