/// Translate extracted rules into testable conditions (port of strategy/translate.py).
/// Deterministic, no guessing: anything without a testable equivalent stays *untestable* text.
library;

import 'dart:convert';

const conceptMap = <String, Map<String, List<Map<String, dynamic>>>>{
  'rsi': {'long': [], 'short': []}, // needs overbought/oversold to be meaningful
  'oversold': {
    'long': [{'id': 'rsi_below', 'value': 30}],
    'short': [{'id': 'rsi_below', 'value': 30}]
  },
  'overbought': {
    'long': [{'id': 'rsi_above', 'value': 70}],
    'short': [{'id': 'rsi_above', 'value': 70}]
  },
  'support': {
    'long': [{'id': 'near_support'}],
    'short': [{'id': 'near_support'}]
  },
  'resistance': {
    'long': [{'id': 'near_resistance'}],
    'short': [{'id': 'near_resistance'}]
  },
  'uptrend': {
    'long': [{'id': 'trend_up'}],
    'short': [{'id': 'trend_up'}]
  },
  'downtrend': {
    'long': [{'id': 'trend_down'}],
    'short': [{'id': 'trend_down'}]
  },
  'trend': {
    'long': [{'id': 'trend_up'}],
    'short': [{'id': 'trend_down'}]
  },
  'engulfing': {
    'long': [{'id': 'pattern', 'name': 'bullish_engulfing'}],
    'short': [{'id': 'pattern', 'name': 'bearish_engulfing'}]
  },
  'hammer': {
    'long': [{'id': 'pattern', 'name': 'hammer'}],
    'short': [{'id': 'pattern', 'name': 'hanging_man'}]
  },
  'shooting_star': {
    'long': [{'id': 'pattern', 'name': 'inverted_hammer'}],
    'short': [{'id': 'pattern', 'name': 'shooting_star'}]
  },
  'doji': {
    'long': [{'id': 'pattern', 'name': 'doji'}],
    'short': [{'id': 'pattern', 'name': 'doji'}]
  },
  'morning_star': {
    'long': [{'id': 'pattern', 'name': 'morning_star'}],
    'short': []
  },
  'evening_star': {
    'long': [],
    'short': [{'id': 'pattern', 'name': 'evening_star'}]
  },
  'macd': {
    'long': [{'id': 'macd_cross_up'}],
    'short': [{'id': 'macd_cross_down'}]
  },
  'bollinger': {
    'long': [{'id': 'bb_below_lower'}],
    'short': [{'id': 'bb_above_upper'}]
  },
  'moving_average': {
    'long': [{'id': 'price_above_ema', 'period': 21}],
    'short': [{'id': 'price_below_ema', 'period': 21}]
  },
  'breakout': {
    'long': [{'id': 'breakout_up'}],
    'short': [{'id': 'breakdown'}]
  },
  'momentum': {
    'long': [{'id': 'momentum_up'}],
    'short': [{'id': 'momentum_down'}]
  },
  'volatility': {
    'long': [{'id': 'market', 'condition': 'volatile'}],
    'short': [{'id': 'market', 'condition': 'volatile'}]
  },
  'candle_close': {'long': [], 'short': []}, // every condition is already evaluated on a closed candle
  'double_top': {
    'long': [],
    'short': [{'id': 'chart_pattern', 'name': 'double_top'}]
  },
  'double_bottom': {
    'long': [{'id': 'chart_pattern', 'name': 'double_bottom'}],
    'short': []
  },
  'head_shoulders': {
    'long': [],
    'short': [{'id': 'chart_pattern', 'name': 'head_shoulders'}]
  },
  'bull_flag': {
    'long': [{'id': 'chart_pattern', 'name': 'bull_flag'}],
    'short': []
  },
  'ascending_triangle': {
    'long': [{'id': 'chart_pattern', 'name': 'ascending_triangle'}],
    'short': []
  },
  'three_white_soldiers': {
    'long': [{'id': 'chart_pattern', 'name': 'three_white_soldiers'}],
    'short': []
  },
  'three_black_crows': {
    'long': [],
    'short': [{'id': 'chart_pattern', 'name': 'three_black_crows'}]
  },
  // "check for nearby resistance / support": the trade needs room — no level within 1 ATR in its way
  'resistance_check': {
    'long': [{'id': 'room_above'}],
    'short': [{'id': 'room_above'}]
  },
  'support_check': {
    'long': [{'id': 'room_below'}],
    'short': [{'id': 'room_below'}]
  },
  'alligator': {
    'long': [{'id': 'alligator_up'}],
    'short': [{'id': 'alligator_down'}]
  },
  'momentum_bars': {
    'long': [{'id': 'momentum_bars_up'}],
    'short': [{'id': 'momentum_bars_down'}]
  },
  'macd_signal': {
    'long': [{'id': 'macd_above'}],
    'short': [{'id': 'macd_below'}]
  },
  'sideways': {
    'long': [{'id': 'trend_sideways'}],
    'short': [{'id': 'trend_sideways'}]
  },
  'cci': {
    'long': [{'id': 'cci_below'}],
    'short': [{'id': 'cci_above'}]
  },
  'williams_r': {
    'long': [{'id': 'wpr_below'}],
    'short': [{'id': 'wpr_above'}]
  },
  'awesome': {
    'long': [{'id': 'ao_bull'}],
    'short': [{'id': 'ao_bear'}]
  },
  'accelerator': {
    'long': [{'id': 'ac_bull'}],
    'short': [{'id': 'ac_bear'}]
  },
  'supertrend': {
    'long': [{'id': 'supertrend_up'}],
    'short': [{'id': 'supertrend_down'}]
  },
  'keltner': {
    'long': [{'id': 'keltner_below'}],
    'short': [{'id': 'keltner_above'}]
  },
  'donchian': {
    'long': [{'id': 'donchian_break_up'}],
    'short': [{'id': 'donchian_break_down'}]
  },
  'envelopes': {
    'long': [{'id': 'envelope_below'}],
    'short': [{'id': 'envelope_above'}]
  },
  'aroon': {
    'long': [{'id': 'aroon_bull'}],
    'short': [{'id': 'aroon_bear'}]
  },
  'demarker': {
    'long': [{'id': 'demarker_below'}],
    'short': [{'id': 'demarker_above'}]
  },
  'bulls_power': {
    'long': [{'id': 'bulls_power_above_zero'}],
    'short': [{'id': 'bulls_power_falling'}]
  },
  'bears_power': {
    'long': [{'id': 'bears_power_rising'}],
    'short': [{'id': 'bears_power_below_zero'}]
  },
  'roc': {
    'long': [{'id': 'roc_above'}],
    'short': [{'id': 'roc_below'}]
  },
  'osma': {
    'long': [{'id': 'osma_above_zero'}],
    'short': [{'id': 'osma_below_zero'}]
  },
  'stochastic': {
    'long': [{'id': 'stoch_below', 'value': 20}],
    'short': [{'id': 'stoch_above', 'value': 80}]
  },
  'sar': {
    'long': [{'id': 'sar_bull'}],
    'short': [{'id': 'sar_bear'}]
  },
  'adx': {
    'long': [{'id': 'adx_above', 'value': 25}],
    'short': [{'id': 'adx_above', 'value': 25}]
  },
  'fractal': {
    'long': [{'id': 'fractal_break_up'}],
    'short': [{'id': 'fractal_break_down'}]
  },
  'vortex': {
    'long': [{'id': 'vortex_bull'}],
    'short': [{'id': 'vortex_bear'}]
  },
  'schaff': {
    'long': [{'id': 'stc_cross_up'}],
    'short': [{'id': 'stc_cross_down'}]
  },
  'ichimoku': {
    'long': [{'id': 'ichimoku_above_cloud'}],
    'short': [{'id': 'ichimoku_below_cloud'}]
  },
  'zigzag': {
    'long': [{'id': 'zigzag_up'}],
    'short': [{'id': 'zigzag_down'}]
  },
  'fractal_chaos': {
    'long': [{'id': 'fcb_break_up'}],
    'short': [{'id': 'fcb_break_down'}]
  },
  'bb_width': {
    'long': [{'id': 'bbw_expanding'}],
    'short': [{'id': 'bbw_expanding'}]
  },
  'squeeze': {
    'long': [{'id': 'bbw_squeeze'}],
    'short': [{'id': 'bbw_squeeze'}]
  },
  'gap_retest': {
    'long': [{'id': 'chart_pattern', 'name': 'gap_retest_bull'}],
    'short': [{'id': 'chart_pattern', 'name': 'gap_retest_bear'}]
  },
};

