/// UATA Lite: the ONE active strategy — read from a video, a picture or written text, checked on the chart.
///
/// Each rule sentence of the source becomes its own small definition (a video often explains several setups — they
/// are alternatives, not conditions that must all hold at once). On a chart, the first rule whose conditions hold on
/// the last CLOSED candle gives the signal; rules that disagree (one BUY, one SELL) give WAIT. No testing, no approval:
/// the user tries a strategy by activating it.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../engine/knowledge/rules.dart';
import '../engine/strategy/conditions.dart' as cd;
import '../engine/strategy/features.dart';
import '../engine/strategy/translate.dart';

class LiteRule {
  LiteRule(this.text, this.definition);
  final String text;
  final Map<String, dynamic> definition;
  Map<String, dynamic> toJson() => {'text': text, 'definition': definition};
  static LiteRule fromJson(Map j) => LiteRule(j['text'] as String, (j['definition'] as Map).cast<String, dynamic>());

  /// The conditions in the user's language, e.g. "BUY: RSI below 30 + near support".
  List<String> describe(String lang) => [
        for (final side in const ['long', 'short'])
          if (((definition[side] as Map?)?['all'] as List? ?? const []).isNotEmpty)
            '${side == 'long' ? (lang == 'ar' ? 'شراء' : 'BUY') : (lang == 'ar' ? 'بيع' : 'SELL')}: '
                '${[for (final c in (definition[side] as Map)['all'] as List) cd.describe((c as Map).cast<String, dynamic>(), lang)].join(' + ')}',
      ];
}

class ActiveStrategy {
  ActiveStrategy({required this.name, required this.source, required this.text, required this.rules, this.untestable = const []});

  final String name;
  final String source; // video | image | text
  final String text; // everything that was read
  final List<LiteRule> rules; // the testable rules
  final List<String> untestable; // rule sentences with nothing the engine can check

  /// Reads the rules of a text. Rules with no testable condition are listed in `untestable`.
  static ActiveStrategy fromText(String text, {required String name, required String source}) {
    text = structuredToSentences(text);
    final rules = <LiteRule>[];
    final untestable = <String>[];
    final entries = <(String, Map<String, dynamic>)>[];
    final vetoes = <Map<String, dynamic>>[]; // "do not enter when …" rules filter every entry rule
    for (final r in extractRules(text, source)) {
      final d = translateRules([r.toJson()]);
      final long = (d['long'] as Map)['all'] as List, short = (d['short'] as Map)['all'] as List;
      final veto = d['veto'] as List;
      if (long.isEmpty && short.isEmpty) {
        if (veto.isEmpty) {
          untestable.add(r.text);
        } else {
          vetoes.addAll(veto.cast<Map<String, dynamic>>());
        }
        continue;
      }
      entries.add((r.text, d));
    }
    for (final (t, d) in entries) {
      try {
        rules.add(LiteRule(t, cd.validateDefinition({...d, 'veto': [...d['veto'] as List, ...vetoes], 'duration_sec': 60})));
      } catch (_) {
        untestable.add(t);
      }
    }
    return ActiveStrategy(name: name, source: source, text: text, rules: rules, untestable: untestable);
  }

  bool get usable => rules.isNotEmpty;

  static final _heading = RegExp(r'(^|[^A-Za-z])(BUY|SELL|CALL|PUT)([^A-Za-z]|$)|شراء|بيع', caseSensitive: false);
  static final _bullet = RegExp(r'^\s*([-•*·▪●]|\d+[.)])\s*');

  /// A strategy written as a heading with BUY / SELL and points under it ("BUY – Three White Soldiers:" then
  /// "- Detect 3 consecutive bullish candles" …) becomes one sentence the rule reader understands:
  /// "When (point) and (point) …, buy." Text in any other form is left as it is.
  static String structuredToSentences(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    final out = <String>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i].trim();
      final m = _heading.firstMatch(line);
      final isHeading = line.isNotEmpty && !_bullet.hasMatch(lines[i]) && m != null && line.length <= 80 &&
          (line.endsWith(':') || line.endsWith('：') || RegExp(r'^\W*(BUY|SELL|CALL|PUT|شراء|بيع)', caseSensitive: false).hasMatch(line));
      if (!isHeading) {
        out.add(lines[i]);
        i++;
        continue;
      }
      final word = m.group(0)!.toUpperCase();
      final buy = word.contains('BUY') || word.contains('CALL') || word.contains('شراء');
      final points = <String>[];
      var j = i + 1;
      while (j < lines.length) {
        final l = lines[j];
        if (l.trim().isEmpty) {
          j++;
          continue;
        }
        if (!_bullet.hasMatch(l)) break;
        points.add(l.replaceFirst(_bullet, '').trim().replaceAll(RegExp(r'[.。]+$'), ''));
        j++;
      }
      if (points.isEmpty) {
        out.add(lines[i]);
        i++;
        continue;
      }
      out.add('${line.replaceAll(RegExp(r'[:：]+$'), '')}.');
      out.add('When ${points.join(' and ')}, ${buy ? 'buy' : 'sell'}.');
      i = j;
    }
    return out.join('\n');
  }

  /// BUY / SELL / null on the last closed candle of a chart reading, with the rule that gave it, or the reason
  /// there is none ('few_candles' when the picture holds too few closed candles for the indicators).
  (String?, LiteRule?, String?) evaluate(Map reading) {
    final closed = [for (final c in (reading['candles'] as List? ?? const [])) if ((c as Map)['status'] == 'closed') c];
    if (reading['usable'] != true || closed.isEmpty) return (null, null, 'unreadable');
    final prefix = closed.every((c) => c.containsKey('close')) ? '' : 'rel_';
    List<double> col(String k) => [for (final c in closed) ((c['$prefix$k'] as num?) ?? 0).toDouble()];
    final fs = FeatureSet(col('open'), col('high'), col('low'), col('close'));
    final i = fs.n - 1;
    if (!fs.ready(i)) return (null, null, 'few_candles');
    String? side;
    LiteRule? by;
    for (final r in rules) {
      final s = cd.signalAt(fs, i, r.definition);
      if (s == null) continue;
      if (side != null && s != side) return (null, null, 'rules_disagree');
      side ??= s;
      by ??= r;
    }
    return side == null ? (null, null, 'conditions_not_met') : (side, by, null);
  }

  Map<String, dynamic> toJson() => {
        'name': name, 'source': source, 'text': text,
        'rules': [for (final r in rules) r.toJson()], 'untestable': untestable,
      };

  static ActiveStrategy fromJson(Map j) => ActiveStrategy(
        name: j['name'] as String? ?? '',
        source: j['source'] as String? ?? 'text',
        text: j['text'] as String? ?? '',
        rules: [for (final r in (j['rules'] as List? ?? const [])) LiteRule.fromJson(r as Map)],
        untestable: [...(j['untestable'] as List? ?? const []).cast<String>()],
      );

  static const _key = 'lite_active_strategy';

  static Future<ActiveStrategy?> load() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_key);
      return s == null ? null : fromJson(jsonDecode(s) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> save() async => (await SharedPreferences.getInstance()).setString(_key, jsonEncode(toJson()));

  static Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);
}
