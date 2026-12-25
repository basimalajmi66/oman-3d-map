/// UATA Lite only: up to 5 saved strategies; exactly one is active (the strip uses it). Nothing is deleted
/// automatically: when the 5 places are taken, the user deletes one first. The single strategy kept by older
/// versions becomes the first saved one (id 'legacy', so its virtual trades stay with it).
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'active_strategy.dart';

class SavedStrategy {
  SavedStrategy(this.id, this.strategy);
  final String id;
  ActiveStrategy strategy;
}

class LiteLibrary {
  LiteLibrary({List<SavedStrategy>? items, this.activeId, this.persist = false}) : items = items ?? [];

  /// In memory only (tests): the given strategy, active.
  factory LiteLibrary.memory(ActiveStrategy? s) =>
      s == null ? LiteLibrary() : LiteLibrary(items: [SavedStrategy('legacy', s)], activeId: 'legacy');

  static const max = 5;
  static const legacyId = 'legacy';
  static const _key = 'lite_strategies', _oldKey = 'lite_active_strategy';

  final List<SavedStrategy> items;
  String? activeId;
  final bool persist;
  int _seq = 0;

  bool get full => items.length >= max;
  SavedStrategy? get activeItem => items.where((e) => e.id == activeId).firstOrNull;
  ActiveStrategy? get active => activeItem?.strategy;

  static Future<LiteLibrary> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      final raw = p.getString(_key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map;
        final items = [
          for (final e in (j['items'] as List? ?? const []))
            SavedStrategy((e as Map)['id'] as String, ActiveStrategy.fromJson(e['strategy'] as Map)),
        ];
        final lib = LiteLibrary(items: items, activeId: j['active'] as String?, persist: true);
        if (lib.activeItem == null) lib.activeId = items.isEmpty ? null : items.first.id;
        return lib;
      }
    } catch (_) {
      // unreadable: start empty below (the older single strategy is still tried)
    }
    final lib = LiteLibrary(persist: true);
    final old = await ActiveStrategy.load(); // the one strategy of older versions
    if (old != null) {
      lib.items.add(SavedStrategy(legacyId, old));
      lib.activeId = legacyId;
      await lib._save();
      await p.remove(_oldKey);
    }
    return lib;
  }

  Future<void> _save() async {
    if (!persist) return;
    await (await SharedPreferences.getInstance()).setString(
        _key,
        jsonEncode({
          'active': activeId,
          'items': [for (final e in items) {'id': e.id, 'strategy': e.strategy.toJson()}],
        }));
  }

  /// Saves a new strategy and makes it the active one; false (nothing changed) when the 5 places are taken.
  Future<bool> add(ActiveStrategy s) async {
    if (full) return false;
    final id = '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
    items.add(SavedStrategy(id, s));
    activeId = id;
    await _save();
    return true;
  }

  Future<void> select(String id) async {
    if (items.every((e) => e.id != id)) return;
    activeId = id;
    await _save();
  }

  Future<void> remove(String id) async {
    items.removeWhere((e) => e.id == id);
    if (activeId == id) activeId = items.isEmpty ? null : items.first.id;
    await _save();
  }

  Future<void> rename(String id, String name) async {
    final e = items.where((e) => e.id == id).firstOrNull;
    if (e == null || name.trim().isEmpty) return;
    e.strategy = ActiveStrategy.fromJson({...e.strategy.toJson(), 'name': name.trim()});
    await _save();
  }

  Future<void> clear() async {
    items.clear();
    activeId = null;
    if (persist) {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key);
      await p.remove(_oldKey);
    }
  }
}
