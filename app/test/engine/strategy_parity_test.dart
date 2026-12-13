@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:uata_app/engine/analysis/analyzer.dart';
import 'package:uata_app/engine/signal/decision.dart';
import 'package:uata_app/engine/strategy/backtest.dart';
import 'package:uata_app/engine/strategy/conditions.dart' as cd;
import 'package:uata_app/engine/strategy/chart_patterns.dart' show chartPatternNames;
import 'package:uata_app/engine/strategy/features.dart';
import 'package:uata_app/engine/strategy/translate.dart';

import 'parity.dart';

FeatureSet fsOf(List<Map<String, double>> s) => FeatureSet([for (final c in s) c['open']!], [for (final c in s) c['high']!],
    [for (final c in s) c['low']!], [for (final c in s) c['close']!]);

final params = <String, List<Map<String, dynamic>>>{
  'rsi_below': [{}, {'value': 40}, {'value': 40, 'period': 7}],
  'rsi_above': [{}, {'value': 60}, {'period': 21}],
  'bb_below_lower': [{}, {'period': 10, 'deviation': 1.5}],
  'bb_above_upper': [{}, {'period': 30, 'deviation': 2.5}],
  'stoch_cross_up': [{}, {'k': 5, 'd': 3, 'smooth': 3}],
  'stoch_cross_down': [{}, {'k': 9, 'd': 2, 'smooth': 1}],
  'di_bull': [{}, {'period': 7}], 'di_bear': [{}, {'period': 21}],
  'vortex_bull': [{}, {'period': 7}], 'vortex_bear': [{}], 'vortex_cross_up': [{}, {'period': 21}], 'vortex_cross_down': [{}],
  'stc_above': [{}, {'fast': 12, 'slow': 26, 'cycle': 5, 'value': 50}], 'stc_below': [{}],
  'stc_cross_up': [{}, {'cycle': 5}], 'stc_cross_down': [{}],
  'ichimoku_above_cloud': [{}, {'tenkan': 7, 'kijun': 22, 'senkou': 44}], 'ichimoku_below_cloud': [{}],
  'ichimoku_tk_cross_up': [{}], 'ichimoku_tk_cross_down': [{}, {'tenkan': 5, 'kijun': 13, 'senkou': 30}],
  'zigzag_up': [{}, {'depth': 5, 'backstep': 2}], 'zigzag_down': [{}],
  'zigzag_turn_up': [{}, {'depth': 5, 'backstep': 2}], 'zigzag_turn_down': [{}],
  'fcb_break_up': [{}, {'period': 3}], 'fcb_break_down': [{}, {'period': 5}],
  'bbw_squeeze': [{}, {'period': 10, 'deviation': 1.5, 'lookback': 20}], 'bbw_expanding': [{}, {'bars': 2}],
  'atr_rising': [{}, {'period': 7, 'bars': 2}], 'atr_falling': [{}],
  'price_above_ema': [{}, {'period': 9}, {'period': 50}, {'period': 5}, {'period': 13}, {'period': 200}],
  'price_below_ema': [{}, {'period': 9}, {'period': 200}],
  'stoch_below': [{}, {'value': 30}, {'value': 50}, {'value': 30, 'k': 5, 'd': 3, 'smooth': 2}],
  'stoch_above': [{}, {'value': 70}, {'value': 50}],
  'adx_above': [{}, {'value': 15}, {'value': 35}, {'value': 20, 'period': 7}],
  'adx_below': [{}, {'value': 30}],
  'ema_cross_up': [{}, {'fast': 9, 'slow': 21}, {'fast': 21, 'slow': 50}],
  'ema_cross_down': [{}, {'fast': 9, 'slow': 21}],
  'candle_streak_up': [{}, {'n': 2}, {'n': 5}],
  'candle_streak_down': [{}, {'n': 2}],
  'near_support': [{}, {'atr': 1.5}],
  'near_resistance': [{}, {'atr': 1.5}],
  'pattern': [
    for (final p in cd.patternNames) {'name': p}
  ],
  'alligator_down': [{}, {'jaw': 16, 'jaw_shift': 7, 'teeth': 9, 'teeth_shift': 6, 'lips': 5, 'lips_shift': 4}],
  'alligator_up': [{}, {'jaw': 16, 'jaw_shift': 7, 'teeth': 9, 'teeth_shift': 6, 'lips': 5, 'lips_shift': 4}],
  'momentum_bars_down': [{}, {'period': 5, 'window': 3}],
  'momentum_bars_up': [{}, {'period': 5, 'window': 3}],
  'macd_below': [{}, {'fast': 11}],
  'macd_above': [{}, {'fast': 11}],
  'ma_retest_up': [{}, {'ma': 'sma', 'period': 14, 'within': 15, 'flip': 5}, {'step': 0.03, 'max': 0.3}],
  'ma_retest_down': [{}, {'ma': 'sma', 'period': 14, 'within': 15, 'flip': 5}],
  'ma_pullback_up': [{}, {'ma': 'sma', 'period': 10, 'trend': 3, 'pull': 2}],
  'ma_pullback_down': [{}, {'ma': 'sma', 'period': 10, 'trend': 3}],
  'sar_trend_up': [{}, {'step': 0.001, 'max': 0.1}, {'step': 0.001, 'max': 0.1, 'dots': 4}],
  'sar_trend_down': [{}, {'step': 0.001, 'max': 0.1}, {'dots': 3}],
  'cci_above': [{}, {'period': 14, 'value': 150}],
  'cci_below': [{}, {'period': 14}],
  'cci_cross_up': [{}, {'value': 0}],
  'cci_cross_down': [{}, {'value': 0}],
  'wpr_above': [{}, {'period': 7, 'value': -10}],
  'wpr_below': [{}, {'period': 7}],
  'ao_bull': [{}], 'ao_bear': [{}], 'ao_cross_up': [{}], 'ao_cross_down': [{}],
  'ac_bull': [{}], 'ac_bear': [{}],
  'supertrend_up': [{}, {'period': 7, 'mult': 2.0}],
  'supertrend_down': [{}, {'period': 7, 'mult': 2.0}],
  'supertrend_flip_up': [{}, {'period': 7, 'mult': 1.5}],
  'supertrend_flip_down': [{}, {'period': 7, 'mult': 1.5}],
  'keltner_above': [{}, {'period': 10, 'mult': 1.5}],
  'keltner_below': [{}, {'period': 10, 'mult': 1.5}],
  'donchian_break_up': [{}, {'period': 10}],
  'donchian_break_down': [{}, {'period': 10}],
  'envelope_above': [{}, {'period': 20, 'deviation': 0.05}],
  'envelope_below': [{}, {'period': 20, 'deviation': 0.05}],
  'aroon_bull': [{}, {'period': 25, 'value': 50}],
  'aroon_bear': [{}, {'period': 25, 'value': 50}],
  'demarker_above': [{}, {'period': 7, 'value': 0.6}],
  'demarker_below': [{}, {'period': 7, 'value': 0.4}],
  'bulls_power_above_zero': [{}, {'period': 21}], 'bulls_power_falling': [{}],
  'bears_power_below_zero': [{}, {'period': 21}], 'bears_power_rising': [{}],
  'roc_above': [{}, {'period': 5, 'value': 0.1}],
  'roc_below': [{}, {'period': 5, 'value': -0.1}],
  'osma_above_zero': [{}, {'fast': 5, 'slow': 35, 'signal': 5}], 'osma_below_zero': [{}],
  'osma_rising': [{}, {'fast': 5, 'slow': 35, 'signal': 5}], 'osma_falling': [{}],
  'fractal_break_up': [{}, {'period': 3}, {'period': 5}],
  'fractal_break_down': [{}, {'period': 2}, {'period': 4}],
  'fractal_room_above': [{}, {'atr': 1.0}, {'atr': 1.0, 'period': 3}],
  'fractal_room_below': [{}, {'atr': 1.0}],
  'ma_flat': [{}, {'ma': 'sma', 'period': 30, 'atr': 0.2, 'crosses': 2}],
  'sar_choppy': [{}, {'flips': 3, 'window': 20}],
  'big_candle': [{}, {'mult': 1.5, 'lookback': 5}],
  'ma_far': [{}, {'atr': 0.8, 'period': 50}],
  'chart_pattern': [
    for (final p in chartPatternNames) {'name': p}
  ],
  'market': [{'condition': 'trending'}, {'condition': 'ranging'}, {'condition': 'volatile'}],
  'momentum_up': [{}, {'atr': 0.5}],
  'momentum_down': [{}, {'atr': 0.5}],
};

