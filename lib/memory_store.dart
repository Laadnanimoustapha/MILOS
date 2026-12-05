import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// MemoryStore — persists a list of plain-text memory strings.
// Each string is one fact Milos has learned about the user.
// Storage: shared_preferences key 'milos.memory.v1' as JSON array of strings.
// Zero external deps — Dart-only.
// ---------------------------------------------------------------------------
class MemoryStore {
  static const _key = 'milos.memory.v1';
  static const updatedAtKey = 'milos.memory.updated_at';
  final _prefs = SharedPreferencesAsync();

  static String _normalized(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<List<String>> load() async {
    try {
      final raw = await _prefs.getString(_key);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<String>()
          .where((s) => s.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<String> memories, {bool markUpdated = true}) async {
    final seen = <String>{};
    final clean = <String>[];
    for (final memory in memories) {
      final value = memory.trim();
      if (value.isNotEmpty && seen.add(_normalized(value))) clean.add(value);
    }
    await _prefs.setString(_key, jsonEncode(clean));
    if (markUpdated) {
      await _prefs.setString(
        updatedAtKey,
        DateTime.now().toUtc().toIso8601String(),
      );
    }
  }

  /// Adds a single new memory if it is not already present (case-insensitive).
  /// Returns the updated list.
  Future<List<String>> add(String memory) async {
    final current = await load();
    final norm = _normalized(memory);
    if (norm.isEmpty || current.any((m) => _normalized(m) == norm)) {
      return current;
    }
    // Keep at most 50 memories to avoid bloating the system prompt.
    final updated = [...current, memory.trim()];
    if (updated.length > 50) updated.removeAt(0); // drop oldest
    await save(updated);
    return updated;
  }

  Future<void> delete(int index) async {
    final current = await load();
    if (index < 0 || index >= current.length) return;
    current.removeAt(index);
    await save(current);
  }

  /// Forgets an exact memory, or one unique partial match requested in chat.
  Future<int> forget(String memory) async {
    final current = await load();
    final norm = _normalized(memory);
    var matches = current.where((m) => _normalized(m) == norm).toList();
    if (matches.isEmpty && norm.isNotEmpty) {
      matches = current.where((m) => _normalized(m).contains(norm)).toList();
    }
    if (matches.length != 1) return 0;
    final updated = current.where((m) => m != matches.single).toList();
    await save(updated);
    return 1;
  }

  Future<void> clear() async {
    await save(const []);
  }
}
