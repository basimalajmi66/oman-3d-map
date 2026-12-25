import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uata_app/lite/lite_paper.dart';

/// Candles as the reader gives them: x every 20 px, y_close in pixels (smaller y = higher price); the last forming.
List<Map<String, dynamic>> shot(List<int> yClose, {Set<int> missing = const {}}) => [
      for (var i = 0; i < yClose.length; i++)
        if (!missing.contains(i))
          {'x': 100 + i * 20, 'y_close': yClose[i], 'status': i == yClose.length - 1 ? 'possibly_forming' : 'closed'},
    ];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const tf = 15, dur = 60;
  final base = DateTime.fromMillisecondsSinceEpoch(1800000000 ~/ tf * tf * 1000); // a candle start

  test('an early BUY is judged on the close of its candle against the close of the expiry candle', () {
    var now = base.add(const Duration(seconds: 12)); // 3 s before the close
    final p = LitePaper(clock: () => now);
    p.onReading(candles: shot(List.filled(20, 300)), signal: 'BUY', tf: tf, duration: dur, early: true);
    expect(p.trades.single.result, 'open');
    // same signal on the next readings: no new trade
    now = now.add(const Duration(seconds: 15));
    p.onReading(candles: shot(List.filled(20, 300)), signal: 'BUY', tf: tf, duration: dur, early: true);
    expect(p.trades, hasLength(1));
    // the expiry candle (start +60 s) has not closed yet at +72 s
    now = base.add(const Duration(seconds: 72));
    expect(p.onReading(candles: shot(List.filled(20, 300)), signal: 'WAIT', tf: tf, duration: dur, early: true), isEmpty);
    // at +87 s the newest (forming) candle started at +75: expiry = 1 back, signal candle = 5 back
    now = base.add(const Duration(seconds: 87));
    final y = List.filled(20, 300);
    y[20 - 1 - 5] = 300; // entry close
    y[20 - 1 - 1] = 280; // expiry close: higher price
    final judged = p.onReading(candles: shot(y, missing: {16}), signal: 'WAIT', tf: tf, duration: dur, early: true);
    expect(judged.single.result, 'win'); // a candle the reader missed (16) does not shift the others
    expect(judged.single.move, 20);
    expect(p.tally(), '1 ✓ · 0 ✗ (100%)');
  });

  test('a SELL after the close: loss when the price rose, draw on the same close; not judged when it cannot be', () {
    var now = base.add(const Duration(seconds: 2)); // a normal reading just after the close: signal = previous candle
    final p = LitePaper(clock: () => now);
    p.onReading(candles: shot(List.filled(20, 300)), signal: 'SELL', tf: tf, duration: dur, early: false);
    expect(p.trades.single.signalStart, base.millisecondsSinceEpoch ~/ 1000 - tf);
    p.onReading(candles: shot(List.filled(20, 300)), signal: 'BUY', tf: tf, duration: dur, early: false); // turns: new
    expect(p.trades, hasLength(2));
    now = base.add(const Duration(seconds: 77)); // newest started at +75
    final y = List.filled(20, 300);
    y[20 - 1 - 6] = 300; // signal candle (started −15)
    y[20 - 1 - 2] = 290; // SELL expiry candle (started +45): price up → loss
    final r = p.onReading(candles: shot(y), signal: 'WAIT', tf: tf, duration: dur, early: false);
    expect(r.map((t) => '${t.side}:${t.result}'), ['SELL:loss', 'BUY:win']); // the BUY: same candles, price up
    final stats = p.stats();
    expect((stats.wins, stats.losses, stats.winRate), (1, 1, 50.0));

    // a trade whose candles are never on screen again is given up, not counted
    final q = LitePaper(clock: () => now);
    q.onReading(candles: shot(List.filled(20, 300)), signal: 'BUY', tf: tf, duration: dur, early: true);
    now = now.add(const Duration(minutes: 1, seconds: 15));
    final same = List.filled(20, 300);
    expect(q.onReading(candles: shot(same), signal: 'WAIT', tf: tf, duration: dur, early: true).single.result, 'draw');
    q.onReading(candles: shot(List.filled(20, 300)), signal: 'SELL', tf: tf, duration: dur, early: true);
    now = now.add(const Duration(minutes: 5));
    expect(q.onReading(candles: const [], signal: 'WAIT', tf: tf, duration: dur, early: true).single.result, 'unknown');
    expect(q.stats().winRate, isNull); // a draw and a not-judged trade are not counted
  });

  test('switch off: nothing recorded; trades kept across restarts; reset', () async {
    final now = base.add(const Duration(seconds: 12));
    final off = LitePaper(on: false, clock: () => now);
    off.onReading(candles: shot(List.filled(20, 300)), signal: 'BUY', tf: tf, duration: dur, early: true);
    expect(off.trades, isEmpty);
    final p = await LitePaper.load();
    expect(p.on, isTrue);
    p.onReading(candles: shot(List.filled(20, 300)), signal: 'BUY', tf: tf, duration: dur, early: true);
    await Future<void>.delayed(Duration.zero);
    expect((await LitePaper.load()).trades.single.side, 'BUY');
    await p.clear();
    expect((await LitePaper.load()).trades, isEmpty);
  });
}
