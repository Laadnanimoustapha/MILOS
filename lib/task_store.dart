import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'task.dart';

class TaskStore {
  static const _key = 'milos.tasks.v1';
  static const _backupKey = 'milos.tasks.v1.backup';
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
    } catch (_) {
      final backup = await _preferences.getString(_backupKey);
      if (backup == null) rethrow;
      final tasks = _decode(backup);
      await _preferences.setString(_key, backup);
      return tasks;
    }
  }

  Future<void> save(List<Task> tasks) async {
    final previous = await load();
    final byId = {for (final task in previous) task.id: task};
    final merged = [
      for (final task in tasks) task.keepingLinesFrom(byId[task.id]),
    ];
    final value = jsonEncode(merged.map((task) => task.toJson()).toList());
    await _preferences.setString(_key, value);
    await _preferences.setString(_backupKey, value);
  }

  List<Task> _decode(String value) {
    final items = jsonDecode(value) as List<dynamic>;
    return items
        .map((item) => Task.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  /// Returns the next free task id for a list (0-safe when the list is empty).
  static int nextId(List<Task> tasks) =>
      tasks.isEmpty ? 1 : tasks.map((t) => t.id).reduce(max) + 1;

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
