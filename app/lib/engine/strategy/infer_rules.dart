/// Rules from texts that do not say "buy" / "sell" in a rule sentence — port of strategy/infer_rules.py (UATA and
/// UATA Lite): the side from the condition itself, stated actions without "if / when", and a proposal from the
/// indicators named in a picture. Every rule made here is marked `inferred` in its location and is only a candidate.
library;

import '../knowledge/rules.dart';
import '../knowledge/textnorm.dart';
import 'translate.dart';

const inferredMark = 'inferred';
const oscillators = {'rsi', 'stochastic', 'cci', 'williams_r', 'demarker', 'schaff'};
const bands = {'bollinger', 'keltner', 'envelopes'}; // read like oscillators: a close below the lower band is a buy

/// Indicators that can be read from a chart's labels, in the order the proposal lists them.
const indicatorConcepts = [
  'alligator', 'moving_average', 'ichimoku', 'supertrend', 'sar', 'macd', 'macd_signal', 'momentum_bars', //
  'awesome', 'accelerator', 'osma', 'rsi', 'stochastic', 'cci', 'williams_r', 'demarker', 'schaff', 'roc',
  'bollinger', 'keltner', 'donchian', 'envelopes', 'fractal', 'fractal_chaos', 'zigzag', 'aroon', 'vortex',
  'bulls_power', 'bears_power', 'adx',
];
const _filters = {'adx'}; // the same on both sides: never a proposal on its own

const _w = r'\p{L}\p{N}_';
String _ar(String words) => '(?<![؀-ۿ])(?:[وفبلك]?(?:ال)?)(?:$words)(?![؀-ۿ])';
RegExp _re(String en, String ar, [String arrows = '']) =>
    RegExp('(?<![$_w])(?:$en)(?![$_w])|${_ar(ar)}${arrows.isEmpty ? '' : '|[$arrows]'}', unicode: true);

final _up = _re('up|upward|upwards|rising|rises|rise|above|over|bullish|green|higher|uptrend',
    'صاعد|صاعده|صعود|يصعد|فوق|اعلي|اخضر|خضراء|ارتفاع|يرتفع', '↑⬆▲');
final _down = _re('down|downward|downwards|falling|falls|fall|below|under|bearish|red|lower|downtrend',
    'هابط|هابطه|هبوط|يهبط|تحت|اسفل|احمر|حمراء|انخفاض|ينخفض', '↓⬇▼');
final _above = _re('above|over', 'فوق|اعلي');
final _below = _re('below|under', 'تحت|اسفل');
const _natural = {
  'uptrend': 'act_buy', 'support': 'act_buy', 'downtrend': 'act_sell', 'resistance': 'act_sell', //
  ...chartPatternSide,
};

String _loc(String location) => location.isEmpty ? inferredMark : '$location · $inferredMark';

String _strip(String s) {
  const chars = ' -•*\t';
  var a = 0, b = s.length;
  while (a < b && chars.contains(s[a])) {
    a++;
  }
  while (b > a && chars.contains(s[b - 1])) {
    b--;
  }
  return s.substring(a, b);
}

/// (action, concepts to add) for a sentence without an action word, or null when the side is not clear.
(String, Set<String>)? _side(Set<String> cs, String t) {
  if (cs.contains('oversold') || cs.contains('overbought')) {
    if (cs.contains('oversold') && cs.contains('overbought')) return null;
    return cs.contains('oversold') ? ('act_buy', <String>{}) : ('act_sell', <String>{});
  }
  if (cs.any((c) => oscillators.contains(c) || bands.contains(c))) {
    final above = _above.hasMatch(t), below = _below.hasMatch(t);
    if (above != below) {
      final osc = cs.any(oscillators.contains);
      return below ? ('act_buy', {if (osc) 'oversold'}) : ('act_sell', {if (osc) 'overbought'});
    }
  }
  final up = _up.hasMatch(t), down = _down.hasMatch(t);
  if (up != down) return up ? ('act_buy', <String>{}) : ('act_sell', <String>{});
  final nat = {for (final c in cs) if (_natural.containsKey(c)) _natural[c]!};
  if (nat.length == 1) return (nat.first, <String>{});
  return null;
}

bool _testable(CandidateRule r) {
  final d = translateRules([r.toJson()]);
  return ((d['long'] as Map)['all'] as List).isNotEmpty || ((d['short'] as Map)['all'] as List).isNotEmpty ||
      (d['veto'] as List).isNotEmpty;
}

/// Stage 1: rules from the sentences [extractRules] left out (`taken`: what it found, default: run it).
List<CandidateRule> inferRules(String text, [String location = '', List<CandidateRule>? taken]) {
  taken ??= extractRules(text, location);
  final done = [for (final r in taken) r.text];
  final out = <CandidateRule>[];
  for (final sent in text.split(sentenceSplit)) {
    final s = _strip(sent);
    if (s.length < 8 || s.length > 400 || done.any((d) => d == s || d.endsWith(s))) continue;
    final t = normalize(s);
    final cs = concepts(s);
    var acts = cs.where(actions.contains).toList()..sort();
    var conds = cs.where((c) => !actions.contains(c)).toSet();
    if (conds.isEmpty) continue;
    if (acts.isEmpty) {
      final side = _side(conds, t);
      if (side == null) continue;
      acts = [side.$1];
      conds = {...conds, ...side.$2};
    } else if (acts.contains('act_avoid') && acts.contains('act_enter')) {
      acts.remove('act_enter');
    }
    final rule = CandidateRule(s, acts, conds.toList()..sort(), [for (final m in tfRe.allMatches(t)) m[0]!], _loc(location));
    // a heading such as "BUY – Three White Soldiers" repeats a rule already read: nothing new
    final a = acts.toSet();
    if ([...taken, ...out].any((r) => r.actions.toSet().containsAll(a) && a.containsAll(r.actions) && r.conditions.toSet().containsAll(conds))) {
      continue;
    }
    if (_testable(rule)) out.add(rule);
  }
  return out;
}

/// Stage 3: a buy and a sell proposal from the indicators named in a text (e.g. a chart's labels).
List<CandidateRule> proposeFromIndicators(String text, [String location = '']) {
  final cs = concepts(text);
  final found = [for (final c in indicatorConcepts) if (cs.contains(c)) c];
  if (found.contains('fractal_chaos')) found.remove('fractal');
  if (!found.any((c) => !_filters.contains(c))) return [];
  final names = found.join(', ');
  final out = <CandidateRule>[];
  for (final (act, extra, word) in const [('act_buy', 'oversold', 'buy'), ('act_sell', 'overbought', 'sell')]) {
    final conds = {...found, if (found.contains('rsi')) extra}.toList()..sort();
    final rule = CandidateRule('$word: $names', [act], conds, [], _loc(location));
    if (_testable(rule)) out.add(rule);
  }
  return out;
}

/// All three stages on one text: the stated rules, then the inferred ones, and the indicator proposal only when
/// nothing else was found.
List<CandidateRule> readRules(String text, [String location = '']) {
  final rules = extractRules(text, location);
  rules.addAll(inferRules(text, location, rules));
  return rules.isNotEmpty ? rules : proposeFromIndicators(text, location);
}
