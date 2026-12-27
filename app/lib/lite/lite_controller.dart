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
import 'lite_library.dart';
import 'lite_paper.dart';
import 'lite_trade.dart';

class LiteController extends ChangeNotifier {
  LiteController(this.state,
      {ActiveStrategy? active, LiteLibrary? library, LiteAlert? alert, LiteEarly? early, LitePaper? paper, LiteTrade? trade})
      : library = library ?? LiteLibrary.memory(active),
        trade = trade ?? LiteTrade(sec: (state.settings['trade_duration_min_sec'] as int?) ?? 60),
        alert = alert ?? LiteAlert(),
        early = early ?? LiteEarly(on: false),
        paper = paper ?? LitePaper(on: false);

  final AppState state;

  /// Up to 5 saved strategies; one is active.
  final LiteLibrary library;
  ActiveStrategy? get active => library.active;
  String? get activeId => library.activeId;

  /// Vibration and sound when the strip shows a new signal.
  final LiteAlert alert;

  /// The signal a few seconds before the candle closes.
  final LiteEarly early;

  /// Automatic virtual trading on the strip's signals.
  final LitePaper paper;

  /// Lite's own trade duration (short trades allowed).
  final LiteTrade trade;

  /// A command of the strip Lite handles itself: the trade duration. True when handled.
  Future<bool> handleCommand(Map msg) async {
    if (msg['cmd'] != 'set_dur' || msg['value'] is! int) return false;
    await trade.set(msg['value'] as int);
    notifyListeners();
    return true;
  }

  /// What the strip shows from Lite itself.
  Json overlayExtra() => {'duration_min_sec': trade.sec};

  String t(String k) => state.t(k);

  /// Saves a new strategy and makes it the active one; false when the 5 places are taken (delete one first).
  Future<bool> activate(ActiveStrategy s) async {
    final ok = await library.add(s);
    notifyListeners();
    return ok;
  }

  /// Makes a saved strategy the active one.
  Future<void> select(String id) async {
    await library.select(id);
    notifyListeners();
  }

  /// Deletes a saved strategy and its virtual trades.
  Future<void> remove(String id) async {
    await library.remove(id);
    await paper.clear(sid: id);
    notifyListeners();
  }

  Future<void> rename(String id, String name) async {
    await library.rename(id, name);
    notifyListeners();
  }

  /// Everything: the saved strategies and the virtual trades.
  Future<void> clear() async {
    await library.clear();
    await paper.clear();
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
  /// A signal is given on the first [signalCandles] candles the conditions hold, not on the later ones of the
  /// same run (entering again and again on one run raised the losses — the user's choice: first and second only).
  static const signalCandles = 2;

  /// `strip`: a reading of the strip — the same signal on more than [signalCandles] candles in a row waits.
  Json decide(Json analysis, {bool early = false, bool strip = false}) {
    final s = active;
    if (s == null || !s.usable) return {'signal': 'WAIT', 'reason': t('lite_wait_no_strategy')};
    final reading = {'usable': analysis['data_quality'] != null && (analysis['candles'] as List? ?? const []).isNotEmpty,
      'candles': analysis['candles']};
    final (side, rule, why) = s.evaluate(reading, early: early);
    if (side == null) return {'signal': 'WAIT', 'reason': t('lite_wait_$why')};
    if (strip && _runLength(s, reading, side, early) > signalCandles) {
      return {'signal': 'WAIT', 'reason': t('lite_wait_continuing')};
    }
    return {'signal': side, 'rule': rule!.text, 'reason': '${t('lite_signal_from')}: ${rule.text}'};
  }

  /// On how many candles in a row (ending with the signal candle) the strategy gives `side` — checked on the
  /// earlier candles of the same picture, so it needs no memory (stopping / starting the strip changes nothing).
  int _runLength(ActiveStrategy s, Map reading, String side, bool early) {
    final shown = [
      for (final c in (reading['candles'] as List? ?? const []))
        if ((c as Map)['status'] == 'closed' || (early && c['status'] == 'possibly_forming')) {...c, 'status': 'closed'}
    ];
    var n = 1;
    while (n <= signalCandles && shown.length > n) {
      final (before, _, _) = s.evaluate({'usable': true, 'candles': shown.sublist(0, shown.length - n)});
      if (before != side) break;
      n++;
    }
    return n;
  }

  /// For the floating window: the engine's summary with the active strategy's signal in place of the engine's.
  Json adjust(Json analysis, Json summary) {
    final tf = state.settings['candle_timeframe_sec'] as int? ?? 30;
    final isEarly = early.isEarlyNow(tf);
    final d = decide(analysis, early: isEarly, strip: true);
    alert.onSignal(d['signal'] as String?);
    final dur = trade.sec;
    final signalled = d['signal'] != 'WAIT';
    String? note;
    if (paper.on) {
      // a trade is judged from candle closes: only when it expires on a candle close (5 s trade → 5 s candles)
      final judgeable = tf > 0 && dur % tf == 0;
      paper.onReading(
          candles: analysis['candles'] as List? ?? const [], signal: d['signal'] as String?, tf: tf,
          duration: judgeable ? dur : null, early: isEarly, strategy: active?.name, sid: activeId);
      final lastJudged = paper.lastJudged(sid: activeId); // stays shown until the next trade is judged
      note = judgeable
          ? '${t('lite_paper_short')}: ${paper.tally(sid: activeId)}'
              '${lastJudged == null ? '' : ' — ${t('lite_paper_last')}: ${t('lite_paper_${lastJudged.result}')}'}'
          : t(dur < tf ? 'lite_paper_short_trade' : 'lite_paper_off_close');
      notifyListeners();
    }
    return {
      ...summary,
      if (early.on) 'time': early.timeNow(), // the strip's clock runs a few seconds ahead: show the real time
      'signal': d['signal'],
      'reason': isEarly && signalled ? '${t('lite_early')} · ${d['reason']}' : d['reason'],
      'early': isEarly && signalled,
      'note': ?note,
      'strategy': active?.name,
      'duration_sec': d['signal'] == 'WAIT' ? null : dur,
      'duration_min_sec': dur,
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
