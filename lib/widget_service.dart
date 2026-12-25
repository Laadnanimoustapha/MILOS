import 'package:home_widget/home_widget.dart';

import 'dev_log.dart';
import 'habit_store.dart';
import 'streak_store.dart';
import 'task.dart';
import 'task_store.dart';

/// Feeds the native Android home screen widgets (see
/// `android/app/src/main/kotlin/com/example/milos/widgets/`).
///
/// The native providers only READ a flat data bucket, so every value is pushed
/// here as a plain string/int. Nothing in the native layer touches
/// [TaskStore] or [HabitStore] — that keeps the widget code free of business
/// logic and immune to Dart-side refactors.
///
/// Field names must match the Kotlin providers exactly.
class WidgetService {
  WidgetService._();

  // ── Provider class names, as registered in AndroidManifest.xml ────────────
  static const _taskList = 'TaskListWidget';
  static const _prayers = 'PrayersWidget';
  static const _streak = 'StreakWidget';
  static const _progress = 'ProgressWidget';
  static const _focus = 'FocusWidget';

  /// Delimiter used by the Kotlin row/action parser (`MilosWidgetActionReceiver`).
  static const _sep = '§';

  /// Widgets can be switched off without uninstalling (Settings toggle later).
  static bool enabled = true;

  /// Pushes current data to every widget and asks Android to redraw them.
  ///
  /// Never throws: a widget failure must not break the app screen that called
  /// this, so everything is caught and logged.
  static Future<void> refreshAll() async {
    if (!enabled) return;
    try {
      await Future.wait([
        _pushTasks(),
        _pushPrayers(),
        _pushStreak(),
        _pushProgress(),
        _pushFocus(),
      ]);
    } catch (e) {
      debugLog('Widget refresh skipped: $e');
    }
  }

