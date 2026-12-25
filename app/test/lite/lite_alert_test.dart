import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uata_app/lite/lite_alert.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('alerts only when a buy / sell starts or turns, with the chosen vibration / sound', () {
    final played = <String>[];
    var t = DateTime(2026, 12, 25, 10);
    final a = LiteAlert(
        play: (side, {required vibrate, required sound}) async => played.add('$side v=$vibrate s=$sound'),
        now: () => t);
    for (final s in ['WAIT', 'BUY', 'BUY', 'BUY', 'SELL', 'SELL', 'WAIT', 'WAIT', 'SELL', 'BUY']) {
      a.onSignal(s);
      t = t.add(const Duration(seconds: 5));
    }
    expect(played, ['BUY v=true s=true', 'SELL v=true s=true', 'SELL v=true s=true', 'BUY v=true s=true']);
    // the strip stopped and started again later: the same signal counts as new
    t = t.add(const Duration(minutes: 5));
    expect(a.onSignal('BUY'), isTrue);
    a.sound = false;
    expect(a.onSignal('SELL'), isTrue);
    expect(played.last, 'SELL v=true s=false');
    a.vibrate = false;
    expect(a.onSignal('BUY'), isFalse); // both off: nothing
  });

  test('the two switches are kept across restarts (on by default)', () async {
    final a = await LiteAlert.load(play: (s, {required vibrate, required sound}) async {});
    expect((a.vibrate, a.sound), (true, true));
    await a.setSound(false);
    final b = await LiteAlert.load(play: (s, {required vibrate, required sound}) async {});
    expect((b.vibrate, b.sound), (true, false));
  });
}