final defn = {
  'long': {
    'all': [{'id': 'trend_up'}, {'id': 'bullish_candle'}]
  },
  'short': {
    'all': [{'id': 'trend_down'}, {'id': 'bearish_candle'}]
  },
  'veto': [{'id': 'market', 'condition': 'volatile'}],
  'duration_sec': 60,
};

void main() {
  test('every condition on every bar, trend, market condition and S/R levels match Python', () async {
    for (final seed in [1, 2, 3]) {
      final s = series(seed, n: 400, drift: (seed - 2) * 0.0003, vol: seed == 3 ? 0.002 : 0.0008);
      final py = await python({'op': 'conditions', 'series': s, 'params': params, 'definition': defn}) as Map;
      final fs = fsOf(s);
      final def = cd.validateDefinition(defn);
      for (final cid in cd.catalog.keys) {
        for (final p in (params[cid] ?? const [<String, dynamic>{}])) {
          final c = cd.validate({'id': cid, ...p});
          final key = "$cid:${_pyJson(p)}";
          expect([for (var i = 0; i < fs.n; i++) cd.holds(fs, i, c)], py[key], reason: 'seed $seed $key');
        }
      }
      expect([for (var i = 0; i < fs.n; i++) cd.signalAt(fs, i, def)], py['_signal'], reason: 'signals seed $seed');
      expect([for (var i = 0; i < fs.n; i++) fs.trend(i)], py['_trend']);
      expect([for (var i = 0; i < fs.n; i++) fs.marketCondition(i)], py['_market']);
      expectSame([for (var i = 0; i < fs.n; i++) [for (final lv in fs.levels(i)) [lv.$1, lv.$2, lv.$3]]], py['_levels']);
    }
  }, skip: paritySkip);

  test('backtests match Python (trades, metrics, OOS split, gate)', () async {
    final cases = [
      {'series': series(11, n: 1500, drift: 0.0002), 'definition': defn, 'timeframe_sec': 30},
      {'series': series(12, n: 1500), 'definition': defn, 'timeframe_sec': 30, 'payout': 0.8, 'in_sample': 0.5},
      {
        'series': series(13, n: 1200, vol: 0.002),
        'definition': {
          'long': {
            'all': [{'id': 'rsi_below', 'value': 35}, {'id': 'near_support', 'atr': 1.0}]
          },
          'short': {
            'all': [{'id': 'rsi_above', 'value': 65}, {'id': 'near_resistance', 'atr': 1.0}]
          },
          'duration_sec': 180,
        },
        'timeframe_sec': 60,
        'synthetic': true,
      },
      {
        'series': series(14, n: 1000, drift: -0.0002),
        'definition': {
          'long': {
            'all': [{'id': 'breakout_up'}]
          },
          'short': {
            'all': [{'id': 'breakdown'}, {'id': 'macd_negative'}]
          },
          'duration_sec': 90,
        },
        'timeframe_sec': 30,
      },
    ];
    final py = await python({'op': 'backtest', 'cases': cases}) as List;
    for (var k = 0; k < cases.length; k++) {
      final c = cases[k];
      final r = runBacktest(fsOf(c['series'] as List<Map<String, double>>), cd.validateDefinition(c['definition'] as Map),
          c['timeframe_sec'] as int,
          payout: (c['payout'] as num? ?? 0.85).toDouble(), inSample: (c['in_sample'] as num? ?? 0.7).toDouble());
      r['gate'] = gate(r, synthetic: c['synthetic'] == true);
      expect((py[k] as Map)['all']['trades'], greaterThan(0), reason: 'case $k should trade');
      expectSame(r, py[k], path: 'case$k');
    }
  }, skip: paritySkip);

  test('14-step decisions match Python (WAIT reasons and BUY/SELL)', () async {
    final settings = {
      'candle_timeframe_sec': 30, 'min_data_quality_to_signal': 0.6, 'min_confluence_factors': 3,
      'min_confidence_to_signal': 0.65, 'trade_duration_min_sec': 60, 'trade_duration_max_sec': 180,
    };
    Map<String, dynamic> reading(List<Map<String, double>> s, {double quality = 0.9, bool usable = true, int? tf}) => {
          'usable': usable, 'data_quality': quality, 'timeframe_sec': tf, 'abstain_reasons': usable ? [] : ['blurry'],
          'candles': [
            for (var i = 0; i < s.length; i++)
              {
                'status': i == s.length - 1 ? 'possibly_forming' : 'closed',
                for (final k in ['open', 'high', 'low', 'close']) 'rel_$k': s[i][k],
                'y_open': i, 'y_close': i, 'y_high': i, 'y_low': i,
              }
          ],
        };
    Map<String, dynamic> strat(int id, Map def, {int tf = 30, double exp = 0.1, String status = 'approved'}) => {
          'id': id, 'name': 'S$id', 'version': 1, 'status': status, 'definition': cd.validateDefinition(def),
          'latest_backtest': {
            'qualifies': true, 'params': {'timeframe_sec': tf},
            'out_of_sample': {
              'trades': 40, 'win_rate': 0.6, 'win_rate_ci95': [0.45, 0.73], 'expectancy_per_trade': exp,
              'significant_edge': false, 'by_condition': {}
            },
          },
        };
    final buyDef = {
      'long': {
        'all': [{'id': 'bullish_candle'}]
      },
      'duration_sec': 60
    };
    final sellDef = {
      'short': {
        'all': [{'id': 'bearish_candle'}]
      },
      'duration_sec': 60
    };
    final up = series(21, n: 120, drift: 0.0006), down = series(22, n: 120, drift: -0.0006);
    final cases = [
      {'reading': reading(up, usable: false), 'settings': settings, 'strategies': []},
      {'reading': reading(up, quality: 0.4), 'settings': settings, 'strategies': []},
      {'reading': reading(up, tf: 60), 'settings': settings, 'strategies': []},
      {'reading': reading(up.sublist(0, 20)), 'settings': settings, 'strategies': []},
      {'reading': reading(up), 'settings': settings, 'strategies': []},
      {'reading': reading(up), 'settings': settings, 'strategies': [strat(1, buyDef, tf: 60)]},
      {'reading': reading(up.sublist(0, 40)), 'settings': settings, 'strategies': [strat(1, buyDef)]},
      for (final s in [up, down, series(23, n: 120), series(24, n: 120, drift: 0.0004), series(25, n: 120, drift: -0.0004)])
        {
          'reading': reading(s),
          'settings': settings,
          'strategies': [strat(1, buyDef), strat(2, sellDef, exp: 0.2)],
          'knowledge': [{'title': 'Trend rule'}],
        },
      {'reading': reading(up), 'settings': {...settings, 'min_confluence_factors': 9}, 'strategies': [strat(1, buyDef)]},
      {'reading': reading(up), 'settings': {...settings, 'trade_duration_min_sec': 120}, 'strategies': [strat(1, buyDef)]},
      {'reading': reading(up), 'settings': {...settings, 'min_confidence_to_signal': 0.99}, 'strategies': [strat(1, buyDef)]},
      // strategy conditions alone: the confluence and the estimate are shown, not required
      for (final s in [up, down, series(23, n: 120)])
        {
          'reading': reading(s),
          'settings': {...settings, 'min_confluence_factors': 9, 'min_confidence_to_signal': 0.99, 'strategy_only_signals': true},
          'strategies': [strat(1, buyDef), strat(2, sellDef, exp: 0.2)],
        },
    ];
    final py = await python({'op': 'decide', 'cases': cases}) as List;
    var signals = 0;
    for (var k = 0; k < cases.length; k++) {
      final c = cases[k];
      final tech = analyzeReading(c['reading'] as Map<String, dynamic>);
      final dec = decide(c['reading'] as Map, tech, c['settings'] as Map, [for (final s in c['strategies'] as List) s as Map],
          knowledge: (c['knowledge'] as List?)?.cast<Map>());
      expectSame(tech, (py[k] as Map)['technical'], path: 'case$k.technical');
      expectSame(dec.toJson(), (py[k] as Map)['decision'], path: 'case$k.decision');
      if (dec.signal != 'WAIT') signals++;
    }
    expect(signals, greaterThan(0), reason: 'at least one case must reach BUY/SELL');
    // with the same impossible thresholds, only "strategy conditions alone" lets the tested strategy through
    final only = [
      for (var k = cases.length - 3; k < cases.length; k++) ((py[k] as Map)['decision'] as Map)['signal']
    ];
    expect(only.where((x) => x != 'WAIT'), isNotEmpty, reason: '$only');
  }, skip: paritySkip);

  test('rule translation matches Python', () async {
    final cases = [
      [
        [
          {'text': 'buy oversold at support', 'actions': ['act_buy'], 'conditions': ['oversold', 'support']},
          {'text': 'sell engulfing with the trend', 'actions': ['act_sell'], 'conditions': ['engulfing', 'trend']},
          {'text': 'do not enter on news', 'actions': ['act_avoid'], 'conditions': ['news']},
          {'text': 'avoid volatility', 'actions': ['act_avoid'], 'conditions': ['volatility']},
          {'text': 'exit at resistance', 'actions': ['act_exit'], 'conditions': ['resistance']},
          {'text': 'buy oversold at support again', 'actions': ['act_buy'], 'conditions': ['support', 'oversold']},
        ],
        90
      ],
      [
        [
          {'text': 'double top neckline, sell', 'actions': ['act_sell'], 'conditions': ['breakout', 'double_top']},
          {'text': 'head and shoulders, trend done', 'actions': ['act_sell'], 'conditions': ['breakout', 'head_shoulders', 'trend']},
          {'text': 'enter at the gap', 'actions': ['act_enter'], 'conditions': ['gap_retest']},
          {'text': 'enter at support', 'actions': ['act_enter'], 'conditions': ['support']},
          {'text': 'bull flag breaks out', 'actions': ['act_buy'], 'conditions': ['breakout', 'bull_flag']},
          {'text': 'soldiers after a downtrend, room above', 'actions': ['act_buy'],
            'conditions': ['downtrend', 'resistance', 'resistance_check', 'three_white_soldiers']},
          {'text': 'crows, nearby support check', 'actions': ['act_sell'], 'conditions': ['support', 'support_check', 'three_black_crows', 'uptrend']},
          {'text': 'alligator, momentum bars red, macd under the signal line', 'actions': ['act_sell'],
            'conditions': ['alligator', 'macd', 'macd_signal', 'momentum', 'momentum_bars']},
          {'text': 'alligator up, green bars, above the signal line', 'actions': ['act_buy'],
            'conditions': ['alligator', 'macd_signal', 'momentum_bars']},
          {'text': 'avoid sideways markets', 'actions': ['act_avoid'], 'conditions': ['sideways']},
          {'text': 'cci oversold, buy', 'actions': ['act_buy'], 'conditions': ['cci', 'oversold']},
          {'text': 'supertrend with the trend, sell', 'actions': ['act_sell'], 'conditions': ['supertrend', 'trend']},
          {'text': 'keltner, donchian, aroon, osma', 'actions': ['act_buy'], 'conditions': ['aroon', 'donchian', 'keltner', 'osma']},
          {'text': 'bears power, demarker, roc, envelopes', 'actions': ['act_sell'],
            'conditions': ['bears_power', 'demarker', 'envelopes', 'overbought', 'roc']},
          {'text': 'ao, ac, bulls, williams', 'actions': ['act_buy'], 'conditions': ['accelerator', 'awesome', 'bulls_power', 'williams_r']},
          {'text': 'vortex, ichimoku, zigzag', 'actions': ['act_buy'], 'conditions': ['ichimoku', 'vortex', 'zigzag']},
          {'text': 'schaff trend overbought, chaos bands', 'actions': ['act_sell'],
            'conditions': ['fractal_chaos', 'overbought', 'schaff', 'trend']},
          {'text': 'bollinger squeeze, enter on the break', 'actions': ['act_buy'], 'conditions': ['bb_width', 'bollinger', 'squeeze']},
          {'text': 'avoid when the bollinger bands width widens', 'actions': ['act_avoid'], 'conditions': ['bb_width', 'bollinger']},
        ],
        60
      ],
    ];
    final py = await python({'op': 'translate', 'cases': cases}) as List;
    for (var k = 0; k < cases.length; k++) {
      final c = cases[k];
      expectSame(translateRules([for (final r in c[0] as List) r as Map<String, dynamic>], durationSec: c[1] as int), py[k]);
    }
  }, skip: paritySkip);
}

/// json.dumps(params, sort_keys=True) as Python writes it.
String _pyJson(Map p) {
  final keys = p.keys.map((k) => '$k').toList()..sort();
  return '{${keys.map((k) => '"$k": ${p[k] is String ? '"${p[k]}"' : p[k]}').join(', ')}}';
}
