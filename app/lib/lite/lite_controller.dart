/// UATA Lite: the active strategy, its signal on a chart, and the two readers (video speech, picture text).
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/engine_api.dart';
import '../engine/local/local_engine_api.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'active_strategy.dart';
import 'lite_alert.dart';
import 'lite_early.dart';

class LiteController extends ChangeNotifier {
  LiteController(this.state, {this.active, LiteAlert? alert, LiteEarly? early})
      : alert = alert ?? LiteAlert(),
        early = early ?? LiteEarly(on: false);

  final AppState state;
  ActiveStrategy? active;

  /// Vibration and sound when the strip shows a new signal.
  final LiteAlert alert;

  /// The signal a few seconds before the candle closes.
  final LiteEarly early;

  String t(String k) => state.t(k);

  Future<void> activate(ActiveStrategy s) async {
    active = s;
    await s.save();
    notifyListeners();
  }

  Future<void> clear() async {
    active = null;
    await ActiveStrategy.clear();
    notifyListeners();
  }

  LocalEngineApi? get _local => state.engine is LocalEngineApi ? state.engine as LocalEngineApi : null;

  /// The speech of a video as text (on the phone).
  Future<String> videoText(UploadFile f) async {
    final e = _local;
    if (e == null) throw EngineException(501, 'not available');
    return e.transcribeVideoText(f);
  }

  /// The text written in a picture (Arabic + English).
  Future<String> imageText(UploadFile f) async {
    final e = _local;
    if (e == null) throw EngineException(501, 'not available');
    return e.imageText(f);
  }

  /// The active strategy's answer on one analysis: {signal, rule, reason}.
  Json decide(Json analysis, {bool early = false}) {
    final s = active;
    if (s == null || !s.usable) return {'signal': 'WAIT', 'reason': t('lite_wait_no_strategy')};
    final reading = {'usable': analysis['data_quality'] != null && (analysis['candles'] as List? ?? const []).isNotEmpty,
      'candles': analysis['candles']};
    final (side, rule, why) = s.evaluate(reading, early: early);
    if (side == null) return {'signal': 'WAIT', 'reason': t('lite_wait_$why')};
    return {'signal': side, 'rule': rule!.text, 'reason': '${t('lite_signal_from')}: ${rule.text}'};
  }

  /// For the floating window: the engine's summary with the active strategy's signal in place of the engine's.
  Json adjust(Json analysis, Json summary) {
    final tf = state.settings['candle_timeframe_sec'] as int? ?? 30;
    final isEarly = early.isEarlyNow(tf);
    final d = decide(analysis, early: isEarly);
    alert.onSignal(d['signal'] as String?);
    final trade = state.settings['trade_duration_min_sec'];
    final signalled = d['signal'] != 'WAIT';
    return {
      ...summary,
      if (early.on) 'time': early.timeNow(), // the strip's clock runs a few seconds ahead: show the real time
      'signal': d['signal'],
      'reason': isEarly && signalled ? '${t('lite_early')} · ${d['reason']}' : d['reason'],
      'early': isEarly && signalled,
      'strategy': active?.name,
      'duration_sec': d['signal'] == 'WAIT' ? null : trade,
    };
  }

  static const _screen = MethodChannel('uata/screen');

  /// Opens (only opens) the Pocket Option app; false when it is not installed.
  Future<bool> openTradingApp() async {
    try {
      return await _screen.invokeMethod<bool>('openApp', {'hint': 'pocket'}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Label of a side in the user's language.
String sideLabel(String lang, String? side) => tr(lang, (side ?? 'WAIT').toLowerCase());
