import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'dev_log.dart';
import 'memory_store.dart';
import 'reminder_service.dart';
import 'task.dart';
import 'task_store.dart';
import 'sync_reconciliation.dart';

/// Handles cloud backup sync, empty-local restore, and full data clearing.
/// Local SharedPreferences remains the primary runtime store for tasks,
/// archive, notifications, and progress.
class SyncService {
  static const _kStreakCount = 'milos.streak.count';
  static const _kStreakLastDate = 'milos.streak.last_date';
  static const _kWeekHistory = 'milos.week.history';
  static const _kPrayersPrefix = 'milos.habits.prayers.';
  static const _kCustomStreaks = 'milos.habits.custom_streaks.v2';
  static const _kCustomHabits = 'milos.habits.custom';
  static const _kNotes = 'milos.habits.notes';
  static const _kChatSessions = 'milos.chat.sessions.v1';
  static const _kUpdatedAt = 'milos.sync.updated_at';
  static const _kProgressUpdatedAt = 'milos.sync.progress_updated_at';
  static const _kDeletedTasks = 'milos.sync.deleted_tasks';
  static const _kDailyReportSettings = 'milos.daily_report.settings';
  static const _kLanguage = 'milos.language';

  static Timer? _debounce;
  static String? lastError;
  static DateTime? lastSuccessfulSync;

