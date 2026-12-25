/// UATA Lite only: automatic VIRTUAL trading. Each new signal of the strip becomes a virtual trade (side,
/// the trade duration from the settings); after it expires, a later reading of the same screen judges it from the
/// candles: the close of the signal candle (where one would enter) against the close of the candle the trade
/// expires on, both taken from ONE picture (so the chart's scale does not matter). Pocket Option is never touched.
///
/// Candles are found by their position (x) counted back from the newest one, so a candle the reader missed does
/// not shift the others. A trade that cannot be judged (the strip stopped, the candles left the picture) is
/// marked "not judged" and is not counted.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class PaperTrade {
  PaperTrade({
    required this.id,
    required this.side,
    required this.signalStart,
    required this.tf,
    required this.duration,
    required this.early,
    this.strategy,
    this.sid,
    this.result = 'open',
    this.move,
  });

  final int id;
  final String side; // BUY / SELL
  final int signalStart; // epoch seconds: start of the signal candle; the entry is at its close
  final int tf, duration; // seconds
  final bool early;
  final String? strategy;
  final String? sid; // the saved strategy it belongs to
  String result; // open / win / loss / draw / unknown
  int? move; // pixels the price moved from entry to expiry (+ = up)

  int get entryAt => signalStart + tf;

  /// Start of the candle on whose close the trade expires.
  int get exitStart => signalStart + (duration / tf).ceil() * tf;

  Map<String, dynamic> toJson() => {
        'id': id, 'side': side, 'signal_start': signalStart, 'tf': tf, 'duration': duration, 'early': early,
        'strategy': strategy, 'sid': sid, 'result': result, 'move': move,
      };

  static PaperTrade fromJson(Map m) => PaperTrade(
        id: m['id'] as int, side: m['side'] as String, signalStart: m['signal_start'] as int, tf: m['tf'] as int,
        duration: m['duration'] as int, early: m['early'] == true, strategy: m['strategy'] as String?,
        sid: m['sid'] as String? ?? 'legacy', // trades of older versions: the one strategy they had
        result: m['result'] as String? ?? 'open', move: m['move'] as int?,
      );
}

class LitePaper {
  LitePaper({this.on = true, List<PaperTrade>? trades, DateTime Function()? clock, this.persist = false})
      : trades = trades ?? [],
        _clock = clock ?? DateTime.now;

  bool on;
  final List<PaperTrade> trades;
  final DateTime Function() _clock;
  final bool persist;
  String? _last;
  DateTime? _seen;

  static const keep = 300;

  /// A trade not judged this many candles after it expired is given up ("not judged").
  static const giveUpCandles = 8;
  static const _kOn = 'lite_paper_on', _kTrades = 'lite_paper_trades';

  static Future<LitePaper> load() async {
    final p = await SharedPreferences.getInstance();
    var list = <PaperTrade>[];
    try {
      list = [for (final m in jsonDecode(p.getString(_kTrades) ?? '[]') as List) PaperTrade.fromJson(m as Map)];
    } on FormatException {
      list = [];
    }
    return LitePaper(on: p.getBool(_kOn) ?? true, trades: list, persist: true);
  }

  Future<void> setOn(bool v) async {
    on = v;
    if (persist) await (await SharedPreferences.getInstance()).setBool(_kOn, v);
  }

  /// All trades, or only those of one saved strategy.
  Future<void> clear({String? sid}) async {
    if (sid == null) {
      trades.clear();
      _last = null;
      if (persist) await (await SharedPreferences.getInstance()).remove(_kTrades);
      return;
    }
    trades.removeWhere((t) => t.sid == sid);
    await _save();
  }

  /// The trades of one saved strategy (all when null).
  List<PaperTrade> of(String? sid) => sid == null ? trades : [for (final t in trades) if (t.sid == sid) t];

  Future<void> _save() async {
    if (!persist) return;
    if (trades.length > keep) trades.removeRange(0, trades.length - keep);
    await (await SharedPreferences.getInstance()).setString(_kTrades, jsonEncode([for (final t in trades) t.toJson()]));
  }

  int count(String result, {String? sid}) => of(sid).where((t) => t.result == result).length;

