/// UATA Lite only: its own trade duration, with short trades (5–25 s) the shared engine does not allow.
/// Kept by Lite (not in the engine's settings), used for the strip's signal and the virtual trades.
library;

import 'package:shared_preferences/shared_preferences.dart';

class LiteTrade {
  LiteTrade({this.sec = 60});

  int sec;

  static const options = [5, 10, 15, 20, 25, 30, 45, 60, 90, 120, 180, 300];
  static const _key = 'lite_trade_sec';

  /// The saved duration, or `fallback` (the engine's setting) the first time.
  static Future<LiteTrade> load({int? fallback}) async {
    final v = (await SharedPreferences.getInstance()).getInt(_key);
    final f = options.contains(fallback) ? fallback! : 60;
    return LiteTrade(sec: options.contains(v) ? v! : f);
  }

  /// False (nothing changed) for a duration that is not offered.
  Future<bool> set(int v) async {
    if (!options.contains(v)) return false;
    sec = v;
    await (await SharedPreferences.getInstance()).setInt(_key, v);
    return true;
  }
}