  /// Sends current local tasks (including archive) and progress to the server.
  /// Silent on network failures so offline usage is never blocked.
  ///
  /// Calls are debounced (10s trailing): bursts of task/habit mutations only
  /// trigger one upload after the last change, saving battery and traffic.
  static void syncNow() {
    _debounce?.cancel();
    unawaited(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setString(
          _kProgressUpdatedAt,
          DateTime.now().toUtc().toIso8601String(),
        ),
      ),
    );
    _debounce = Timer(const Duration(seconds: 10), () {
      unawaited(synchronize());
    });
  }

  static dynamic _decodeOpt(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _localProgress(
    SharedPreferences prefs,
    List<String> memories,
  ) {
    final prayersByDay = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_kPrayersPrefix)) continue;
      final raw = prefs.getString(key);
      if (raw == null) continue;
      try {
        prayersByDay[key.substring(_kPrayersPrefix.length)] = jsonDecode(raw);
      } catch (_) {}
    }
    return <String, dynamic>{
      'streakCount': prefs.getInt(_kStreakCount) ?? 0,
      'streakLastDate': prefs.getString(_kStreakLastDate) ?? '',
      'weekHistory': _decodeOpt(prefs, _kWeekHistory) ?? <String, dynamic>{},
      'prayersByDay': prayersByDay,
      'customStreaks': _decodeOpt(prefs, _kCustomStreaks),
      'customHabits': _decodeOpt(prefs, _kCustomHabits),
      'dailyReport': _decodeOpt(prefs, _kDailyReportSettings),
      'language': prefs.getString(_kLanguage) ?? 'en',
      'memories': memories,
      'memoryUpdatedAt': prefs.getString(MemoryStore.updatedAtKey),
    };
  }

  static Map<String, String> _loadDeletions(SharedPreferences prefs) {
    final decoded = _decodeOpt(prefs, _kDeletedTasks);
    return decoded is Map
        ? decoded.map((key, value) => MapEntry('$key', value?.toString() ?? ''))
        : <String, String>{};
  }

  static Future<void> recordTaskDeletion(int id) async {
    final prefs = await SharedPreferences.getInstance();
    final deletions = _loadDeletions(prefs);
    deletions['$id'] = DateTime.now().toUtc().toIso8601String();
    if (deletions.length > 200) {
      final keys = deletions.keys.toList()..sort();
      deletions.remove(keys.first);
    }
    await prefs.setString(_kDeletedTasks, jsonEncode(deletions));
  }

  static DateTime? _time(Object? value) => switch (value) {
    String text => DateTime.tryParse(text)?.toUtc(),
    int millis => DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
    _ => null,
  };

  static List<Task> _tasksFromBackup(Object? raw) {
    if (raw is! List) return <Task>[];
    final tasks = <Task>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      try {
        tasks.add(Task.fromJson(item));
      } catch (error) {
        debugLog('Skipping malformed backup task: $error');
      }
    }
    return tasks;
  }

  static Future<void> _applyProgress(
    SharedPreferences prefs,
    Map<String, dynamic> progress,
  ) async {
    final streakCount = progress['streakCount'];
    if (streakCount is int) await prefs.setInt(_kStreakCount, streakCount);
    final lastDate = progress['streakLastDate'];
    if (lastDate is String) await prefs.setString(_kStreakLastDate, lastDate);
    for (final entry in <String, String>{
      'weekHistory': _kWeekHistory,
      'customStreaks': _kCustomStreaks,
      'customHabits': _kCustomHabits,
      'dailyReport': _kDailyReportSettings,
    }.entries) {
      if (progress[entry.key] != null) {
        await prefs.setString(entry.value, jsonEncode(progress[entry.key]));
      }
    }
    final prayers = progress['prayersByDay'];
    if (prayers is Map) {
      for (final entry in prayers.entries) {
        await prefs.setString(
          '$_kPrayersPrefix${entry.key}',
          jsonEncode(entry.value),
        );
      }
    }
    await prefs.remove(_kNotes);
  }

  /// Reconciles local and remote changes, then uploads the merged snapshot.
  /// Local edits remain untouched when the network request fails.
  static Future<bool> synchronize({bool markLocalChanges = true}) async {
    try {
      final session = await AuthStore.loadSession();
      if (session.token == null) {
        lastError = 'Sign in to synchronize your data.';
        return false;
      }
      final prefs = await SharedPreferences.getInstance();
      final store = TaskStore();
      final localTasks = await store.load();
      final localMemories = await MemoryStore().load();
      final localProgress = _localProgress(prefs, localMemories);
      final localDeletions = _loadDeletions(prefs);
      final backup = await ApiClient.restoreBackup();
      final remoteProgress = Map<String, dynamic>.from(
        backup['progress'] as Map<String, dynamic>? ?? const {},
      );
      final remoteDeletions = <String, String>{
        for (final entry
            in (backup['deletedTasks'] as Map? ?? const {}).entries)
          '${entry.key}': '${entry.value}',
      };
      final merged = reconcileTasks(
        localTasks: localTasks,
        remoteTasks: _tasksFromBackup(backup['tasks']),
        localDeletions: localDeletions,
        remoteDeletions: remoteDeletions,
      );

      final now = DateTime.now().toUtc();
      final localProgressTime = markLocalChanges
          ? now
          : _time(prefs.getString(_kProgressUpdatedAt));
      final remoteProgressTime =
          _time(remoteProgress['progressUpdatedAt']) ??
          _time(backup['updatedAt']);
      final useRemoteProgress =
          !markLocalChanges &&
          remoteProgressTime != null &&
          (localProgressTime == null ||
              remoteProgressTime.isAfter(localProgressTime));
      final progress = useRemoteProgress ? remoteProgress : localProgress;

      final localMemoryTime =
          _time(localProgress['memoryUpdatedAt']) ?? localProgressTime;
      final remoteMemoryTime =
          _time(remoteProgress['memoryUpdatedAt']) ??
          (localMemories.isEmpty ? remoteProgressTime : null);
      final useRemoteMemory =
          remoteMemoryTime != null &&
          (localMemoryTime == null ||
              remoteMemoryTime.isAfter(localMemoryTime));
      final memories = useRemoteMemory
          ? (remoteProgress['memories'] as List? ?? const [])
                .whereType<String>()
                .toList()
          : localMemories;
      progress['memories'] = memories;
      progress['memoryUpdatedAt'] =
          (useRemoteMemory ? remoteMemoryTime : localMemoryTime ?? now)
              .toIso8601String();
      progress['progressUpdatedAt'] =
          (useRemoteProgress ? remoteProgressTime : localProgressTime ?? now)
              .toIso8601String();

      final response = await ApiClient.syncBackup(<String, dynamic>{
        'updatedAt': now.toIso8601String(),
        'tasks': merged.tasks.map((task) => task.toJson()).toList(),
        'deletedTasks': merged.deletedTasks,
        'progress': progress,
      });

      await store.save(merged.tasks);
      await MemoryStore().save(memories, markUpdated: false);
      await prefs.setString(
        MemoryStore.updatedAtKey,
        progress['memoryUpdatedAt'] as String,
      );
      await _applyProgress(prefs, progress);
      await prefs.setString(_kDeletedTasks, jsonEncode(merged.deletedTasks));
      final syncedAt = _time(response['updatedAt']) ?? now;
      await prefs.setString(_kUpdatedAt, syncedAt.toIso8601String());
      await prefs.setString(
        _kProgressUpdatedAt,
        progress['progressUpdatedAt'] as String,
      );
      lastSuccessfulSync = syncedAt;
      lastError = null;
      return true;
    } catch (error) {
      lastError = '$error';
      debugLog('Backup sync failed: $error');
      return false;
    }
  }

  static Future<bool> restoreIfLocalEmpty() async {
    if ((await TaskStore().load()).isNotEmpty) return false;
    return synchronize(markLocalChanges: false);
  }

  /// Deletes backup from MongoDB and clears all local tasks, archive,
  /// progress, habits, memories, chat sessions, and scheduled notifications.
  static Future<void> clearAllData() async {
    await ApiClient.clearBackup();

    await TaskStore().save(const []);
    await MemoryStore().clear();

    final prefs = await SharedPreferences.getInstance();
    final keysToRemove = <String>[
      _kStreakCount,
      _kStreakLastDate,
      _kWeekHistory,
      _kCustomStreaks,
      _kCustomHabits,
      _kNotes,
      _kChatSessions,
      _kUpdatedAt,
      _kProgressUpdatedAt,
      _kDeletedTasks,
      _kDailyReportSettings,
      MemoryStore.updatedAtKey,
      'milos.daily_report.imported',
      ...prefs.getKeys().where((k) => k.startsWith(_kPrayersPrefix)),
    ];
    for (final k in keysToRemove) {
      await prefs.remove(k);
    }

    try {
      await ReminderService.instance.refresh(const []);
    } catch (_) {}
  }
}
