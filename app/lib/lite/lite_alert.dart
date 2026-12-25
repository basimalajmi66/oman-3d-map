/// UATA Lite only: vibration and sound when the strip shows a new signal, so a signal is not missed while the
/// user looks at the trading app. Buy and sell feel and sound different (buy: one long buzz + rising beeps;
/// sell: two short buzzes + a low tone). Only when a signal starts or turns (buy ↔ sell) — not on every
/// reading while the same signal stays. Each can be turned off in Lite's settings (both on by default).
library;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Plays the alert for a side ('BUY' / 'SELL').
typedef AlertPlayer = Future<void> Function(String side, {required bool vibrate, required bool sound});

const _ch = MethodChannel('uata/alert');

Future<void> androidAlert(String side, {required bool vibrate, required bool sound}) async {
  try {
    await _ch.invokeMethod('signal', {'side': side, 'vibrate': vibrate, 'sound': sound});
  } on PlatformException {
    // no vibrator / no sound: the strip still shows the signal
  } on MissingPluginException {
    // not on Android
  }
}

class LiteAlert {
  LiteAlert({this.play = androidAlert, this.vibrate = true, this.sound = true, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final AlertPlayer play;
  final DateTime Function() _now;
  bool vibrate, sound;
  String? _last;
  DateTime? _seen;

  /// A reading this long after the previous one starts afresh (the strip was stopped and started again).
  static const restartGap = Duration(minutes: 2);
  static const _kVibrate = 'lite_alert_vibrate', _kSound = 'lite_alert_sound';

  static Future<LiteAlert> load({AlertPlayer play = androidAlert}) async {
    final p = await SharedPreferences.getInstance();
    return LiteAlert(play: play, vibrate: p.getBool(_kVibrate) ?? true, sound: p.getBool(_kSound) ?? true);
  }

  Future<void> setVibrate(bool on) async {
    vibrate = on;
    await (await SharedPreferences.getInstance()).setBool(_kVibrate, on);
  }

  Future<void> setSound(bool on) async {
    sound = on;
    await (await SharedPreferences.getInstance()).setBool(_kSound, on);
  }

  /// The strip's signal on one reading; alerts when a buy / sell starts or turns. True when it alerted.
  bool onSignal(String? signal) {
    final now = _now();
    if (_seen != null && now.difference(_seen!) > restartGap) _last = null;
    _seen = now;
    final side = (signal == 'BUY' || signal == 'SELL') ? signal : null;
    final isNew = side != null && side != _last;
    _last = side;
    if (!isNew || (!vibrate && !sound)) return false;
    play(side, vibrate: vibrate, sound: sound);
    return true;
  }
}
