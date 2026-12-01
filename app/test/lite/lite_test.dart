import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uata_app/l10n/strings.dart';
import 'package:uata_app/lite/active_strategy.dart';
import 'package:uata_app/lite/lite_controller.dart';
import 'package:uata_app/lite/lite_home.dart';
import 'package:uata_app/state/app_state.dart';
import 'package:uata_app/ui/overlay/overlay_app.dart';

import '../engine/parity.dart';
import '../fake_engine.dart';

/// Closed candles as the engine returns them (relative prices).
List<Map<String, dynamic>> candles(List<Map<String, double>> s) => [
      for (final c in s) {'status': 'closed', 'rel_open': c['open'], 'rel_high': c['high'], 'rel_low': c['low'], 'rel_close': c['close']},
    ];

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
    final lite = LiteController(state);
    final s = ActiveStrategy.fromText('If RSI is overbought, sell.', name: 'RSI video', source: 'video');
    await lite.activate(s);
    expect((await ActiveStrategy.load())!.name, 'RSI video');
    final up = series(5, n: 120, drift: 0.002, vol: 0.0004);
    final out = lite.adjust({'signal': 'WAIT', 'data_quality': 0.9, 'candles': candles(up)}, {'signal': 'WAIT', 'time': '10:00:00'});
    expect(out['signal'], 'SELL');
    expect(out['strategy'], 'RSI video');
    expect(out['reason'], contains('overbought'));
    expect(out['duration_sec'], e.settings['trade_duration_min_sec']);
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
}
