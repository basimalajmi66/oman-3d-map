import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uata_app/engine/strategy/conditions.dart' show describe;
import 'package:uata_app/l10n/strings.dart';
import 'package:uata_app/lite/active_strategy.dart';
import 'package:uata_app/lite/lite_alert.dart';
import 'package:uata_app/lite/lite_controller.dart';
import 'package:uata_app/lite/lite_early.dart';
import 'package:uata_app/lite/lite_home.dart';
import 'package:uata_app/lite/lite_library.dart';
import 'package:uata_app/lite/lite_paper.dart';
import 'package:uata_app/lite/lite_trade.dart';
import 'package:uata_app/state/app_state.dart';
import 'package:uata_app/ui/overlay/overlay_app.dart';

import '../engine/parity.dart';
import '../fake_engine.dart';

/// Closed candles as the engine returns them (relative prices).
List<Map<String, dynamic>> candles(List<Map<String, double>> s) => [
      for (final c in s) {'status': 'closed', 'rel_open': c['open'], 'rel_high': c['high'], 'rel_low': c['low'], 'rel_close': c['close']},
    ];

/// A fall, then a steady rise: RSI becomes overbought somewhere in the rise (a SELL run starts there).
List<Map<String, dynamic>> vee() {
  final down = series(5, n: 90, drift: -0.002, vol: 0.0004);
  return candles([...down, ...series(6, n: 90, drift: 0.002, vol: 0.0004, start: down.last['close']!)]);
}

