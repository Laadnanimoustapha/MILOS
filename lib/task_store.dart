import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'dev_log.dart';
import 'task.dart';

class TaskStore {
  static const _key = 'milos.tasks.v1';
  static const _backupKey = 'milos.tasks.v1.backup';
  static const _maxIdKey = 'milos.tasks.max_id';
  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();

  Future<List<Task>> load() async {
    final value = await _preferences.getString(_key);
    if (value == null) {
      final backup = await _preferences.getString(_backupKey);
      if (backup == null) return [];
      final tasks = _decode(backup);
      await _preferences.setString(_key, backup);
      return tasks;
    }
    try {
      return _decode(value);
    } catch (e) {
      debugLog('Task decode failed, falling back to backup: $e');
      final backup = await _preferences.getString(_backupKey);
      if (backup == null) rethrow;
      final tasks = _decode(backup);
      await _preferences.setString(_key, backup);
      return tasks;
    }
  }

  /// Saves the list as-is without a reload/merge round-trip. Use when the
  /// caller already holds the authoritative up-to-date list (the common case
  /// in the UI, which mutates its own copy).
  Future<void> save(List<Task> tasks) async {
    final stored = tasks
        .map((task) => task.updatedAt == null ? task.copyWith() : task)
        .toList();
    final value = jsonEncode(stored.map((task) => task.toJson()).toList());
    await _preferences.setString(_key, value);
    await _preferences.setString(_backupKey, value);
    // Keep the high-water mark above every id ever written.
    final maxId = stored.isEmpty ? 0 : stored.map((t) => t.id).reduce(max);
    if (maxId > (await _preferences.getInt(_maxIdKey) ?? 0)) {
      await _preferences.setInt(_maxIdKey, maxId);
    }
  }

  List<Task> _decode(String value) {
    final items = jsonDecode(value) as List<dynamic>;
    final tasks = <Task>[];
    for (final item in items) {
      try {
        tasks.add(Task.fromJson(item as Map<String, dynamic>));
      } catch (e) {
        // One malformed task (schema drift) must not lose the whole list.
        debugLog('Skipping malformed task entry: $e');
      }
    }
    return tasks;
  }

  /// Returns the next free task id for a list (0-safe when the list is empty).
  static int nextId(List<Task> tasks) =>
      tasks.isEmpty ? 1 : tasks.map((t) => t.id).reduce(max) + 1;

  /// Monotonic id allocator: never returns an id that was used before,
  /// even after deletions, so notification ids (taskId * 100 + index) can't
  /// collide with stale scheduled notifications.
  Future<int> allocateId() async {
    final tasks = await load();
    final next = max(
      nextId(tasks),
      (await _preferences.getInt(_maxIdKey) ?? 0) + 1,
    );
    await _preferences.setInt(_maxIdKey, next);
    return next;
  }

  static int countFailed(List<Task> tasks) =>
      tasks.where((t) => t.failed).length;

  static int countFailedToday(List<Task> tasks) {
    final now = DateTime.now();
    return tasks
        .where(
          (t) =>
              t.failed &&
              t.remindAt.year == now.year &&
              t.remindAt.month == now.month &&
              t.remindAt.day == now.day,
        )
        .length;
  }
}