  /// One reading of the strip: judge the trades that expired, then open one for a new signal.
  /// Returns the trades judged on this reading.
  List<PaperTrade> onReading({
    required List candles,
    required String? signal,
    required int tf,
    required int? duration,
    required bool early,
    String? strategy,
    String? sid,
  }) {
    final now = _clock();
    final judged = on ? _judge(candles, now, tf) : <PaperTrade>[];
    // a new signal (starts or turns) — the same moments the alert sounds
    if (_seen != null && now.difference(_seen!) > const Duration(minutes: 2)) _last = null;
    _seen = now;
    final side = (signal == 'BUY' || signal == 'SELL') ? signal : null;
    final isNew = side != null && side != _last;
    _last = side;
    var changed = judged.isNotEmpty;
    if (on && isNew && duration != null && duration > 0 && tf > 0) {
      final cur = now.millisecondsSinceEpoch ~/ 1000 ~/ tf * tf;
      trades.add(PaperTrade(
        id: now.millisecondsSinceEpoch, side: side, signalStart: early ? cur : cur - tf, tf: tf, duration: duration,
        early: early, strategy: strategy, sid: sid,
      ));
      changed = true;
    }
    if (changed) _save();
    return judged;
  }

  List<PaperTrade> _judge(List candles, DateTime now, int tf) {
    final out = <PaperTrade>[];
    final cur = now.millisecondsSinceEpoch ~/ 1000 ~/ tf * tf; // start of the newest (forming) candle on screen
    final xs = [for (final c in candles) ((c as Map)['x'] as num?)?.toDouble()];
    final ys = [for (final c in candles) ((c as Map)['y_close'] as num?)?.toDouble()];
    final ok = candles.length >= 3 && !xs.contains(null) && !ys.contains(null);
    double? spacing;
    if (ok) {
      final gaps = [for (var i = 1; i < xs.length; i++) xs[i]! - xs[i - 1]!]..sort();
      spacing = gaps[gaps.length ~/ 2];
    }
    int? at(int start) {
      // the candle that started at `start`, found by its position counted back from the newest one
      if (spacing == null || spacing <= 0) return null;
      final k = (cur - start) ~/ tf;
      final target = xs.last! - k * spacing;
      var best = -1;
      var bestD = double.infinity;
      for (var i = 0; i < xs.length; i++) {
        final d = (xs[i]! - target).abs();
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      return best >= 0 && bestD <= spacing * 0.35 ? best : null;
    }

    for (final t in trades) {
      if (t.result != 'open' || t.tf != tf) {
        if (t.result == 'open' && cur > t.exitStart + t.tf * giveUpCandles) {
          t.result = 'unknown';
          out.add(t);
        }
        continue;
      }
      if (cur < t.exitStart + t.tf) continue; // the expiry candle has not closed yet
      final a = ok ? at(t.signalStart) : null, b = ok ? at(t.exitStart) : null;
      if (a != null && b != null && b > a && b < candles.length - 1) {
        final move = (ys[a]! - ys[b]!).round(); // y grows downwards: + = the price went up
        t.move = move;
        t.result = move == 0 ? 'draw' : ((move > 0) == (t.side == 'BUY') ? 'win' : 'loss');
        out.add(t);
      } else if (cur > t.exitStart + t.tf * giveUpCandles) {
        t.result = 'unknown';
        out.add(t);
      }
    }
    return out;
  }

  /// wins / losses / draws / open, and the win share of the decided ones (null before the first).
  ({int wins, int losses, int draws, int open, int unknown, double? winRate}) stats({String? sid}) {
    final w = count('win', sid: sid), l = count('loss', sid: sid);
    return (
      wins: w, losses: l, draws: count('draw', sid: sid), open: count('open', sid: sid),
      unknown: count('unknown', sid: sid),
      winRate: w + l == 0 ? null : (w * 100 / (w + l)),
    );
  }

  /// "7 ✓ · 3 ✗ (70%)" for the strip.
  String tally({String? sid}) {
    final s = stats(sid: sid);
    final rate = s.winRate == null ? '' : ' (${s.winRate!.round()}%)';
    return '${s.wins} ✓ · ${s.losses} ✗$rate';
  }
}
