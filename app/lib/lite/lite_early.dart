/// UATA Lite only: the signal a few seconds BEFORE the candle closes, not at the start of the next one.
///
/// The strip's automatic mode reads the screen once per candle, just after it closed. With the early signal on,
/// Lite gives the strip a clock running [readLead] seconds ahead, so that reading happens [leadSeconds] seconds
/// before the close (the shared strip code stays as it is). On such a reading the forming candle is taken as if
/// it closed now, and the signal is marked «early»: the last seconds can still change that candle.
library;

import 'package:shared_preferences/shared_preferences.dart';

class LiteEarly {
  LiteEarly({this.on = true, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  bool on;
  final DateTime Function() _clock;

  /// The reading is taken this many seconds before the candle closes.
  static const leadSeconds = 3;

  /// The strip reads 1 s after "its" close: a clock this far ahead reads [leadSeconds] before the real close.
  static const readLead = Duration(seconds: leadSeconds + 1);
  static const _key = 'lite_early_signal';

  static Future<LiteEarly> load() async =>
      LiteEarly(on: (await SharedPreferences.getInstance()).getBool(_key) ?? true);

  Future<void> set(bool v) async {
    on = v;
    await (await SharedPreferences.getInstance()).setBool(_key, v);
  }

  /// The clock given to the strip.
  DateTime stripClock() => on ? _clock().add(readLead) : _clock();

  /// True when a reading now is an early one: the candle closes within a few seconds (button or automatic).
  bool isEarlyNow(int timeframeSec) {
    if (!on || timeframeSec <= 0) return false;
    final t = _clock().millisecondsSinceEpoch / 1000;
    final left = timeframeSec - t % timeframeSec;
    return left <= leadSeconds + 2;
  }

  /// The real time of day, as the strip shows it (hh:mm:ss).
  String timeNow() {
    final t = _clock();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }
}
