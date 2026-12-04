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
import '../engine/knowledge/textnorm.dart' as tn;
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
  ActiveStrategy(
      {required this.name, required this.source, required this.text, required this.rules, this.untestable = const [], this.notes = const []});

  final String name;
  final String source; // video | image | text
  final String text; // everything that was read
  final List<LiteRule> rules; // the testable rules
  final List<String> untestable; // rule sentences with nothing the engine can check
  final List<String> notes; // how indicator settings in the text were read, e.g. 'alligator:16/7,9/6,5/4'

  /// Reads the rules of a text. Rules with no testable condition are listed in `untestable`.
  static ActiveStrategy fromText(String text, {required String name, required String source}) {
    final sectioned = _fromSections(text, name: name, source: source);
    if (sectioned != null) return sectioned;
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

  // ---- documents written in sections: "3. PUT ENTRY CONDITIONS" then "CONDITION 1 – ALLIGATOR" and points ----

  static final _dashBullet = RegExp(r'^\s*[-•*·▪●]');
  static final _subHeading =
      RegExp(r'^\s*(\d+[.)]\s*)?(CONDITION|CONFIRMATION|STEP|INDICATOR|RULE|الشرط|شرط|التأكيد)', caseSensitive: false);
  static final _avoidLine =
      RegExp(r'^(avoid|do not trade|don.t trade|never trade|do not enter|تجنب|لا تتداول|لا تدخل)', caseSensitive: false);
  static final _sideWord = RegExp(r'(^|[^A-Za-z])(BUY|SELL|CALL|PUT)([^A-Za-z]|$)|شراء|بيع', caseSensitive: false);

  /// A section heading: a short line that is not a "- point", mostly in capital letters ("3. PUT ENTRY CONDITIONS").
  static bool _upperHeading(String line) {
    if (_dashBullet.hasMatch(line)) return false;
    final t = line.trim().replaceFirst(RegExp(r'^\d+[.)]\s*'), '');
    if (t.isEmpty || t.length > 80) return false;
    final letters = RegExp('[A-Za-z]').allMatches(t).length, upper = RegExp('[A-Z]').allMatches(t).length;
    return letters >= 3 && upper >= 0.7 * letters;
  }

  static String _point(String line) => line.trim().replaceFirst(_bullet, '').trim();

  /// Reads a document whose entry rules are a capital-letter section with BUY / SELL / CALL / PUT in its heading.
  /// Everything inside the section (sub-headings, points, sentences) is ONE rule: every indicator it names must
  /// confirm. "Avoid …" points about volatility or a sideways market, anywhere in the document, filter the entries.
  /// Indicator settings written in the document (Alligator, Momentum, MACD periods) are applied. Null when the
  /// document has no such section.
  static ActiveStrategy? _fromSections(String text, {required String name, required String source}) {
    final lines = text.split(RegExp(r'\r?\n'));
    final rules = <LiteRule>[];
    final untestable = <String>[];
    final blocks = <(String, bool, List<String>)>[]; // heading, buy?, lines
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final m = _sideWord.firstMatch(l);
      if (m == null || !_upperHeading(l) || _subHeading.hasMatch(l)) continue;
      final w = m.group(0)!.toUpperCase();
      final buy = w.contains('BUY') || w.contains('CALL') || w.contains('شراء');
      final body = <String>[];
      var j = i + 1;
      for (; j < lines.length; j++) {
        final b = lines[j];
        if (b.trim().startsWith('---') || (_upperHeading(b) && !_subHeading.hasMatch(b))) break;
        body.add(b);
      }
      blocks.add((l.trim(), buy, body));
      i = j - 1;
    }
    if (blocks.isEmpty) return null;
    // a title such as "PUT STRATEGY – 15 SECOND CANDLES" is not the entry section when one is named as such
    final entry = RegExp(r'ENTRY|CONDITION|SETUP|دخول|شروط', caseSensitive: false);
    if (blocks.any((b) => entry.hasMatch(b.$1))) blocks.retainWhere((b) => entry.hasMatch(b.$1));
    // filters: "Avoid trading during extreme volatility", "Avoid sideways markets"
    final vetoes = <Map<String, dynamic>>[];
    for (final l in lines) {
      final p = _point(l);
      if (!_avoidLine.hasMatch(p)) continue;
      final c = tn.concepts(p)..removeWhere((k) => k.startsWith('act_'));
      if (c.isEmpty || !c.every(const {'volatility', 'sideways'}.contains)) continue;
      vetoes.addAll((translateRules([{'text': p, 'actions': ['act_avoid'], 'conditions': c.toList()}])['veto'] as List)
          .cast<Map<String, dynamic>>());
    }
    final notes = <String>[];
    final params = _indicatorSettings(lines, notes);
    for (final (heading, buy, body) in blocks) {
      final kept = [for (final b in body) if (!_avoidLine.hasMatch(_point(b))) b];
      final c = tn.concepts([heading, ...kept].join('\n'))..removeWhere((k) => k.startsWith('act_'));
      final d = translateRules([
        {'text': heading, 'actions': [buy ? 'act_buy' : 'act_sell'], 'conditions': c.toList()}
      ]);
      final side = buy ? 'long' : 'short';
      final conds = [
        for (final x in (d[side] as Map)['all'] as List) {...(x as Map).cast<String, dynamic>(), ...?params[x['id']]},
      ];
      if (conds.isEmpty) {
        untestable.add(heading);
        continue;
      }
      try {
        rules.add(LiteRule(
            heading,
            cd.validateDefinition({
              'long': {'all': buy ? conds : []},
              'short': {'all': buy ? [] : conds},
              'veto': [...d['veto'] as List, ...vetoes],
              'duration_sec': 60,
            })));
      } catch (_) {
        untestable.add(heading);
      }
    }
    return ActiveStrategy(name: name, source: source, text: text, rules: rules, untestable: untestable, notes: notes);
  }

  /// The numbers written after "Period" near an indicator's name, e.g. "INDICATOR 1: ALLIGATOR" … "- Period settings:
  /// 167, 9, 6, 5, 4". Returns the parameters per condition id, and a note per reading.
  static Map<String, Map<String, dynamic>> _indicatorSettings(List<String> lines, List<String> notes) {
    const names = ['alligator', 'momentum', 'macd'];
    int named(String l) => names.where(l.toLowerCase().contains).length;
    List<int>? numbersNear(String name) {
      for (var i = 0; i < lines.length; i++) {
        // the line must name this indicator alone (not a title "ALLIGATOR + MOMENTUM + MACD")
        if (!lines[i].toLowerCase().contains(name) || named(lines[i]) > 1) continue;
        for (var j = i; j < lines.length && j <= i + 6; j++) {
          final l = lines[j];
          if (j > i && named(l) > 0 && !l.toLowerCase().contains(name)) break; // another indicator's settings
          final k = RegExp(r'period|فتر', caseSensitive: false).firstMatch(l);
          if (k == null) continue;
          var tail = l.substring(k.end);
          final colon = tail.lastIndexOf(RegExp('[:：]'));
          if (colon >= 0) tail = tail.substring(colon + 1);
          final n = [for (final m in RegExp(r'\d+').allMatches(tail)) int.parse(m[0]!)];
          if (n.isNotEmpty) return n;
        }
      }
      return null;
    }

    final out = <String, Map<String, dynamic>>{};
    final a = numbersNear('alligator');
    List<int>? al;
    if (a != null && a.length == 5 && a.first >= 100 && a.first <= 999) {
      al = [a.first ~/ 10, a.first % 10, ...a.skip(1)]; // "167, 9, 6, 5, 4" = 16 shift 7, 9 shift 6, 5 shift 4
    } else if (a != null && a.length == 6) {
      al = a;
    } else if (a != null && a.length == 3) {
      al = [a[0], 8, a[1], 5, a[2], 3]; // periods only: the standard shifts
    }
    if (al != null) {
      final p = {'jaw': al[0], 'jaw_shift': al[1], 'teeth': al[2], 'teeth_shift': al[3], 'lips': al[4], 'lips_shift': al[5]};
      out['alligator_up'] = out['alligator_down'] = p;
      notes.add('alligator:${al[0]}/${al[1]},${al[2]}/${al[3]},${al[4]}/${al[5]}');
    }
    final mo = numbersNear('momentum');
    if (mo != null && mo.length == 1 && mo.first >= 1 && mo.first <= 200) {
      out['momentum_bars_up'] = out['momentum_bars_down'] = {'period': mo.first};
      notes.add('momentum:${mo.first}');
    }
    final mc = numbersNear('macd');
    if (mc != null && mc.length == 1 && mc.first >= 1 && mc.first < 26) {
      out['macd_above'] = out['macd_below'] = {'fast': mc.first};
      notes.add('macd:${mc.first},26,9');
    } else if (mc != null && mc.length == 3 && mc[0] >= 1 && mc[0] < mc[1] && mc[1] <= 300 && mc[2] >= 1 && mc[2] <= 100) {
      out['macd_above'] = out['macd_below'] = {'fast': mc[0], 'slow': mc[1], 'signal': mc[2]};
      notes.add('macd:${mc[0]},${mc[1]},${mc[2]}');
    }
    return out;
  }

  /// A note in the user's language.
  static String describeNote(String note, String lang) {
    final i = note.indexOf(':');
    final k = note.substring(0, i), v = note.substring(i + 1);
    final ar = lang == 'ar';
    switch (k) {
      case 'alligator':
        final p = v.split(',');
        return ar
            ? 'التمساح: الفك ${p[0]}، الأسنان ${p[1]}، الشفاه ${p[2]} (الفترة/الإزاحة)'
            : 'Alligator: jaw ${p[0]}, teeth ${p[1]}, lips ${p[2]} (period/shift)';
      case 'momentum':
        return ar
            ? 'الزخم: الفترة $v — «أغلب الأعمدة حمراء» = الزخم تحت الصفر ويهبط، وأغلب آخر 5 أعمدة هابطة'
            : 'Momentum: period $v — "most bars red" = momentum below zero and falling, most of the last 5 bars falling';
      case 'macd':
        final p = v.split(',');
        return ar
            ? 'MACD: سريع ${p[0]}، بطيء ${p[1]}، إشارة ${p[2]} — الخط الأزرق عبر الأحمر خلال آخر 3 شموع وما زال في جهته'
            : 'MACD: fast ${p[0]}, slow ${p[1]}, signal ${p[2]} — the blue line crossed the red one within the last 3 candles and stays on that side';
    }
    return note;
  }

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
        'rules': [for (final r in rules) r.toJson()], 'untestable': untestable, 'notes': notes,
      };

  static ActiveStrategy fromJson(Map j) => ActiveStrategy(
        name: j['name'] as String? ?? '',
        source: j['source'] as String? ?? 'text',
        text: j['text'] as String? ?? '',
        rules: [for (final r in (j['rules'] as List? ?? const [])) LiteRule.fromJson(r as Map)],
        untestable: [...(j['untestable'] as List? ?? const []).cast<String>()],
        notes: [...(j['notes'] as List? ?? const []).cast<String>()],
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