  // ── Tasks ─────────────────────────────────────────────────────────────────
  static Future<void> _pushTasks() async {
    final tasks = await TaskStore().load();
    final now = DateTime.now();
    final today = tasks.where((t) => _isToday(t.remindAt, now)).toList();

    // Unfinished first, then by soonest — the widget should show what matters.
    today.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      return a.remindAt.compareTo(b.remindAt);
    });

    final done = today.where((t) => t.done).length;
    final label = today.isEmpty
        ? 'NOTHING ADDED YET'
        : 'TODAY · ${today.length} ${today.length == 1 ? 'TASK' : 'TASKS'}';

    // Only the first MAX rows are rendered natively; sending more is harmless
    // but wasteful, so cap it here too.
    final rows = today
        .take(3)
        .map((t) {
          final parts = [
            t.done ? '1' : '0',
            _sanitize(t.title),
            _timeWindow(t),
            '${t.id}',
          ];
          return parts.join(_sep);
        })
        .join('|');

    await HomeWidget.saveWidgetData<String>('tasks_label', label);
    await HomeWidget.saveWidgetData<String>('tasks_rows', rows);
    await HomeWidget.saveWidgetData<int>('tasks_total', today.length);
    await HomeWidget.saveWidgetData<int>('tasks_done', done);
    await HomeWidget.updateWidget(name: _taskList);
  }

  // ── Prayers ───────────────────────────────────────────────────────────────
  static Future<void> _pushPrayers() async {
    final counts = await HabitStore.loadPrayerCounts();
    final pending = <String>[
      for (final name in HabitStore.prayerNames)
        if ((counts[name] ?? 0) == 0) name,
    ];

    await HomeWidget.saveWidgetData<String>(
      'prayers_counts',
      HabitStore.prayerNames.map((n) => '${counts[n] ?? 0}').join(','),
    );
    await HomeWidget.saveWidgetData<String>(
      'prayers_note',
      pending.isEmpty ? 'All five checked' : pending.join(', '),
    );
    await HomeWidget.updateWidget(name: _prayers);
  }

  /// Called by a widget tap. [index] is the prayer position, 0..4.
  static Future<void> incrementPrayer(int index) async {
    if (index < 0 || index >= HabitStore.prayerNames.length) return;
    await HabitStore.incrementPrayer(HabitStore.prayerNames[index]);
    await _pushPrayers();
  }

  // ── Streak ────────────────────────────────────────────────────────────────
  static Future<void> _pushStreak() async {
    final count = await StreakStore.loadStreak();
    final dots = await StreakStore.currentWeekDots();

    await HomeWidget.saveWidgetData<int>('streak_count', count);
    await HomeWidget.saveWidgetData<String>(
      'streak_days',
      dots.map((d) => d ? '1' : '0').join(','),
    );
    // DateTime.weekday is 1=Mon..7=Sun; the widgets want a 0-based index.
    await HomeWidget.saveWidgetData<int>(
      'streak_today',
      DateTime.now().weekday - 1,
    );
    await HomeWidget.updateWidget(name: _streak);
  }

  // ── Progress ──────────────────────────────────────────────────────────────
  static Future<void> _pushProgress() async {
    final tasks = await TaskStore().load();
    final now = DateTime.now();
    final today = tasks.where((t) => _isToday(t.remindAt, now)).toList();
    final done = today.where((t) => t.done).length;
    final pct = today.isEmpty ? 0 : ((done / today.length) * 100).round();

    final streak = await StreakStore.loadStreak();
    final dots = await StreakStore.currentWeekDots();

    await HomeWidget.saveWidgetData<int>('progress_pct', pct);
    await HomeWidget.saveWidgetData<int>('progress_done', done);
    await HomeWidget.saveWidgetData<int>('progress_total', today.length);
    await HomeWidget.saveWidgetData<int>('progress_streak', streak);
    await HomeWidget.saveWidgetData<String>(
      'progress_note',
      today.isEmpty
          ? 'Add something to start your progress.'
          : 'Only tasks count here.',
    );
    await HomeWidget.saveWidgetData<String>(
      'progress_days',
      dots.map((d) => d ? '1' : '0').join(','),
    );
    await HomeWidget.saveWidgetData<int>('progress_today', now.weekday - 1);
    await HomeWidget.updateWidget(name: _progress);
  }

  // ── Focus task ────────────────────────────────────────────────────────────
  static Future<void> _pushFocus() async {
    final tasks = await TaskStore().load();
    final now = DateTime.now();
    final open =
        tasks
            .where((t) => !t.done && !t.failed && _isToday(t.remindAt, now))
            .toList()
          ..sort(
            (a, b) =>
                _importanceRank(b.importance)
                    .compareTo(_importanceRank(a.importance)),
          );

    final focus = open.isEmpty ? null : open.first;

    await HomeWidget.saveWidgetData<String>('focus_title', focus?.title ?? '');
    await HomeWidget.saveWidgetData<String>(
      'focus_window',
      focus == null ? '' : _timeWindow(focus),
    );
    await HomeWidget.saveWidgetData<String>(
      'focus_meta',
      focus == null ? '' : _meta(focus),
    );
    await HomeWidget.saveWidgetData<String>(
      'focus_id',
      focus == null ? '' : '${focus.id}',
    );
    await HomeWidget.updateWidget(name: _focus);
  }

  // ── Widget taps queued while the app was closed ───────────────────────────
  /// Applies any actions the native receiver queued (DONE taps, prayer taps)
  /// and clears the queue. Call on app resume.
  static Future<void> drainPendingActions() async {
    if (!enabled) return;
    try {
      final raw =
          await HomeWidget.getWidgetData<String>('pending_actions') ?? '';
      if (raw.trim().isEmpty) return;

      await HomeWidget.saveWidgetData<String>('pending_actions', '');

      for (final entry in raw.split(';')) {
        final parts = entry.split(_sep);
        final action = parts.first;
        final arg = parts.length > 1 ? parts[1] : '';
        switch (action) {
          case 'completeTask':
            await _completeTaskById(arg);
          case 'incrementPrayer':
            await incrementPrayer(int.tryParse(arg) ?? -1);
        }
      }
    } catch (e) {
      debugLog('Widget action drain skipped: $e');
    }
  }

  /// Marks the task with [id] done. Shared by widget taps and the task list.
  static Future<void> _completeTaskById(String id) async {
    final taskId = int.tryParse(id);
    if (taskId == null) return;
    final store = TaskStore();
    final tasks = await store.load();
    final index = tasks.indexWhere((t) => t.id == taskId);
    if (index < 0) return;
    final task = tasks[index];
    if (task.done) return;

    tasks[index] = task.copyWith(done: true, updatedAt: DateTime.now());
    await store.save(tasks);
    await StreakStore.creditToday();
    await refreshAll();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────
  static bool _isToday(DateTime value, DateTime now) =>
      value.year == now.year &&
      value.month == now.month &&
      value.day == now.day;

  static int _importanceRank(TaskImportance importance) => switch (importance) {
    TaskImportance.superNecessary => 2,
    TaskImportance.necessary => 1,
    TaskImportance.normal => 0,
  };

  static String _importanceLabel(TaskImportance importance) =>
      switch (importance) {
        TaskImportance.normal => 'NORMAL',
        TaskImportance.necessary => 'IMPORTANT',
        TaskImportance.superNecessary => 'HIGH',
      };

  /// "9:00" for fixed, "9:00 — 10:30" for a range.
  static String _timeWindow(Task task) {
    String hm(DateTime d) {
      final h = d.hour.toString().padLeft(2, '0');
      final m = d.minute.toString().padLeft(2, '0');
      return '$h:$m';
    }

    if (task.scheduleMode == TaskScheduleMode.fixed) return hm(task.remindAt);
    return '${hm(task.remindAt)} — ${hm(task.remindUntil)}';
  }

  static String _meta(Task task) =>
      _importanceLabel(task.importance) +
      (task.repeat == TaskRepeat.none ? '' : ' · repeating');

  /// Strips the separators and pipes the native parser splits on, so a title
  /// containing "|" cannot corrupt the row encoding.
  static String _sanitize(String value) => value
      .replaceAll(_sep, '')
      .replaceAll('|', '/')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