/// The candles up to the first one on which the strategy gives `side` after not giving it (the start of a run).
List<Map<String, dynamic>> runStart(ActiveStrategy s, List<Map<String, dynamic>> all, String side) {
  for (var n = 60; n <= all.length; n++) {
    final now = s.evaluate({'usable': true, 'candles': all.sublist(0, n)}).$1;
    final before = s.evaluate({'usable': true, 'candles': all.sublist(0, n - 1)}).$1;
    if (now == side && before != side) return all.sublist(0, n);
  }
  throw StateError('no start of a $side run');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a strategy text becomes one small rule per sentence; what cannot be checked is listed', () {
    final s = ActiveStrategy.fromText(
        'If RSI is overbought, sell. When the MACD crosses up, buy for 1 minute. Do not enter when there is news. '
        'Avoid trading when volatility is high.',
        name: 'test', source: 'text');
    expect(s.rules, hasLength(2));
    expect(s.rules.first.describe('en').single, startsWith('SELL: RSI above 70'));
    expect(s.rules.last.describe('en').single, startsWith('BUY: MACD bullish cross'));
    expect(s.untestable.single, contains('news'));
    // "avoid … volatility" filters every entry rule
    expect([for (final r in s.rules) (r.definition['veto'] as List).map((c) => (c as Map)['id'])], everyElement(contains('market')));
    expect(ActiveStrategy.fromText('Nice weather today.', name: 'x', source: 'text').usable, isFalse);
  });

  test('a strategy written as BUY / SELL headings with points (the user\'s Three Soldiers / Crows text) is read exactly', () {
    const text = '''Three White Soldiers & Three Black Crows Strategy

BUY – Three White Soldiers:

- Identify a preceding downtrend.
- Detect 3 consecutive bullish candles.
- Each candle must close higher than the previous one.
- Confirm strong candle bodies and relatively small upper wicks.
- Check for nearby resistance.
- Generate BUY only after the third candle closes and confirmation is sufficient.

SELL – Three Black Crows:

- Identify a preceding uptrend.
- Detect 3 consecutive bearish candles.
- Check for nearby support.
- Generate SELL only after the third candle closes and confirmation is sufficient.

Trading Rules:

- Trade duration: 1–3 minutes.
- Output only: BUY, SELL, or WAIT.
- Never execute trades automatically.''';
    final s = ActiveStrategy.fromText(text, name: 'soldiers', source: 'text');
    expect(s.rules, hasLength(2));
    final buy = s.rules.firstWhere((r) => ((r.definition['long'] as Map)['all'] as List).isNotEmpty);
    expect((buy.definition['long'] as Map)['all'], [
      {'id': 'room_above', 'atr': 1.0},
      {'id': 'chart_pattern', 'name': 'three_white_soldiers'},
    ]);
    final sell = s.rules.firstWhere((r) => ((r.definition['short'] as Map)['all'] as List).isNotEmpty);
    expect((sell.definition['short'] as Map)['all'], [
      {'id': 'room_below', 'atr': 1.0},
      {'id': 'chart_pattern', 'name': 'three_black_crows'},
    ]);
    expect(buy.describe('ar').single, contains('الجنود البيض الثلاثة'));
  });

  test('a document in sections (the user\'s Alligator / Momentum / MACD PUT strategy) is applied as written', () {
    final text = File('test/lite/alligator_strategy.txt').readAsStringSync();
    final s = ActiveStrategy.fromText(text, name: 'alligator', source: 'text');
    expect(s.rules, hasLength(1));
    final d = s.rules.single.definition;
    expect((d['long'] as Map)['all'], isEmpty, reason: 'PUT only');
    final ids = {for (final c in (d['short'] as Map)['all'] as List) (c as Map)['id']: c};
    expect(ids.keys.toSet(), {'alligator_down', 'momentum_bars_down', 'macd_below'});
    expect(ids['alligator_down'], containsPair('jaw', 16));
    expect(ids['alligator_down'], containsPair('jaw_shift', 7));
    expect(ids['alligator_down'], containsPair('teeth', 9));
    expect(ids['alligator_down'], containsPair('teeth_shift', 6));
    expect(ids['alligator_down'], containsPair('lips', 5));
    expect(ids['alligator_down'], containsPair('lips_shift', 4));
    expect(ids['momentum_bars_down'], containsPair('period', 11));
    expect(ids['macd_below'], containsPair('fast', 11));
    expect({for (final v in d['veto'] as List) (v as Map)['id']}, {'market', 'trend_sideways'});
    expect(d['duration_sec'], 60);
    expect(s.notes, ['alligator:16/7,9/6,5/4', 'momentum:11', 'macd:11,26,9']);
    expect(ActiveStrategy.describeNote(s.notes.first, 'ar'), contains('16/7'));
    // kept across restarts with its notes
    expect(ActiveStrategy.fromJson(s.toJson()).notes, s.notes);
    // on a steady fall the three indicators agree → SELL; on a steady rise → nothing
    final down = series(7, n: 160, drift: -0.002, vol: 0.0004);
    final (side, _, why) = s.evaluate({'usable': true, 'candles': candles(down)});
    expect(side == 'SELL' || why == 'conditions_not_met', isTrue);
    final up = series(7, n: 160, drift: 0.002, vol: 0.0004);
    expect(s.evaluate({'usable': true, 'candles': candles(up)}).$1, isNull);
  });

  test('a title naming the indicators or PUT is neither an entry rule nor a source of settings', () {
    const text = '''ALLIGATOR + MOMENTUM + MACD PUT STRATEGY – 15 SECOND CANDLES, 60 SECOND TRADE

INDICATOR 1: ALLIGATOR
- Period settings: 167, 9, 6, 5, 4

INDICATOR 2: MOMENTUM
- Period: 11

INDICATOR 3: MACD
- Period: 11

PUT ENTRY CONDITIONS

CONDITION 1 – ALLIGATOR
- The three Alligator lines align downward and all move down.

CONDITION 2 – MOMENTUM
- The majority of the indicator bars are RED and moving down.

CONDITION 3 – MACD
- The Blue line crosses below the Red signal line and stays below it.
''';
    final s = ActiveStrategy.fromText(text, name: 'short', source: 'text');
    expect(s.rules, hasLength(1));
    expect(s.rules.single.text, 'PUT ENTRY CONDITIONS');
    expect(s.notes, ['alligator:16/7,9/6,5/4', 'momentum:11', 'macd:11,26,9']);
    final ids = {for (final c in (s.rules.single.definition['short'] as Map)['all'] as List) (c as Map)['id']: c};
    expect(ids['macd_below'], containsPair('fast', 11));
  });

  test('the moving average + Parabolic SAR + fractals strategy: two setups each side, filters, settings', () {
    final text = File('test/lite/ma_sar_strategy.txt').readAsStringSync();
    final s = ActiveStrategy.fromText(text, name: 'ma', source: 'text');
    expect(s.untestable, isEmpty);
    expect([for (final r in s.rules) r.text], [
      'CALL ENTRY CONDITIONS – SETUP 1 BREAKOUT', 'PUT ENTRY CONDITIONS – SETUP 1 BREAKOUT',
      'CALL ENTRY CONDITIONS – SETUP 2 PULLBACK', 'PUT ENTRY CONDITIONS – SETUP 2 PULLBACK',
    ]);
    List ids(int k, String side) => [for (final c in (s.rules[k].definition[side] as Map)['all'] as List) (c as Map)['id']];
    expect(ids(0, 'long'), ['ma_retest_up', 'fractal_room_above']);
    expect(ids(1, 'short'), ['ma_retest_down', 'fractal_room_below']);
    expect(ids(2, 'long'), ['ma_pullback_up', 'fractal_room_above']);
    expect(ids(3, 'short'), ['ma_pullback_down', 'fractal_room_below']);
    expect(ids(0, 'short'), isEmpty);
    expect([for (final v in s.rules.first.definition['veto'] as List) (v as Map)['id']], ['ma_flat', 'sar_choppy', 'big_candle', 'ma_far']);
    expect(s.notes, ['ma:ema,20', 'sar:0.02,0.2', 'fractal:optional']);
    // the settings written in the text reach every condition; "(OPTIONAL)" removed → the fractal close is required
    final s2 = ActiveStrategy.fromText(
        text.replaceFirst('Type: EMA', 'Type: SMA').replaceFirst('Period: 20', 'Period: 50').replaceFirst(' (OPTIONAL)', ''),
        name: 'ma', source: 'text');
    final r = s2.rules.first.definition;
    expect((r['long'] as Map)['all'], contains(containsPair('period', 50)));
    expect(((r['long'] as Map)['all'] as List).first, containsPair('ma', 'sma'));
    expect([for (final c in (r['long'] as Map)['all'] as List) (c as Map)['id']], contains('fractal_break_up'));
    expect((r['veto'] as List).firstWhere((v) => v['id'] == 'ma_far'), containsPair('period', 50));
    expect(s2.notes, contains('fractal:required'));
    expect(ActiveStrategy.describeNote('ma:sma,50', 'ar'), contains('SMA 50'));
  });

  test('the user\'s short Parabolic SAR rules (Arabic, settings in brackets) become one rule per side', () {
    const text = '''مؤشر Parabolic SAR (0.001 / 0.1)
شراء: نقطتان على الأقل تحت السعر بشكل مائل صاعد بعد الانقلاب.
بيع: نقطتان على الأقل فوق السعر بشكل مائل هابط بعد الانقلاب.''';
    final s = ActiveStrategy.fromText(text, name: 'sar', source: 'text');
    expect(s.untestable, isEmpty);
    expect(s.rules, hasLength(2));
    expect((s.rules[0].definition['long'] as Map)['all'], [
      {'id': 'sar_trend_up', 'dots': 2, 'step': 0.001, 'max': 0.1}
    ]);
    expect((s.rules[1].definition['short'] as Map)['all'], [
      {'id': 'sar_trend_down', 'dots': 2, 'step': 0.001, 'max': 0.1}
    ]);
    expect(s.notes, ['sar:0.001,0.1']);
    expect(s.rules[0].describe('ar').single, startsWith('شراء: 2 نقاط SAR'));
    // English, three dots, settings written as step / maximum
    final e = ActiveStrategy.fromText('Parabolic SAR step 0.02, maximum 0.2\nBUY: at least 3 dots below the price, rising.',
        name: 'e', source: 'text');
    expect((e.rules.single.definition['long'] as Map)['all'], [
      {'id': 'sar_trend_up', 'dots': 3, 'step': 0.02, 'max': 0.2}
    ]);
    // on a chart: a steady rise → BUY, a steady fall → SELL
    final up = series(5, n: 160, drift: 0.002, vol: 0.0004), down = series(5, n: 160, drift: -0.002, vol: 0.0004);
    expect(s.evaluate({'usable': true, 'candles': candles(up)}).$1, 'BUY');
    expect(s.evaluate({'usable': true, 'candles': candles(down)}).$1, 'SELL');
  });

  test('Pocket Option indicators in short sentences, with the settings written in the text', () {
    List conds(ActiveStrategy s, int k, String side) => (s.rules[k].definition[side] as Map)['all'] as List;
    final c = ActiveStrategy.fromText('CCI period 14\nBuy when CCI is oversold. Sell when CCI is overbought.', name: 'c', source: 'text');
    expect(c.rules, hasLength(2));
    expect(conds(c, 0, 'long'), [
      {'id': 'cci_below', 'period': 14, 'value': -100}
    ]);
    expect(conds(c, 1, 'short'), [
      {'id': 'cci_above', 'period': 14, 'value': 100}
    ]);
    expect(c.notes, ['set:CCI:14']);
    expect(ActiveStrategy.describeNote('set:CCI:14', 'ar'), 'إعداد CCI: 14');
    final st = ActiveStrategy.fromText('SuperTrend (7, 2.5)\nBuy when the SuperTrend is green. Sell when the SuperTrend is red.',
        name: 's', source: 'text');
    expect(conds(st, 0, 'long'), [
      {'id': 'supertrend_up', 'period': 7, 'mult': 2.5}
    ]);
    expect(conds(st, 1, 'short'), [
      {'id': 'supertrend_down', 'period': 7, 'mult': 2.5}
    ]);
    final w = ActiveStrategy.fromText('مؤشر ويليامز %R الفترة 7\nإذا كان مؤشر ويليامز في منطقة التشبع البيعي فاشترِ.', name: 'w', source: 'text');
    expect(conds(w, 0, 'long'), [
      {'id': 'wpr_below', 'period': 7, 'value': -80}
    ]);
    // numbers that do not fit are ignored (the indicator keeps its usual settings)
    final bad = ActiveStrategy.fromText('OsMA 26, 12, 9\nBuy when OsMA is positive.', name: 'o', source: 'text');
    expect(conds(bad, 0, 'long'), [
      {'id': 'osma_above_zero', 'fast': 12, 'slow': 26, 'signal': 9}
    ]);
    expect(bad.notes, isEmpty);
  });

  test('texts and pictures without buy / sell words: the side from the condition, or a proposal from the indicators', () {
    List conds(ActiveStrategy s, int k, String side) => (s.rules[k].definition[side] as Map)['all'] as List;
    final s = ActiveStrategy.fromText('السعر فوق سحابة إيشيموكو.\nالسعر تحت سحابة إيشيموكو.', name: 'i', source: 'image');
    expect(s.rules, hasLength(2));
    expect(conds(s, 0, 'long'), [
      {'id': 'ichimoku_above_cloud', 'tenkan': 9, 'kijun': 26, 'senkou': 52}
    ]);
    expect(conds(s, 1, 'short'), [
      {'id': 'ichimoku_below_cloud', 'tenkan': 9, 'kijun': 26, 'senkou': 52}
    ]);
    expect(s.notes, ['inferred:2']);
    expect(ActiveStrategy.describeNote('inferred:2', 'ar'), contains('استُنتج اتجاه 2 قاعدة'));
    // a chart picture whose only text is the indicator labels (with their settings)
    final p = ActiveStrategy.fromText('AUD/NZD OTC\nAlligator (13, 8, 5)\nParabolic SAR', name: 'p', source: 'image');
    expect(p.rules, hasLength(2));
    expect(conds(p, 0, 'long').map((c) => c['id']), ['alligator_up', 'sar_bull']);
    expect(conds(p, 1, 'short').map((c) => c['id']), ['alligator_down', 'sar_bear']);
    expect(p.notes, contains('proposed:2'));
    // nothing to read: no rule
    expect(ActiveStrategy.fromText('Welcome to my channel', name: 'n', source: 'video').usable, isFalse);
  });

  test('batch 3 indicators and the built-in indicators with the settings written in the text', () {
    List conds(ActiveStrategy s, int k, String side) => (s.rules[k].definition[side] as Map)['all'] as List;
    final ic = ActiveStrategy.fromText('Ichimoku (7, 22, 44)\nBuy when the price closes above the Ichimoku cloud. Sell below the Ichimoku cloud.',
        name: 'i', source: 'text');
    expect(conds(ic, 0, 'long'), [
      {'id': 'ichimoku_above_cloud', 'tenkan': 7, 'kijun': 22, 'senkou': 44}
    ]);
    expect(ic.notes, ['set:Ichimoku:7, 22, 44', 'inferred:1']); // "Sell below the cloud." has no "when"
    final v = ActiveStrategy.fromText('مؤشر الدوامة الفترة 21\nإذا كان مؤشر الدوامة صاعداً فاشترِ.', name: 'v', source: 'text');
    expect(conds(v, 0, 'long'), [
      {'id': 'vortex_bull', 'period': 21}
    ]);
    final z = ActiveStrategy.fromText('ZigZag (12, 5, 3)\nBuy when the ZigZag turns up.', name: 'z', source: 'text');
    expect(conds(z, 0, 'long'), [
      {'id': 'zigzag_up', 'depth': 12, 'backstep': 3}
    ]);
    // the Bollinger Bands Width line does not set the plain Bollinger Bands, and the reverse
    final bw = ActiveStrategy.fromText('Bollinger Bands (10, 1.5)\nBollinger Bands Width (30, 2.5)\n'
        'Buy when the close is below the lower Bollinger band. Sell when the Bollinger bands squeeze.', name: 'b', source: 'text');
    expect(conds(bw, 0, 'long'), [
      {'id': 'bb_below_lower', 'period': 10, 'deviation': 1.5}
    ]);
    expect(conds(bw, 1, 'short'), [
      {'id': 'bbw_squeeze', 'period': 30, 'deviation': 2.5, 'lookback': 50}
    ]);
    final r = ActiveStrategy.fromText('RSI (7)\nBuy when RSI is oversold.', name: 'r', source: 'text');
    expect(conds(r, 0, 'long'), [
      {'id': 'rsi_below', 'value': 30, 'period': 7}
    ]);
    expect(describe(conds(r, 0, 'long').first as Map<String, dynamic>, 'ar'), 'RSI أقل من 30 (period 7)');
    // without settings in the text nothing changes
    final r0 = ActiveStrategy.fromText('Buy when RSI is oversold.', name: 'r', source: 'text');
    expect(conds(r0, 0, 'long'), [
      {'id': 'rsi_below', 'value': 30}
    ]);
  });

  test('three white soldiers after a decline give BUY on the third closed candle', () {
    // 60 quiet candles, a decline, then 3 strong bullish candles with small upper wicks, each closing higher
    final c = <Map<String, dynamic>>[];
    var p = 100.0;
    for (var q = 0; q < 60; q++) {
      final n = p + (q.isEven ? 0.05 : -0.05);
      c.add({'status': 'closed', 'rel_open': p, 'rel_high': (p > n ? p : n) + 0.04, 'rel_low': (p < n ? p : n) - 0.04, 'rel_close': n});
      p = n;
    }
    for (var q = 0; q < 9; q++) {
      final n = p - 0.25;
      c.add({'status': 'closed', 'rel_open': p, 'rel_high': p + 0.03, 'rel_low': n - 0.03, 'rel_close': n});
      p = n;
    }
    for (var q = 0; q < 3; q++) {
      final n = p + 0.3;
      c.add({'status': 'closed', 'rel_open': p, 'rel_high': n + 0.04, 'rel_low': p - 0.02, 'rel_close': n});
      p = n;
    }
    final s = ActiveStrategy.fromText('When there are 3 consecutive bullish candles, buy.', name: 's', source: 'text');
    final (side, rule, why) = s.evaluate({'usable': true, 'candles': c});
    expect(side, 'BUY', reason: '$why');
    expect(rule!.text, contains('bullish'));
    // two of the three only: nothing yet
    expect(s.evaluate({'usable': true, 'candles': c.sublist(0, c.length - 1)}).$1, isNull);
  });

  test('on a chart: the first rule that holds on the last closed candle gives the signal; too few candles → said so', () {
    // a strong rise: RSI ends well above 70 → "sell when overbought" fires
    final up = series(5, n: 120, drift: 0.002, vol: 0.0004);
    final s = ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'rsi', source: 'text');
    final (side, rule, why) = s.evaluate({'usable': true, 'candles': candles(up)});
    expect(side, 'SELL', reason: '$why');
    expect(rule!.text, contains('overbought'));
    final (side2, _, why2) = s.evaluate({'usable': true, 'candles': candles(up.sublist(0, 30))});
    expect(side2, isNull);
    expect(why2, 'few_candles');
    // a "buy when oversold" strategy stays quiet on the same rise
    final quiet = ActiveStrategy.fromText('If RSI is oversold, buy.', name: 'b', source: 'text');
    expect(quiet.evaluate({'usable': true, 'candles': candles(up)}).$3, 'conditions_not_met');
  });

  test('the active strategy is kept across restarts and replaces the engine signal in the floating window', () async {
    final e = FakeEngine();
    final state = AppState(engine: e, window: FakeWindow(), pollInterval: null);
    await state.init();
    final alerts = <String>[];
    final lite = LiteController(state, library: await LiteLibrary.load(),
        alert: LiteAlert(play: (side, {required vibrate, required sound}) async => alerts.add(side)));
    final s = ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'RSI video', source: 'video');
    await lite.activate(s);
    expect((await LiteLibrary.load()).active!.name, 'RSI video');
    final up = series(5, n: 120, drift: 0.002, vol: 0.0004);
    final start = runStart(s, vee(), 'SELL');
    final out = lite.adjust({'signal': 'WAIT', 'data_quality': 0.9, 'candles': start}, {'signal': 'WAIT', 'time': '10:00:00'});
    expect(out['signal'], 'SELL');
    expect(out['strategy'], 'RSI video');
    expect(out['reason'], contains('overbought'));
    expect(out['duration_sec'], e.settings['trade_duration_min_sec']);
    lite.adjust({'signal': 'WAIT', 'data_quality': 0.9, 'candles': start}, {'signal': 'WAIT', 'time': '10:00:05'});
    expect(alerts, ['SELL']); // the strip's new signal alerts once, not on every reading
    await lite.clear();
    expect(lite.decide({'candles': candles(up), 'data_quality': 0.9})['reason'], tr('ar', 'lite_wait_no_strategy'));
  });

  testWidgets('Lite home: write a strategy → review (rules, full text) → activate → shown as the active strategy',
      (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final e = FakeEngine();
    final state = AppState(engine: e, window: FakeWindow(), pollInterval: null);
    await state.init();
    final lite = LiteController(state);
    await tester.pumpWidget(LiteApp(state: state, lite: lite, pick: (_) async => null));
    await tester.pumpAndSettle();
    expect(find.text(tr('ar', 'lite_start')), findsOneWidget);
    expect(find.text(tr('ar', 'lite_none')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lite_add_text')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('lite_text')), 'إذا كان مؤشر القوة النسبية في منطقة التشبع البيعي فاشترِ لمدة دقيقة.');
    await tester.tap(find.byKey(const Key('lite_text_ok')));
    await tester.pumpAndSettle();
    expect(find.textContaining('شراء: RSI أقل من 30'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lite_activate')));
    await tester.pumpAndSettle();
    expect(find.text(tr('ar', 'lite_from_text')), findsWidgets); // the strategy's name on the card
    expect(find.textContaining('شراء: RSI أقل من 30'), findsOneWidget);
    expect(lite.active!.usable, isTrue);
    // no training, strategies, quick start, paper trading, statistics … in Lite
    for (final k in ['nav_training', 'nav_library', 'nav_log', 'btn_quick_start']) {
      expect(find.byKey(Key(k)), findsNothing);
    }
  });

  testWidgets('the strip in Lite: the active strategy and its rule instead of result buttons; no demo / real', (tester) async {
    tester.view.physicalSize = const Size(1600, 250);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final updates = StreamController<dynamic>();
    await tester.pumpWidget(OverlayApp(updates: updates.stream, onClose: () {}, send: (_) {}));
    updates.add({'live': true, 'lite': true, 'lang': 'ar', 'signal': 'SELL', 'duration_sec': 60, 'timeframe_sec': 30,
      'duration_min_sec': 60, 'strategy': 'RSI video', 'reason': 'القاعدة: If RSI is overbought, sell.',
      'read_bias': 'down', 'read_head': 'هبوط ↓ · قوية', 'read_step': tr('ar', 'read_sell')});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('overlay_strategy')), findsOneWidget);
    expect(find.textContaining('RSI video'), findsOneWidget);
    expect(find.byKey(const Key('overlay_quick')), findsNothing);
    expect(find.byKey(const Key('overlay_account_demo')), findsNothing);
    expect(find.byKey(const Key('overlay_read')), findsOneWidget); // the chart reading line stays
    await updates.close();
  });

  testWidgets('Lite settings: vibration and sound switches for the strip signal', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(engine: FakeEngine(), window: FakeWindow(), pollInterval: null);
    await state.init();
    final lite = LiteController(state, alert: LiteAlert(play: (s, {required vibrate, required sound}) async {}));
    await tester.pumpWidget(LiteApp(state: state, lite: lite, pick: (_) async => null));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lite_settings')));
    await tester.pumpAndSettle();
    expect(find.text(tr('ar', 'lite_alert_vibrate')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lite_alert_sound')));
    await tester.pumpAndSettle();
    expect((lite.alert.vibrate, lite.alert.sound), (true, false));
    expect((await LiteAlert.load()).sound, isFalse); // kept for the next start
  });

  test('early signal: just before the close the forming candle counts, and the strip marks the signal early',
      () async {
    final s = ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'RSI', source: 'text');
    final up = series(5, n: 120, drift: 0.002, vol: 0.0004);
    final all = candles(up);
    final shown = [...all.take(all.length - 1), {...all.last, 'status': 'possibly_forming'}];
    // the forming candle is left out normally, and taken as if closed when early
    expect(s.evaluate({'usable': true, 'candles': shown}, early: true), s.evaluate({'usable': true, 'candles': all}));
    final closedOnly = all.take(all.length - 1).toList();
    expect(s.evaluate({'usable': true, 'candles': shown}).$1, s.evaluate({'usable': true, 'candles': closedOnly}).$1);

    final e = FakeEngine();
    final state = AppState(engine: e, window: FakeWindow(), pollInterval: null);
    await state.init();
    final tf = state.settings['candle_timeframe_sec'] as int? ?? 30;
    var now = DateTime.fromMillisecondsSinceEpoch((1800000000 ~/ tf * tf + tf - 3) * 1000); // 3 s before a close
    final lite = LiteController(state,
        alert: LiteAlert(play: (side, {required vibrate, required sound}) async {}), early: LiteEarly(clock: () => now));
    await lite.activate(s);
    final start = runStart(s, vee(), 'SELL'); // early: the last candle (the forming one) starts the run
    final startShown = [...start.take(start.length - 1), {...start.last, 'status': 'possibly_forming'}];
    final out = lite.adjust({'data_quality': 0.9, 'candles': startShown}, {'signal': 'WAIT', 'time': 'x'});
    expect(out['signal'], 'SELL');
    expect(out['early'], isTrue);
    expect(out['reason'], startsWith(tr('ar', 'lite_early')));
    expect(out['time'], isNot('x')); // the real time, not the strip's clock running ahead
    now = now.add(Duration(seconds: tf ~/ 2)); // mid-candle (a button press): a normal reading
    final mid = lite.adjust({'data_quality': 0.9, 'candles': [...start, {...start.last, 'status': 'possibly_forming'}]},
        {'signal': 'WAIT', 'time': 'x'});
    expect(mid['early'], isFalse);
    expect(mid['reason'], isNot(startsWith(tr('ar', 'lite_early'))));
  });

  testWidgets('virtual trading: the strip shows the tally; the home card shows counts and the history', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(engine: FakeEngine(), window: FakeWindow(), pollInterval: null);
    await state.init();
    final tf = state.settings['candle_timeframe_sec'] as int? ?? 30;
    final now = DateTime.fromMillisecondsSinceEpoch((1800000000 ~/ tf * tf + 2) * 1000);
    final paper = LitePaper(clock: () => now, trades: [
      PaperTrade(id: 1, side: 'BUY', signalStart: 1700000000, tf: tf, duration: 60, early: true, strategy: 'RSI', sid: 'legacy', result: 'win'),
      PaperTrade(id: 2, side: 'SELL', signalStart: 1700000100, tf: tf, duration: 60, early: false, sid: 'legacy', result: 'loss'),
      PaperTrade(id: 3, side: 'SELL', signalStart: 1700000200, tf: tf, duration: 60, early: false, sid: 'other', result: 'loss'),
    ]);
    final lite = LiteController(state,
        active: ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'RSI', source: 'text'),
        alert: LiteAlert(play: (s, {required vibrate, required sound}) async {}), early: LiteEarly(on: false), paper: paper);
    final start = runStart(lite.active!, vee(), 'SELL');
    final out = lite.adjust({'data_quality': 0.9, 'candles': start}, {'signal': 'WAIT', 'time': 'x'});
    expect(out['signal'], 'SELL');
    expect(paper.trades, hasLength(4)); // the new signal became a virtual trade
    expect(out['note'], '${tr('ar', 'lite_paper_short')}: 1 ✓ · 1 ✗ · 0 = (50%)'); // the active strategy's trades only

    await tester.pumpWidget(LiteApp(state: state, lite: lite, pick: (_) async => null));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lite_paper_card')), findsOneWidget);
    expect(find.textContaining('${tr('ar', 'lite_paper_open')}: 1'), findsOneWidget);
    expect(find.byKey(const Key('lite_paper_rate')), findsOneWidget);
    expect(find.text(tr('ar', 'lite_paper_few')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lite_paper_history')));
    await tester.pumpAndSettle();
    expect(find.text(tr('ar', 'lite_paper_win')), findsWidgets);
    expect(find.text(tr('ar', 'lite_paper_open')), findsOneWidget);
  });

  testWidgets('up to 5 saved strategies: choose the active one, rename, delete; when full, delete one first',
      (tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // the one strategy of an older version becomes the first saved one
    await ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'Old', source: 'text').save();
    final state = AppState(engine: FakeEngine(), window: FakeWindow(), pollInterval: null);
    await state.init();
    final lib = await LiteLibrary.load();
    expect((lib.items.single.id, lib.active!.name), (LiteLibrary.legacyId, 'Old'));
    final paper = LitePaper(trades: [
      PaperTrade(id: 1, side: 'BUY', signalStart: 1, tf: 30, duration: 60, early: false, sid: 'legacy', result: 'win'),
    ]);
    final lite = LiteController(state, library: lib, paper: paper);
    for (final n in ['A', 'B', 'C', 'D']) {
      expect(await lite.activate(ActiveStrategy.fromText('If RSI is oversold, buy.', name: n, source: 'text')), isTrue);
    }
    expect(lite.active!.name, 'D');
    expect(await lite.activate(ActiveStrategy.fromText('If RSI is oversold, buy.', name: 'E', source: 'text')), isFalse);
    expect(lite.library.items, hasLength(5)); // nothing deleted automatically

    await tester.pumpWidget(LiteApp(state: state, lite: lite, pick: (_) async => null));
    await tester.pumpAndSettle();
    expect(find.textContaining('(5 ${tr('ar', 'lite_paper_of')} 5)'), findsOneWidget);
    // choose the old one: it becomes active and its virtual trades show
    await tester.tap(find.text('Old'));
    await tester.pumpAndSettle();
    expect(lite.active!.name, 'Old');
    expect(tester.widget<Text>(find.byKey(const Key('lite_paper_counts'))).data, startsWith('${tr('ar', 'lite_paper_win')}: 1 '));
    // rename
    await tester.tap(find.byKey(const Key('lite_rename_legacy')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('lite_rename_field')), 'RSI 1m');
    await tester.tap(find.byKey(const Key('lite_rename_ok')));
    await tester.pumpAndSettle();
    expect(find.text('RSI 1m'), findsOneWidget);
    expect((await LiteLibrary.load()).active!.name, 'RSI 1m'); // kept across restarts
    // delete it: its trades go too, another one becomes active
    await tester.tap(find.byKey(const Key('lite_delete_legacy')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lite_delete_ok')));
    await tester.pumpAndSettle();
    expect(lite.library.items, hasLength(4));
    expect(paper.trades, isEmpty);
    expect(lite.active!.name, 'A');

    // full again, then a new strategy: the user is asked which one to delete first
    await lite.activate(ActiveStrategy.fromText('If RSI is oversold, buy.', name: 'E', source: 'text'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lite_add_text')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('lite_text')), 'If RSI is overbought, sell.');
    await tester.tap(find.byKey(const Key('lite_text_ok')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lite_activate')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lite_library_full')), findsOneWidget);
    await tester.tap(find.byKey(Key('lite_full_delete_${lite.library.items[1].id}'))); // B
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lite_delete_ok')));
    await tester.pumpAndSettle();
    expect([for (final e in lite.library.items) e.strategy.name], ['A', 'C', 'D', 'E', tr('ar', 'lite_from_text')]);
    expect(lite.active!.name, tr('ar', 'lite_from_text'));
  });

  test('the strip gives the signal on the first two candles of a run only; the third and later wait', () async {
    final state = AppState(engine: FakeEngine(), window: FakeWindow(), pollInterval: null);
    await state.init();
    final s = ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'RSI', source: 'text');
    final alerts = <String>[];
    final lite = LiteController(state, active: s,
        alert: LiteAlert(play: (side, {required vibrate, required sound}) async => alerts.add(side)),
        early: LiteEarly(on: false));
    final all = vee();
    final start = runStart(s, all, 'SELL');
    final n = start.length;
    // the run must last at least 3 candles in this series for the test to mean something
    for (var k = 0; k < 3; k++) {
      expect(s.evaluate({'usable': true, 'candles': all.sublist(0, n + k)}).$1, 'SELL');
    }
    String strip(int k) =>
        lite.adjust({'data_quality': 0.9, 'candles': all.sublist(0, n + k)}, {'signal': 'WAIT', 'time': 'x'})['signal'] as String;
    expect([strip(0), strip(1), strip(2)], ['SELL', 'SELL', 'WAIT']);
    final third = lite.adjust({'data_quality': 0.9, 'candles': all.sublist(0, n + 2)}, {'signal': 'WAIT', 'time': 'x'});
    expect(third['reason'], tr('ar', 'lite_wait_continuing'));
    expect(alerts, ['SELL']); // the alert is unchanged: once, at the start
    // an uploaded picture still says whether the conditions hold now
    expect(lite.decide({'data_quality': 0.9, 'candles': all.sublist(0, n + 2)})['signal'], 'SELL');
  });

  test('short trades: Lite keeps its own duration (5 s and up); virtual trades only when they end on a candle close',
      () async {
    final state = AppState(engine: FakeEngine(), window: FakeWindow(), pollInterval: null);
    await state.init();
    await state.updateSettings({'candle_timeframe_sec': 15});
    final s = ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'RSI', source: 'text');
    final paper = LitePaper();
    final lite = LiteController(state, active: s, paper: paper, trade: await LiteTrade.load(fallback: 60),
        alert: LiteAlert(play: (side, {required vibrate, required sound}) async {}), early: LiteEarly(on: false));
    expect(lite.trade.sec, 60);
    expect(await lite.handleCommand({'cmd': 'set_dur', 'value': 5}), isTrue);
    expect(await lite.handleCommand({'cmd': 'set_tf', 'value': 5}), isFalse); // the candle stays the engine's
    expect(lite.overlayExtra(), {'duration_min_sec': 5});
    expect((await LiteTrade.load()).sec, 5); // kept across restarts
    expect(await lite.trade.set(7), isFalse); // only the offered durations
    final start = runStart(s, vee(), 'SELL');
    var out = lite.adjust({'data_quality': 0.9, 'candles': start}, {'signal': 'WAIT', 'time': 'x'});
    expect((out['signal'], out['duration_sec'], out['duration_min_sec']), ('SELL', 5, 5));
    expect(paper.trades, isEmpty); // 5 s trade on 15 s candles cannot be judged from candles: not recorded
    expect(out['note'], tr('ar', 'lite_paper_short_trade'));
    await lite.trade.set(20);
    out = lite.adjust({'data_quality': 0.9, 'candles': start}, {'signal': 'WAIT', 'time': 'x'});
    expect(out['note'], tr('ar', 'lite_paper_off_close'));
    expect(paper.trades, isEmpty);
    await lite.trade.set(30);
    out = lite.adjust({'data_quality': 0.9, 'candles': start}, {'signal': 'WAIT', 'time': 'x'});
    expect(paper.trades.single.duration, 30);
  });

  testWidgets('the Lite strip offers short trades: − from 30 s goes to 25 s; the full app still starts at 30 s',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 250);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final sent = <dynamic>[];
    final updates = StreamController<dynamic>();
    await tester.pumpWidget(OverlayApp(updates: updates.stream, onClose: () {}, send: sent.add));
    updates.add({'live': true, 'lite': true, 'lang': 'ar', 'signal': 'WAIT', 'timeframe_sec': 15, 'duration_min_sec': 30});
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay_dur_minus')));
    updates.add({'live': true, 'lang': 'ar', 'signal': 'WAIT', 'timeframe_sec': 15, 'duration_min_sec': 30});
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay_dur_minus'))); // the full app: 30 s is the shortest
    await tester.pumpAndSettle();
    expect(sent.where((m) => (m as Map)['cmd'] == 'set_dur'), [{'cmd': 'set_dur', 'value': 25}]);
    await updates.close();
  });
}
