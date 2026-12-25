import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uata_app/lite/lite_early.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the strip reads 3 s before the candle closes (its clock runs 4 s ahead), only when on', () {
    var real = DateTime.utc(2026, 12, 25, 10, 0, 11); // a 15 s candle closes at :15
    final e = LiteEarly(clock: () => real);
    // the strip's automatic reading starts 1 s after "its" close: 4 s ahead → 3 s before the real close
    final strip = e.stripClock().millisecondsSinceEpoch ~/ 1000;
    expect(strip % 15, 0);
    real = DateTime.utc(2026, 12, 25, 10, 0, 12);
    expect(e.stripClock().millisecondsSinceEpoch ~/ 1000 % 15, 1);
    expect(e.isEarlyNow(15), isTrue); // 3 s left
    real = DateTime.utc(2026, 12, 25, 10, 0, 5);
    expect(e.isEarlyNow(15), isFalse); // mid-candle (a button press): normal reading on closed candles
    expect(e.timeNow(), '10:00:05'); // the real time is shown
    e.on = false;
    expect(e.stripClock(), real);
    real = DateTime.utc(2026, 12, 25, 10, 0, 12);
    expect(e.isEarlyNow(15), isFalse);
  });

  test('on by default, the switch is kept', () async {
    expect((await LiteEarly.load()).on, isTrue);
    await (await LiteEarly.load()).set(false);
    expect((await LiteEarly.load()).on, isFalse);
  });
}