const untestableConcepts = {'news', 'liquidity', 'supply_demand', 'volume', 'atr', 'pin_bar'};

/// A chart pattern's own break replaces the generic "breakout above/below a level".
const patternConcepts = {
  'double_top', 'double_bottom', 'head_shoulders', 'bull_flag', 'ascending_triangle', 'gap_retest', //
  'three_white_soldiers', 'three_black_crows',
};
const soldierConcepts = {'three_white_soldiers', 'three_black_crows'};

List<Map<String, dynamic>> _dedup(List<Map<String, dynamic>> conds) {
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final c in conds) {
    final key = jsonEncode((c.entries.toList()..sort((a, b) => a.key.compareTo(b.key))).map((e) => [e.key, e.value]).toList());
    if (seen.add(key)) out.add({...c});
  }
  return out;
}

/// `rules`: [{'text', 'actions', 'conditions'}] (approved rule items). Returns a strategy definition.
Map<String, dynamic> translateRules(List<Map<String, dynamic>> rules, {int durationSec = 120}) {
  final longC = <Map<String, dynamic>>[], shortC = <Map<String, dynamic>>[], veto = <Map<String, dynamic>>[];
  final untestable = <String>[], used = <String>[];
  for (final r in rules) {
    final acts = {...(r['actions'] as List? ?? const [])};
    var concepts = {...(r['conditions'] as List? ?? const []).cast<String>()}.toList()..sort();
    if (concepts.any(patternConcepts.contains)) concepts = [for (final c in concepts) if (c != 'breakout' && c != 'trend') c];
    if (concepts.any(soldierConcepts.contains)) {
      concepts = [for (final c in concepts) if (c != 'uptrend' && c != 'downtrend') c]; // the pattern includes the move before it
    }
    // a named indicator setting replaces the generic word ("momentum bars" → Momentum indicator; "signal line" → MACD side)
    for (final (specific, generic) in const [('momentum_bars', 'momentum'), ('macd_signal', 'macd')]) {
      if (concepts.contains(specific)) concepts = [for (final c in concepts) if (c != generic) c];
    }
    // an oscillator named with "overbought / oversold" means ITS levels, not RSI's; "SuperTrend" is not "the trend"
    if (concepts.any(const {'cci', 'williams_r', 'demarker', 'schaff', 'stochastic'}.contains)) {
      concepts = [for (final c in concepts) if (c != 'overbought' && c != 'oversold') c];
    }
    if (concepts.contains('supertrend') || concepts.contains('schaff')) concepts = [for (final c in concepts) if (c != 'trend') c];
    if (concepts.contains('fractal_chaos')) concepts = [for (final c in concepts) if (c != 'fractal') c]; // not the plain fractal break
    // a named Bollinger setup replaces the plain "Bollinger" (close outside the bands)
    if (concepts.contains('bb_width') || concepts.contains('squeeze')) {
      final sq = concepts.contains('squeeze');
      concepts = [for (final c in concepts) if (c != 'bollinger' && !(c == 'bb_width' && sq)) c];
    }
    for (final (check, level) in const [('resistance_check', 'resistance'), ('support_check', 'support')]) {
      if (concepts.contains(check)) concepts = [for (final c in concepts) if (c != level) c]; // the check, not "trade at it"
    }
    final bad = concepts.where((c) => untestableConcepts.contains(c) || !conceptMap.containsKey(c));
    if (bad.isNotEmpty || concepts.isEmpty) {
      untestable.add(r['text'] as String);
      continue;
    }
    if (acts.contains('act_avoid')) {
      veto.addAll([for (final k in concepts) ...conceptMap[k]!['long']!]);
    } else if (acts.contains('act_buy') && !acts.contains('act_sell')) {
      longC.addAll([for (final k in concepts) ...conceptMap[k]!['long']!]);
    } else if (acts.contains('act_sell') && !acts.contains('act_buy')) {
      shortC.addAll([for (final k in concepts) ...conceptMap[k]!['short']!]);
    } else if (acts.length == 1 &&
        acts.contains('act_enter') &&
        concepts.every((k) =>
            conceptMap[k]!['long']!.isNotEmpty &&
            conceptMap[k]!['short']!.isNotEmpty &&
            jsonEncode(conceptMap[k]!['long']) != jsonEncode(conceptMap[k]!['short']))) {
      // "enter" without a side, on a setup that has a side of its own (gap retest: with the move)
      longC.addAll([for (final k in concepts) ...conceptMap[k]!['long']!]);
      shortC.addAll([for (final k in concepts) ...conceptMap[k]!['short']!]);
    } else {
      untestable.add(r['text'] as String); // exit-only or ambiguous direction
      continue;
    }
    used.add(r['text'] as String);
  }
  return {
    'long': {'all': _dedup(longC)},
    'short': {'all': _dedup(shortC)},
    'veto': _dedup(veto),
    'duration_sec': durationSec,
    'untestable': untestable,
    'translated_rules': used,
  };
}
