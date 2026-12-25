/// UATA Lite: the ONE active strategy — read from a video, a picture or written text, checked on the chart.
///
/// Each rule sentence of the source becomes its own small definition (a video often explains several setups — they
/// are alternatives, not conditions that must all hold at once). On a chart, the first rule whose conditions hold on
/// the last CLOSED candle gives the signal; rules that disagree (one BUY, one SELL) give WAIT. No testing, no approval:
/// the user tries a strategy by activating it.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../engine/knowledge/textnorm.dart' as tn;
import '../engine/strategy/conditions.dart' as cd;
import '../engine/strategy/features.dart';
import '../engine/strategy/infer_rules.dart';
import '../engine/strategy/po_indicators.dart' as po;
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
    final dots = _fromSarLines(text, name: name, source: source);
    if (dots != null) return dots;
    final notes = <String>[];
    final params = _indicatorSettings(text.split(RegExp(r'\r?\n')), notes);
    List<Map<String, dynamic>> withSettings(List l) => [
          for (final c in l) {...(c as Map).cast<String, dynamic>(), ...?params[c['id']]},
        ];
    text = structuredToSentences(text);
    final rules = <LiteRule>[];
    final untestable = <String>[];
    final entries = <(String, Map<String, dynamic>)>[];
    final vetoes = <Map<String, dynamic>>[]; // "do not enter when …" rules filter every entry rule
    // the stated rules, then sentences without buy / sell words (side from the condition), and when nothing else is
    // found a buy and a sell proposal from the indicator names (a chart picture's labels)
    final read = readRules(text, source);
    final inferred = read.where((r) => r.location.endsWith(inferredMark)).length;
    if (inferred > 0) {
      final proposal = read.every((r) => r.location.endsWith(inferredMark) && RegExp(r'^(buy|sell): ').hasMatch(r.text));
      notes.add(proposal ? 'proposed:${read.length}' : 'inferred:$inferred');
    }
    for (final r in read) {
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
        rules.add(LiteRule(
            t,
            cd.validateDefinition({
              ...d,
              'long': {'all': withSettings((d['long'] as Map)['all'] as List)},
              'short': {'all': withSettings((d['short'] as Map)['all'] as List)},
              'veto': withSettings([...d['veto'] as List, ...vetoes]),
              'duration_sec': 60,
            })));
      } catch (_) {
        untestable.add(t);
      }
    }
    return ActiveStrategy(name: name, source: source, text: text, rules: rules, untestable: untestable, notes: notes);
  }

  bool get usable => rules.isNotEmpty;

  // ---- short Parabolic SAR rules: "شراء: نقطتان على الأقل تحت السعر بشكل مائل صاعد بعد الانقلاب" ----

  static final _sideLine = RegExp(r'^\s*[-•*·]?\s*(شراء|بيع|BUY|SELL|CALL|PUT)(?![A-Za-z])[^:：\n]{0,20}[:：]\s*(.+)$', caseSensitive: false);

  static String _westernDigits(String t) =>
      t.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}').replaceAll('٫', '.');

  /// "at least two dots" → 2 (digits or the Arabic / English number words); null when the line is not about dots.
  static int? _dotCount(String line) {
    final l = _westernDigits(line).toLowerCase();
    if (!RegExp(r'نقط|نقاط|dots?\b').hasMatch(l)) return null;
    final d = RegExp(r'(\d+)\s*(?:نقط|نقاط|dots?)').firstMatch(l);
    if (d != null) return int.parse(d.group(1)!);
    const words = {'نقطتان': 2, 'نقطتين': 2, 'two': 2, 'ثلاث': 3, 'three': 3, 'اربع': 4, 'أربع': 4, 'four': 4, 'خمس': 5, 'five': 5};
    for (final e in words.entries) {
      if (l.contains(e.key)) return e.value;
    }
    return 2;
  }

  /// The SAR settings written in the text: "Parabolic SAR (0.001 / 0.1)", "تسارع 0.001 … أقصى تسارع 0.1",
  /// "Step: 0.02 … Maximum: 0.2".
  static (double, double)? _sarSettings(String text) {
    final t = _westernDigits(text);
    final pair = RegExp(r'(?:parabolic\s*sar|\bsar\b)[^\d\n]{0,20}(\d+(?:\.\d+)?)\s*[/,،]\s*(\d+(?:\.\d+)?)', caseSensitive: false)
        .firstMatch(t);
    double? step = pair == null ? null : double.tryParse(pair.group(1)!), mx = pair == null ? null : double.tryParse(pair.group(2)!);
    step ??= double.tryParse(RegExp(r'(?<!أقصى\s)(?:تسارع|step)\s*[:：]?\s*(\d+(?:\.\d+)?)', caseSensitive: false).firstMatch(t)?.group(1) ?? '');
    mx ??= double.tryParse(RegExp(r'(?:أقصى\s*تسارع|اقصى\s*تسارع|maximum|max)\s*[:：]?\s*(\d+(?:\.\d+)?)', caseSensitive: false).firstMatch(t)?.group(1) ?? '');
    if (step == null || mx == null || step < 0.001 || step > mx || mx > 1) return null;
    return (step, mx);
  }

  /// Each "BUY: …dots…" / "شراء: …نقاط…" line becomes one rule on the Parabolic SAR dots (at least N dots on the
  /// trade's side since the flip, the last N sloping the trade's way). Null when no such line is in the text.
  static ActiveStrategy? _fromSarLines(String text, {required String name, required String source}) {
    final lines = text.split(RegExp(r'\r?\n'));
    final found = <(String, bool, int)>[];
    for (final l in lines) {
      final m = _sideLine.firstMatch(l);
      if (m == null) continue;
      final n = _dotCount(m.group(2)!);
      if (n == null) continue;
      final w = m.group(1)!.toUpperCase();
      found.add((l.trim(), w == 'BUY' || w == 'CALL' || w == 'شراء', n));
    }
    if (found.isEmpty) return null;
    final sar = _sarSettings(text);
    final notes = [if (sar != null) 'sar:${sar.$1},${sar.$2}'];
    final rules = <LiteRule>[];
    final untestable = <String>[];
    for (final (t, buy, n) in found) {
      final c = {'id': buy ? 'sar_trend_up' : 'sar_trend_down', 'dots': n, if (sar != null) 'step': sar.$1, if (sar != null) 'max': sar.$2};
      try {
        rules.add(LiteRule(
            t,
            cd.validateDefinition({
              'long': {'all': buy ? [c] : []},
              'short': {'all': buy ? [] : [c]},
              'veto': const [],
              'duration_sec': 60,
            })));
      } catch (_) {
        untestable.add(t);
      }
    }
    return ActiveStrategy(name: name, source: source, text: text, rules: rules, untestable: untestable, notes: notes);
  }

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
      final own = _maSarFilter(p);
      if (own != null) {
        if (own['id'] != 'fractal_room') vetoes.add(own);
        continue;
      }
      final c = tn.concepts(p)..removeWhere((k) => k.startsWith('act_'));
      if (c.isEmpty || !c.every(const {'volatility', 'sideways'}.contains)) continue;
      vetoes.addAll((translateRules([{'text': p, 'actions': ['act_avoid'], 'conditions': c.toList()}])['veto'] as List)
          .cast<Map<String, dynamic>>());
    }
    final notes = <String>[];
    final params = _indicatorSettings(lines, notes);
    for (var k = 0; k < vetoes.length; k++) {
      final v = vetoes[k];
      if (v['id'] == 'ma_flat' || v['id'] == 'ma_far') vetoes[k] = {...v, ...?params['ma']};
      if (v['id'] == 'sar_choppy') vetoes[k] = {...v, ...?params['sar']};
    }
    // "price within 0.5 ATR of an opposite fractal" (an entry check, it depends on the side)
    Map<String, dynamic>? room;
    for (final l in lines) {
      final f = _avoidLine.hasMatch(_point(l)) ? _maSarFilter(_point(l)) : null;
      if (f != null && f['id'] == 'fractal_room') room = f;
    }
    // "EXTRA CONFIRMATION": the fractal close is required unless the heading says OPTIONAL
    var fractalConfirm = false;
    for (var i = 0; i < lines.length; i++) {
      if (!RegExp(r'CONFIRMATION', caseSensitive: false).hasMatch(lines[i]) || !_upperHeading(lines[i])) continue;
      final sec = [for (var j = i + 1; j < lines.length && j <= i + 8 && !lines[j].trim().startsWith('---'); j++) lines[j]].join(' ');
      if (!sec.toLowerCase().contains('fractal')) continue;
      final optional = RegExp(r'OPTIONAL|اختياري', caseSensitive: false).hasMatch(lines[i]);
      fractalConfirm = !optional;
      notes.add(optional ? 'fractal:optional' : 'fractal:required');
    }
    for (final (heading, buy, body) in blocks) {
      final kept = [for (final b in body) if (!_avoidLine.hasMatch(_point(b))) b];
      final side = buy ? 'long' : 'short';
      final setup = _maSarSetup(heading, kept, buy, params);
      final Map<String, dynamic> d;
      final List<Map<String, dynamic>> conds;
      if (setup != null) {
        d = {'veto': const []};
        conds = [
          ...setup,
          if (room != null)
            {'id': buy ? 'fractal_room_above' : 'fractal_room_below', 'atr': room['atr'], ...?params[buy ? 'fractal_room_above' : 'fractal_room_below']},
          if (fractalConfirm) {'id': buy ? 'fractal_break_up' : 'fractal_break_down', ...?params[buy ? 'fractal_break_up' : 'fractal_break_down']},
        ];
      } else {
        final c = tn.concepts([heading, ...kept].join('\n'))..removeWhere((k) => k.startsWith('act_'));
        d = translateRules([
          {'text': heading, 'actions': [buy ? 'act_buy' : 'act_sell'], 'conditions': c.toList()}
        ]);
        conds = [
          for (final x in (d[side] as Map)['all'] as List) {...(x as Map).cast<String, dynamic>(), ...?params[x['id']]},
        ];
      }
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
    final names = {
      'alligator', 'momentum', 'macd', 'moving average', 'parabolic sar', //
      ..._poNames,
    };
    // the names a line mentions, leaving out a name inside a longer one ("fractal" in "fractal chaos bands")
    Set<String> hits(String l) {
      final low = l.toLowerCase();
      final h = names.where(low.contains).toSet();
      return {for (final n in h) if (!h.any((m) => m != n && m.contains(n))) n};
    }
    int named(String l) => hits(l).length;
    bool owns(String l, String name) => hits(l).contains(name);
    List<num>? numbersNear(String name, [String key = r'period|فتر']) {
      for (var i = 0; i < lines.length; i++) {
        // the line must name this indicator alone (not a title "ALLIGATOR + MOMENTUM + MACD")
        if (!owns(lines[i], name) || named(lines[i]) > 1) continue;
        for (var j = i; j < lines.length && j <= i + 6; j++) {
          final l = lines[j];
          if (j > i && named(l) > 0 && !owns(l, name)) break; // another indicator's settings
          final k = RegExp(key, caseSensitive: false).firstMatch(l);
          if (k == null) continue;
          var tail = l.substring(k.end);
          final colon = tail.lastIndexOf(RegExp('[:：]'));
          if (colon >= 0) tail = tail.substring(colon + 1);
          final n = [for (final m in RegExp(r'\d+(\.\d+)?').allMatches(tail)) num.parse(m[0]!)];
          if (n.isNotEmpty) return n;
        }
      }
      return null;
    }

    final out = <String, Map<String, dynamic>>{};
    final a0 = numbersNear('alligator');
    final a = a0 != null && a0.every((v) => v is int) ? a0.cast<int>() : null;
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
    final mo = numbersNear('momentum')?.whereType<int>().toList();
    if (mo != null && mo.length == 1 && mo.first >= 1 && mo.first <= 200) {
      out['momentum_bars_up'] = out['momentum_bars_down'] = {'period': mo.first};
      notes.add('momentum:${mo.first}');
    }
    final mc = numbersNear('macd')?.whereType<int>().toList();
    if (mc != null && mc.length == 1 && mc.first >= 1 && mc.first < 26) {
      out['macd_above'] = out['macd_below'] = {'fast': mc.first};
      notes.add('macd:${mc.first},26,9');
    } else if (mc != null && mc.length == 3 && mc[0] >= 1 && mc[0] < mc[1] && mc[1] <= 300 && mc[2] >= 1 && mc[2] <= 100) {
      out['macd_above'] = out['macd_below'] = {'fast': mc[0], 'slow': mc[1], 'signal': mc[2]};
      notes.add('macd:${mc[0]},${mc[1]},${mc[2]}');
    }
    // the white line: "Type: EMA / SMA", "Period: 20"; the yellow dots: "Step: 0.02", "Maximum: 0.2"
    final mp = numbersNear('moving average');
    String? kind;
    for (var i = 0; i < lines.length && kind == null; i++) {
      if (!lines[i].toLowerCase().contains('moving average') || named(lines[i]) > 1) continue;
      for (var j = i; j < lines.length && j <= i + 6; j++) {
        final l = lines[j].toLowerCase();
        if (j > i && named(l) > 0 && !l.contains('moving average')) break;
        if (RegExp(r'\b(sma|simple)\b').hasMatch(l)) {
          kind = 'sma';
          break;
        }
        if (RegExp(r'\b(ema|exponential)\b').hasMatch(l)) {
          kind = 'ema';
          break;
        }
      }
    }
    if (mp != null && mp.length == 1 && mp.first is int && (mp.first as int) >= 1 && (mp.first as int) <= 300) {
      out['ma'] = {'ma': kind ?? 'ema', 'period': mp.first};
      notes.add('ma:${kind ?? 'ema'},${mp.first}');
    } else if (kind != null) {
      out['ma'] = {'ma': kind, 'period': 20};
      notes.add('ma:$kind,20');
    }
    final step = numbersNear('parabolic sar', r'step'), mx = numbersNear('parabolic sar', r'max');
    if (step != null && mx != null && step.length == 1 && mx.length == 1 && step.first >= 0.001 && step.first <= mx.first && mx.first <= 1) {
      out['sar'] = {'step': step.first.toDouble(), 'max': mx.first.toDouble()};
      notes.add('sar:${step.first},${mx.first}');
    }
    // Pocket Option indicators: "CCI period 14", "SuperTrend (10, 3)", "OsMA 12, 26, 9" …
    for (final e in _poSettings.entries) {
      final (label, ids, keys) = e.value;
      List<num>? n;
      for (final name in e.key.split('|')) {
        n ??= numbersNear(name);
        n ??= _bracketNumbers(lines, name, named, owns);
      }
      if (n == null || n.isEmpty) continue;
      if (label == 'ZigZag' && n.length == 3) n = [n[0], n[2]]; // "ZigZag (12, 5, 3)": depth, deviation, backstep
      final p = <String, dynamic>{
        for (var k = 0; k < keys.length && k < n.length; k++)
          keys[k]: const {'mult', 'deviation'}.contains(keys[k]) ? n[k].toDouble() : n[k],
      };
      try {
        for (final id in ids) {
          cd.validate({'id': id, ...p});
        }
      } catch (_) {
        continue; // numbers that do not fit the indicator: keep its usual settings
      }
      final usual = {...?po.optional[ids.first], ...cd.catalog[ids.first]!.params};
      if (p.entries.every((e) => usual[e.key] == e.value)) continue; // the usual settings, written out: nothing to change
      for (final id in ids) {
        out[id] = p;
      }
      notes.add('set:$label:${p.values.join(', ')}');
    }
    return out;
  }

  // name(s) in the text → (label, condition ids, settings in the order they are usually written)
  static const _poSettings = <String, (String, List<String>, List<String>)>{
    'cci|قناة السلع': ('CCI', ['cci_above', 'cci_below', 'cci_cross_up', 'cci_cross_down'], ['period']),
    'williams|ويليامز': ('Williams %R', ['wpr_above', 'wpr_below'], ['period']),
    'supertrend|super trend|سوبر ترند': ('SuperTrend', ['supertrend_up', 'supertrend_down', 'supertrend_flip_up', 'supertrend_flip_down'], ['period', 'mult']),
    'keltner|كيلتنر': ('Keltner Channel', ['keltner_above', 'keltner_below'], ['period', 'mult']),
    'donchian|دونشيان': ('Donchian Channel', ['donchian_break_up', 'donchian_break_down'], ['period']),
    'envelope|المغلفات': ('Envelopes', ['envelope_above', 'envelope_below'], ['period', 'deviation']),
    'aroon|أرون': ('Aroon', ['aroon_bull', 'aroon_bear'], ['period']),
    'demarker|ديماركر': ('DeMarker', ['demarker_above', 'demarker_below'], ['period']),
    'bulls power|قوة الثيران': ('Bulls Power', ['bulls_power_above_zero', 'bulls_power_falling'], ['period']),
    'bears power|قوة الدببة': ('Bears Power', ['bears_power_below_zero', 'bears_power_rising'], ['period']),
    'rate of change|معدل التغير': ('Rate of Change', ['roc_above', 'roc_below'], ['period']),
    'osma': ('OsMA', ['osma_above_zero', 'osma_below_zero', 'osma_rising', 'osma_falling'], ['fast', 'slow', 'signal']),
    'vortex|الدوامة|فورتكس': ('Vortex', ['vortex_bull', 'vortex_bear', 'vortex_cross_up', 'vortex_cross_down'], ['period']),
    'schaff|مؤشر شاف|شاف ترند': ('Schaff Trend Cycle', ['stc_above', 'stc_below', 'stc_cross_up', 'stc_cross_down'], ['fast', 'slow', 'cycle']),
    'ichimoku|إيشيموكو|ايشيموكو': ('Ichimoku', ['ichimoku_above_cloud', 'ichimoku_below_cloud', 'ichimoku_tk_cross_up', 'ichimoku_tk_cross_down'],
        ['tenkan', 'kijun', 'senkou']),
    'zigzag|zig zag|زيجزاج|زيغزاغ': ('ZigZag', ['zigzag_up', 'zigzag_down', 'zigzag_turn_up', 'zigzag_turn_down'], ['depth', 'backstep']),
    'fractal chaos|chaos bands|نطاقات الفوضى': ('Fractal Chaos Bands', ['fcb_break_up', 'fcb_break_down'], ['period']),
    'bollinger bands width|bollinger band width|bands width|bandwidth|عرض بولينجر|عرض البولينجر':
        ('Bollinger Bands Width', ['bbw_squeeze', 'bbw_expanding'], ['period', 'deviation']),
    // the built-in indicators: their settings are optional (absent → the usual 14 / 20, 2 / 14, 3, 3 …)
    'rsi|القوة النسبية': ('RSI', ['rsi_below', 'rsi_above'], ['period']),
    'bollinger|بولينجر|بولنجر': ('Bollinger Bands', ['bb_below_lower', 'bb_above_upper'], ['period', 'deviation']),
    'stochastic|ستوكاستيك|ستوكاستك': ('Stochastic', ['stoch_below', 'stoch_above', 'stoch_cross_up', 'stoch_cross_down'], ['k', 'd', 'smooth']),
    'adx|average directional': ('ADX', ['adx_above', 'adx_below', 'di_bull', 'di_bear'], ['period']),
    'atr|average true range|متوسط المدى الحقيقي': ('ATR', ['atr_rising', 'atr_falling'], ['period']),
    'fractal|فراكتل|فركتل': ('Fractal', ['fractal_break_up', 'fractal_break_down', 'fractal_room_above', 'fractal_room_below'], ['period']),
  };
  static final _poNames = [for (final k in _poSettings.keys) ...k.split('|')];

  /// Numbers in brackets right after an indicator's name on its own line: "SuperTrend (10, 3)".
  static List<num>? _bracketNumbers(List<String> lines, String name, int Function(String) named, bool Function(String, String) owns) {
    for (final l in lines) {
      final low = _westernDigits(l).toLowerCase();
      final at = low.indexOf(name);
      if (at < 0 || !owns(low, name) || named(low) > 1) continue;
      final m = RegExp(r'^[^(\n]{0,30}\(([\d.,\s/،]+)\)').firstMatch(low.substring(at + name.length));
      if (m == null) continue;
      final n = [for (final x in RegExp(r'\d+(\.\d+)?').allMatches(m.group(1)!)) num.parse(x[0]!)];
      if (n.isNotEmpty) return n;
    }
    return null;
  }

  static int? _intAfter(String text, String pattern) {
    final m = RegExp(pattern, caseSensitive: false).firstMatch(text);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  static double? _numAfter(String text, String pattern) {
    final m = RegExp(pattern, caseSensitive: false).firstMatch(text);
    return m == null ? null : double.tryParse(m.group(1)!);
  }

  /// An entry section of the moving-average strategy: "breakout … touches the moving average" (setup 1) or
  /// "pullback … toward the moving average" (setup 2). Null for any other section.
  static List<Map<String, dynamic>>? _maSarSetup(String heading, List<String> body, bool buy, Map<String, Map<String, dynamic>> params) {
    final t = [heading, ...body].join('\n').toLowerCase();
    if (!t.contains('moving average') && !t.contains('white line')) return null;
    final base = {...?params['ma'], ...?params['sar']};
    if (t.contains('breakout') && (t.contains('touch') || t.contains('retest'))) {
      return [
        {
          'id': buy ? 'ma_retest_up' : 'ma_retest_down', ...base,
          'within': ?_intAfter(t, r'within\s+(\d+)\s+candles?\s+after'),
          'flip': ?_intAfter(t, r'within\s+(\d+)\s+candles?\s+of'),
          'slope': ?_intAfter(t, r'than\s+(\d+)\s+candles?\s+ago'),
        }
      ];
    }
    if (t.contains('pullback') || t.contains('pull back')) {
      return [
        {
          'id': buy ? 'ma_pullback_up' : 'ma_pullback_down', ...base,
          'trend': ?_intAfter(t, r'last\s+(\d+)\s+candles?'),
          'pull': ?_intAfter(t, r'1\s*(?:to|-|–)\s*(\d+)\s+(?:red|green)?\s*candles?'),
          'slope': ?_intAfter(t, r'than\s+(\d+)\s+candles?\s+ago'),
        }
      ];
    }
    return null;
  }

  /// A "Do not enter / Avoid trading when …" point of the moving-average strategy, as a condition (null otherwise).
  /// 'fractal_room' is returned with its ATR distance; the caller turns it into the side's own check.
  static Map<String, dynamic>? _maSarFilter(String line) {
    final l = line.toLowerCase();
    final sarWord = l.contains('sar') || l.contains('dots');
    if (l.contains('fractal') && l.contains('atr')) {
      return {'id': 'fractal_room', 'atr': _numAfter(l, r'([\d.]+)\s*atr') ?? 0.5};
    }
    if (l.contains('moving average') && l.contains('flat')) {
      return {
        'id': 'ma_flat',
        'atr': ?_numAfter(l, r'([\d.]+)\s*atr'),
        'crosses': ?_intAfter(l, r'(\d+)\s*times'),
        'window': ?_intAfter(l, r'last\s+(\d+)\s+candles?'),
      };
    }
    if (sarWord && l.contains('flip')) {
      return {
        'id': 'sar_choppy',
        'flips': ?_intAfter(l, r'(\d+)\s*(?:or more\s*)?times'),
        'window': ?_intAfter(l, r'last\s+(\d+)\s+candles?'),
      };
    }
    if (RegExp(r'(huge|big|large|giant)\s+candle').hasMatch(l)) {
      return {'id': 'big_candle', 'mult': ?_numAfter(l, r'([\d.]+)\s*times')};
    }
    if (l.contains('moving average') && (l.contains('away') || l.contains('far'))) {
      return {'id': 'ma_far', 'atr': ?_numAfter(l, r'([\d.]+)\s*atr')};
    }
    return null;
  }

  /// A note in the user's language.
  static String describeNote(String note, String lang) {
    final i = note.indexOf(':');
    final k = note.substring(0, i), v = note.substring(i + 1);
    final ar = lang == 'ar';
    switch (k) {
      case 'inferred':
        return ar
            ? 'استُنتج اتجاه $v قاعدة من الشرط نفسه (لم تُكتب فيها كلمة شراء أو بيع) — راجعها قبل الاعتماد'
            : 'The side of $v rule(s) was inferred from the condition itself (no buy / sell word) — check before approving';
      case 'proposed':
        return ar
            ? 'لا توجد قواعد مكتوبة: هذا اقتراح من المؤشرات الظاهرة بقراءتها المعتادة — ليس قاعدة صاحب الشرح، راجعه قبل الاعتماد'
            : 'No written rules: this is a proposal from the indicators shown, read the usual way — not the author\'s rule; check before approving';
      case 'set':
        final j = v.indexOf(':');
        return ar ? 'إعداد ${v.substring(0, j)}: ${v.substring(j + 1)}' : '${v.substring(0, j)} settings: ${v.substring(j + 1)}';
      case 'ma':
        final p = v.split(',');
        return ar ? 'الخط الأبيض: ${p[0].toUpperCase()} ${p[1]}' : 'White line: ${p[0].toUpperCase()} ${p[1]}';
      case 'sar':
        final p = v.split(',');
        return ar ? 'النقاط الصفراء (SAR): الخطوة ${p[0]}، الحد ${p[1]}' : 'Yellow dots (SAR): step ${p[0]}, maximum ${p[1]}';
      case 'fractal':
        return v == 'optional'
            ? (ar ? 'تأكيد الفراكتل اختياري: لم يُشترط' : 'Fractal confirmation is optional: not required')
            : (ar ? 'تأكيد الفراكتل مطلوب: الإغلاق خلف آخر فراكتل' : 'Fractal confirmation required: a close beyond the last fractal');
      case 'fractal_period':
        return ar ? 'الفراكتل: البرنامج يستخدم شمعتين على كل جانب (كتبت $v)' : 'Fractals: 2 candles on each side are used (you wrote $v)';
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
  /// `early`: the reading was taken just before the close — the forming candle counts as closed.
  (String?, LiteRule?, String?) evaluate(Map reading, {bool early = false}) {
    final closed = [
      for (final c in (reading['candles'] as List? ?? const []))
        if ((c as Map)['status'] == 'closed' || (early && c['status'] == 'possibly_forming')) c
    ];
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
