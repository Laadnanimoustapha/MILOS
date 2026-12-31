import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'add_task_sheet.dart';
import 'ai_chat_page.dart';
import 'app_language.dart';
import 'app_theme.dart';
import 'archive_page.dart';
import 'deferred_pages.dart';
import 'daily_report_service.dart';
import 'habit_store.dart';
import 'habits_page.dart';
import 'reminder_service.dart';
import 'streak_store.dart';
import 'sync_service.dart';
import 'task.dart';
import 'task_details_sheet.dart';
import 'task_list_widgets.dart';
import 'task_store.dart';
import 'ui_kit.dart';
import 'update_service.dart';
import 'home_widgets.dart';

const _teal = kTeal;
const _ink = kInk;
const _muted = kMuted;

String _localized(bool arabic, String english, String arabicText) =>
    localized(arabic, english, arabicText);

class TodayPage extends StatefulWidget {
  const TodayPage({
    super.key,
    required this.language,
    required this.onLanguageChanged,
    this.onLoggedOut,
  });
  final AppLanguage language;
  final ValueChanged<AppLanguage> onLanguageChanged;
  final VoidCallback? onLoggedOut;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> with WidgetsBindingObserver {
  final _store = TaskStore();
  final List<Task> _tasks = [];
  bool _loading = true;
  int _streakCount = 0;
  List<bool> _weekDots = List.filled(7, false);
  int _currentTab = 0;
  UpdateInfo? _pendingUpdate;
  Map<String, int> _prayerCounts = {};
  List<HabitItem> _habits = [];

  /// Guards the once-per-morning overdue dialog against a double run
  /// within the same resume (loadTasks + reloadFromStorage both call it).
  bool _overdueReviewRunning = false;

  bool get _arabic => widget.language == AppLanguage.arabic;
  String _text(String english, String arabic) =>
      _localized(_arabic, english, arabic);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadTasks();
    _loadStreak();
    // Re-register the foreground notification callback pointing at this state
    // so that action taps (Done / Wait / I started) while app is open
    // immediately reload the task list from storage.
    ReminderService.instance.initialize(
      onForegroundResponse: (_) => _reloadFromStorage(),
    );
    // Check for update once per day (non-blocking)
    _checkForUpdateOnce();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // When the app comes back to foreground (e.g. after the user tapped a
    // notification action while the app was in the background), reload tasks
    // from storage so the UI reflects changes made in the background isolate.
    if (state == AppLifecycleState.resumed) unawaited(_reloadFromStorage());
  }

  Future<void> _loadTasks() async {
    try {
      var fresh = await _store.load();
      final synced = await SyncService.synchronize(markLocalChanges: false);
      if (synced) {
        fresh = await _store.load();
        unawaited(_loadStreak());
      }
      unawaited(_refreshDailyReports());
      if (!mounted) return;
      setState(() {
        _tasks
          ..clear()
          ..addAll(fresh);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
    await _loadDailyData();
    await _maybeReviewOverdue();
    await _refreshReminders();
  }

  Future<void> _refreshDailyReports() async {
    final settings = await DailyReportService.loadSettings();
    await ReminderService.instance.scheduleDailyReport(
      settings['time'] as String,
      enabled: settings['enabled'] == true,
    );
    await DailyReportService.fetchAndInsertReports();
  }

  Future<void> _loadDailyData() async {
    try {
      await HabitStore.deleteLegacyNotes();
      final prayers = await HabitStore.loadPrayerCounts();
      final habits = await HabitStore.loadCustomHabits();
      if (mounted) {
        setState(() {
          _prayerCounts = prayers;
          _habits = habits;
        });
      }
    } catch (_) {}
    // Prayers and habits feed the widget bucket too.
    unawaited(HomeWidgets.refreshAll(arabic: _arabic));
  }

  Future<void> _completeNextPrayer() async {
    for (final prayer in HabitStore.prayerNames) {
      if ((_prayerCounts[prayer] ?? 0) == 0) {
        await HabitStore.incrementPrayer(prayer);
        SyncService.syncNow();
        await _loadDailyData();
        return;
      }
    }
  }

  Future<void> _completeNextHabit() async {
    for (final habit in _habits) {
      if (!habit.isDoneToday()) {
        await HabitStore.toggleHabitDone(habit.id);
        SyncService.syncNow();
        await _loadDailyData();
        return;
      }
    }
  }

  Future<void> _maybeReviewOverdue() async {
    // One dialog per resume; _loadTasks and _reloadFromStorage can both
    // reach this within the same lifecycle event.
    if (_overdueReviewRunning) return;
    _overdueReviewRunning = true;
    try {
      final now = DateTime.now();
      final today = DateUtils.dateOnly(now);
      final overdue = _tasks
          .where(
            (task) =>
                !task.done &&
                !task.failed &&
                DateUtils.dateOnly(task.remindAt).isBefore(today),
          )
          .toList();
      if (overdue.isEmpty || !mounted) return;
      final preferences = await SharedPreferences.getInstance();
      const key = 'milos.overdue.review_date';
      if (preferences.getString(key) == HabitStore.todayKey()) return;
      await preferences.setString(key, HabitStore.todayKey());
      if (!mounted) return;
      final move = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            _text('Yesterday needs a decision', 'قرر بشأن مهام الأمس'),
          ),
          content: Text(
            _text(
              '${overdue.length} overdue task${overdue.length == 1 ? '' : 's'}. Move everything to today or drop it?',
              'لديك ${overdue.length} مهمة متأخرة. هل تنقلها إلى اليوم أم تحذفها؟',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_text('Drop', 'حذف')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_text('Move all to today', 'نقل الكل إلى اليوم')),
            ),
          ],
        ),
      );
      if (move == true) {
        await _rolloverOverdue(overdue);
      } else if (move == false) {
        final ids = overdue.map((task) => task.id).toSet();
        for (final id in ids) {
          await SyncService.recordTaskDeletion(id);
        }
        setState(() => _tasks.removeWhere((task) => ids.contains(task.id)));
        await _saveTasks();
        for (final task in overdue) {
          try {
            await ReminderService.instance.cancel(task);
          } catch (_) {}
        }
      }
    } finally {
      _overdueReviewRunning = false;
    }
  }

  /// Reloads tasks from disk and refreshes the UI + reminder schedule.
  /// Called after any notification action fires while the app is in the foreground.
  Future<void> _reloadFromStorage() async {
    // Taps made on the home screen widget while MILOS was closed are queued
    // natively; apply them before the UI reloads so the screen reflects them.
    await HomeWidgets.drainActions(arabic: _arabic);
    try {
      final fresh = await _store.load();
      if (!mounted) return;
      setState(() {
        _tasks
          ..clear()
          ..addAll(fresh);
      });
      SyncService.syncNow();
    } catch (_) {}
    await _loadDailyData();
    await _maybeReviewOverdue();
    await _refreshReminders();
  }

  Future<void> _refreshReminders() async {
    try {
      await ReminderService.instance.refresh(_tasks);
    } catch (_) {}
  }

  Future<void> _loadStreak() async {
    final count = await StreakStore.loadStreak();
    final dots = await StreakStore.currentWeekDots();
    if (mounted) {
      setState(() {
        _streakCount = count;
        _weekDots = dots;
      });
    }
  }

  Future<void> _checkForUpdateOnce() async {
    try {
      final info = await UpdateService.checkOncePerDay();
      if (info != null && mounted) {
        setState(() => _pendingUpdate = info);
      }
    } catch (_) {
      // Update availability is never worth crashing the startup flow over.
    }
  }

  /// Called whenever a task is toggled done to potentially credit the streak.
  Future<void> _maybeUpdateStreak() async {
    final todayTasks = _tasks.where((t) => _isToday(t.remindAt)).toList();
    // Credit streak when all today's tasks are either done or failed (tried)
    if (todayTasks.isNotEmpty && todayTasks.every((t) => t.done || t.failed)) {
      final count = await StreakStore.creditToday();
      final dots = await StreakStore.currentWeekDots();
      if (mounted) {
        setState(() {
          _streakCount = count;
          _weekDots = dots;
        });
      }
      SyncService.syncNow();
    }
  }

  Future<void> _saveTasks() async {
    try {
      await _store.save(_tasks);
      SyncService.syncNow();
    } catch (_) {}
    // Keep the home screen widgets in step with what the UI just saved.
    unawaited(HomeWidgets.refreshAll(arabic: _arabic));
  }

  Future<void> _markFailed(Task task) async {
    final idx = _tasks.indexOf(task);
    if (idx == -1) return;
    setState(
      () => _tasks[idx] = task.copyWith(failed: true, inProgress: false),
    );
    await _saveTasks();
    try {
      await ReminderService.instance.cancel(task);
      await ReminderService.instance.refresh(_tasks);
    } catch (_) {}
    await _maybeUpdateStreak();
    if (!mounted) return;
    final retry = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _text(
            'Make the next attempt smaller?',
            'هل نجعل المحاولة التالية أصغر؟',
          ),
        ),
        content: Text(
          _text(
            'Add “10 min: ${task.title}” for tomorrow?',
            'هل تضيف «١٠ دقائق: ${task.title}» إلى الغد؟',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_text('Not now', 'ليس الآن')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_text('Add retry', 'إضافة محاولة')),
          ),
        ],
      ),
    );
    if (retry != true || !mounted) return;
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final at = DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 9);
    final retryTask = Task(
      id: await _store.allocateId(),
      title: _text('10 min: ${task.title}', '١٠ دقائق: ${task.title}'),
      remindAt: at,
      remindUntil: at,
      scheduleMode: TaskScheduleMode.fixed,
    );
    setState(() => _tasks.add(retryTask));
    await _saveTasks();
    await _refreshReminders();
  }

  bool _isToday(DateTime d) => isSameDate(d, DateTime.now());

  int get _todayTotal => _tasks.where((t) => _isToday(t.remindAt)).length;
  int get _completed =>
      _tasks.where((t) => _isToday(t.remindAt) && t.done).length;
  int get _prayersDone =>
      _prayerCounts.values.where((count) => count > 0).length;
  int get _habitsDone => _habits.where((habit) => habit.isDoneToday()).length;

  Task? get _focusTask {
    final pending =
        _tasks
            .where(
              (task) => _isToday(task.remindAt) && !task.done && !task.failed,
            )
            .toList()
          ..sort((a, b) => a.remindAt.compareTo(b.remindAt));
    return pending.isEmpty ? null : pending.first;
  }

  Task? get _tomorrowTask {
    final tomorrow = DateUtils.dateOnly(DateTime.now())
        .add(const Duration(days: 1));
    final pending =
        _tasks
            .where(
              (task) =>
                  !task.done &&
                  !task.failed &&
                  isSameDate(task.remindAt, tomorrow),
            )
            .toList()
          ..sort((a, b) => a.remindAt.compareTo(b.remindAt));
    return pending.isEmpty ? null : pending.first;
  }

  HabitItem? get _nextHabit {
    for (final habit in _habits) {
      if (!habit.isDoneToday()) return habit;
    }
    return null;
  }


  Future<void> _openArchive() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArchivePage(tasks: List.from(_tasks), arabic: _arabic),
      ),
    );
  }

  Future<void> _openMilos() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AiChatPage(arabic: _arabic, addTasksCallback: _addAiTasks),
      ),
    );
    await _reloadFromStorage();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LanguageSettingsPageDeferred(
          selected: widget.language,
          onSelected: (language) {
            widget.onLanguageChanged(language);
            Navigator.of(context).pop();
          },
          onDataCleared: () {
            if (!mounted) return;
            setState(() {
              _tasks.clear();
              _streakCount = 0;
              _weekDots = List.filled(7, false);
            });
          },
          onLoggedOut: widget.onLoggedOut,
        ),
      ),
    );
    await _reloadFromStorage();
  }

  Future<void> _addAiTasks(List<Task> drafts) async {
    var nextId = await _store.allocateId();
    final toAdd = drafts.map((d) => Task.fromDraft(d, nextId++)).toList();
    setState(() => _tasks.addAll(toAdd));
    await _saveTasks();
    try {
      if (await ReminderService.instance.requestPermission()) {
        await ReminderService.instance.refresh(_tasks);
      }
    } catch (_) {}
  }

  Future<void> _addTask() async {
    final draft = await showModalBottomSheet<Task>(
      barrierColor: Colors.black.withValues(alpha: 0.62),
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => AddTaskSheet(arabic: _arabic),
    );
    if (draft == null) return;

    final task = Task.fromDraft(draft, await _store.allocateId());
    setState(() => _tasks.add(task));
    await _saveTasks();
    try {
      if (await ReminderService.instance.requestPermission()) {
        await ReminderService.instance.refresh(_tasks);
      }
    } catch (_) {}
  }

  Future<void> _toggleTask(Task task, bool? value) async {
    final isDone = value ?? false;
    final before = List<Task>.of(_tasks);
    final updated = task.copyWith(
      done: isDone,
      failed: isDone ? false : task.failed,
      inProgress: isDone ? false : task.inProgress,
    );
    final taskIndex = _tasks.indexOf(task);
    if (taskIndex == -1) return;

    setState(() {
      _tasks[taskIndex] = updated;
      // If the task was just marked done and has repeat configured, spawn the next occurrence
      if (isDone && task.repeat != TaskRepeat.none) {
        final nextId = TaskStore.nextId(_tasks);
        _tasks.add(task.nextRecurrence(nextId));
      }
    });

    await _saveTasks();
    try {
      if (isDone) {
        await ReminderService.instance.cancel(task);
      }
      await ReminderService.instance.refresh(_tasks);
    } catch (_) {}
    if (isDone) {
      await _maybeUpdateStreak();
      if (ordinaryDayBecameComplete(before, _tasks, DateTime.now())) {
        _showDayCompleteCelebration();
      }
    }
  }

  void _showDayCompleteCelebration() {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _text('Day complete', 'اكتمل اليوم'),
      transitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (_, _, _) => _CelebrationAutoClose(
        child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.celebration_rounded, color: _teal, size: 52),
            const SizedBox(height: 12),
            Text(
              _text('A fine day’s work!', 'يوم رائع الإنجاز!'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              _text(
                'Every ordinary task for today is complete.',
                'كل مهام اليوم العادية مكتملة.',
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      ),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
          child: child,
        ),
      ),
    );
  }

  Future<void> _deleteTask(Task task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_text('Delete task?', 'حذف المهمة؟')),
        content: Text(
          _text(
            'Are you sure you want to delete "${task.title}"?',
            'هل أنت متأكد من حذف "${task.title}"؟',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_text('Cancel', 'إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: kOrange,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(_text('Delete', 'حذف')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await SyncService.recordTaskDeletion(task.id);
    setState(() => _tasks.remove(task));
    await _saveTasks();
    try {
      await ReminderService.instance.cancel(task);
      await ReminderService.instance.refresh(_tasks);
    } catch (_) {}
  }

  void _showTaskDetails(Task task) {
    showModalBottomSheet<void>(
      barrierColor: Colors.black.withValues(alpha: 0.62),
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TaskDetailsSheet(
        task: task,
        arabic: _arabic,
        onUpdate: (updated) {
          final idx = _tasks.indexWhere((t) => t.id == updated.id);
          if (idx != -1) {
            setState(() => _tasks[idx] = updated);
            _saveTasks();
            unawaited(_refreshReminders());
          }
        },
        onDelete: () {
          Navigator.pop(context);
          _deleteTask(task);
        },
        onMarkFailed: (!task.done && !task.failed)
            ? () {
                Navigator.pop(context);
                _markFailed(task);
              }
            : null,
      ),
    );
  }

  Future<void> _remindTomorrow(Task task) async {
    DateTime tomorrowAt(DateTime value) => DateTime(
      value.year,
      value.month,
      value.day + 1,
      value.hour,
      value.minute,
    );

    final idx = _tasks.indexOf(task);
    if (idx == -1) return;
    final updated = task.copyWith(
      remindAt: tomorrowAt(task.remindAt),
      remindUntil: tomorrowAt(task.remindUntil),
    );
    setState(() => _tasks[idx] = updated);
    await _saveTasks();
    try {
      await ReminderService.instance.refresh(_tasks);
    } catch (_) {}
  }

  /// Moves all overdue (not done or failed) tasks to today's equivalent time.
  Future<void> _rolloverOverdue(List<Task> overdueTasks) async {
    final now = DateTime.now();
    for (final task in overdueTasks) {
      if (task.done || task.failed) continue;
      final newAt = DateTime(
        now.year,
        now.month,
        now.day,
        task.remindAt.hour,
        task.remindAt.minute,
      );
      final duration = task.remindUntil.difference(task.remindAt);
      final newUntil = task.scheduleMode == TaskScheduleMode.fixed
          ? newAt
          : newAt.add(duration);
      final idx = _tasks.indexOf(task);
      if (idx != -1) {
        setState(
          () => _tasks[idx] = task.copyWith(
            remindAt: newAt,
            remindUntil: newUntil,
          ),
        );
      }
    }
    await _saveTasks();
    try {
      await ReminderService.instance.refresh(_tasks);
    } catch (_) {}
  }

  /// Flattened list of (header | task) rows for the virtualized list view.
  List<_ListRow> _buildGroupedRows() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));

    // Sort tasks chronologically by remindAt; exclude done tasks from main list.
    final sorted = List<Task>.from(_tasks.where((t) => !t.done && !t.failed))
      ..sort((a, b) => a.remindAt.compareTo(b.remindAt));

    // Find the "Focus Next": earliest pending today task.
    final focusNext = sorted.cast<Task?>().firstWhere(
      (t) => _isToday(t!.remindAt),
      orElse: () => null,
    );

    // Group tasks by day (year, month, day)
    final groups = <DateTime, List<Task>>{};
    for (final task in sorted) {
      final taskDate = DateTime(
        task.remindAt.year,
        task.remindAt.month,
        task.remindAt.day,
      );
      groups.putIfAbsent(taskDate, () => []).add(task);
    }

    final rows = <_ListRow>[];
    var isFirstSection = true;

    for (final entry in groups.entries) {
      final date = entry.key;
      final tasks = entry.value;
      final isOverdue = date.isBefore(today);

      String sectionTitle;
      Color? accentColor;
      if (isOverdue) {
        sectionTitle = _text('Overdue', 'متأخرة');
        accentColor = kOrange;
      } else if (isSameDate(date, today)) {
        sectionTitle = _text('Today', 'اليوم');
        accentColor = _teal;
      } else if (isSameDate(date, tomorrow)) {
        sectionTitle = _text('Tomorrow', 'غداً');
      } else {
        sectionTitle = shortDateLabel(date, _arabic);
      }

      rows.add(
        _ListRow.header(
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: DateSectionHeader(
                  title: sectionTitle,
                  count: tasks.length,
                  showDivider: !isFirstSection,
                  accentColor: accentColor,
                  // For overdue sections, offer a one-tap rollover to today.
                  onRollover: isOverdue ? () => _rolloverOverdue(tasks) : null,
                  rolloverLabel: _text('Move to Today', 'نقل إلى اليوم'),
                ),
              ),
            ),
          ),
        ),
      );
      isFirstSection = false;

      for (final task in tasks) {
        rows.add(
          _ListRow.task(
            TaskTile(
              task: task,
              arabic: _arabic,
              isFocusNext: task == focusNext,
              onTap: () => _showTaskDetails(task),
              onChanged: (value) => _toggleTask(task, value),
              onRemindTomorrow: () => _remindTomorrow(task),
              onDelete: () => _deleteTask(task),
              onMarkFailed: () => _markFailed(task),
            ),
          ),
        );
      }
    }

    return rows;
  }

  /// Returns a dynamic time-of-day greeting.
  /// First-run setup checklist shown instead of zero metrics.
  Widget _firstRunChecklist() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: const BoxDecoration(
      color: kInk,
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _text('GET STARTED', 'ابدأ هنا'),
          style: const TextStyle(
            fontSize: 11,
            letterSpacing: 1.6,
            fontWeight: FontWeight.w700,
            color: kTeal,
          ),
        ),
        const SizedBox(height: 14),
        _firstRunStep(
          '1',
          _text('Add your first task', 'أضف مهمتك الأولى'),
          _text('Add task', 'إضافة'),
          _addTask,
        ),
        const SizedBox(height: 10),
        _firstRunStep(
          '2',
          _text('Build a habit', 'ابنِ عادة'),
          _text('Open', 'فتح'),
          () => setState(() => _currentTab = 1),
        ),
        const SizedBox(height: 10),
        _firstRunStep(
          '3',
          _text('Check in this evening', 'راجع يومك هذا المساء'),
          null,
          null,
        ),
      ],
    ),
  );

  Widget _firstRunStep(
    String n,
    String text,
    String? cta,
    VoidCallback? onTap,
  ) => Row(
    children: [
      Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: kTeal,
          shape: BoxShape.circle,
        ),
        child: Text(
          n,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: kInk,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: kWhite,
          ),
        ),
      ),
      if (cta != null)
        TextButton(onPressed: onTap, child: Text(cta)),
    ],
  );

  /// Masthead stat row: big bold number, uppercase micro-label, hairline.
  Widget _mastheadStat(String value, String label, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 28,
            height: 1.05,
            letterSpacing: -1,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            letterSpacing: 1.4,
            fontWeight: FontWeight.w700,
            color: kMuted,
          ),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1, color: kBorder),
      ],
    ),
  );

  Future<void> _openEveningCoach(Task? tomorrowTask) async {
    final failed = _tasks
        .where((task) => _isToday(task.remindAt) && task.failed)
        .length;
    final tomorrow =
        tomorrowTask?.title ?? _text('Not chosen yet', 'لم أخترها بعد');
    final prompt = _arabic
        ? '''هذه خلاصة يومي:
- أنجزت $_completed مهمة، وأخفقت في $failed.
- الصلوات المسجلة: $_prayersDone من 5، والعادات المنجزة: $_habitsDone من ${_habits.length}.
- مهمة الغد الأهم: $tomorrow.
راجع يومي بصدق واقترح خطوة صغيرة واحدة للغد.'''
        : '''Here is my day in three lines:
- Finished: $_completed tasks. Slipped: $failed.
- Prayers: $_prayersDone of 5. Habits: $_habitsDone of ${_habits.length}.
- Tomorrow's one thing: $tomorrow.
Review the day honestly and suggest one small step for tomorrow.''';
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AiChatPage(
          arabic: _arabic,
          addTasksCallback: _addAiTasks,
          initialPrompt: prompt,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pendingToday = _tasks
        .where((t) => _isToday(t.remindAt) && !t.done && !t.failed)
        .length;
    final focusTask = _focusTask;
    final tomorrowTask = _tomorrowTask;
    final progress = _todayTotal == 0 ? 0.0 : _completed / _todayTotal;
    final scaffold = Scaffold(
      floatingActionButton: _currentTab == 0
          ? FloatingActionButton(
              heroTag: 'add_fab',
              onPressed: _addTask,
              child: const Icon(Icons.add_rounded),
            )
          : null,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Container(
            decoration: BoxDecoration(
              color: kWhite,
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(color: kBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: NavigationBar(
              backgroundColor: kWhite,
              indicatorColor: kTealSoft,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              height: 68,
              selectedIndex: _currentTab,
              onDestinationSelected: (index) {
                setState(() => _currentTab = index);
                if (index == 0) _loadTasks();
              },
              labelTextStyle: WidgetStateProperty.resolveWith(
                (states) => TextStyle(
                  fontSize: 11,
                  fontWeight: states.contains(WidgetState.selected)
                      ? FontWeight.w800
                      : FontWeight.w500,
                  color: states.contains(WidgetState.selected) ? kInk : _muted,
                ),
              ),
              destinations: [
                NavigationDestination(
                  icon: const Icon(
                    Icons.check_circle_outline_rounded,
                    color: _muted,
                  ),
                  selectedIcon: const Icon(
                    Icons.check_circle_rounded,
                    color: kTealInk,
                  ),
                  label: _text('Tasks', 'المهام'),
                ),
                NavigationDestination(
                  icon: const Icon(
                    Icons.self_improvement_rounded,
                    color: _muted,
                  ),
                  selectedIcon: const Icon(
                    Icons.self_improvement_rounded,
                    color: kTealInk,
                  ),
                  label: _text('Habits', 'العادات'),
                ),
                NavigationDestination(
                  icon: const Icon(Icons.insights_rounded, color: _muted),
                  selectedIcon: const Icon(
                    Icons.insights_rounded,
                    color: kTealInk,
                  ),
                  label: _text('Dashboard', 'التقدم'),
                ),
              ],
            ),
          ),
        ),
      ),
      body: _currentTab == 1
          ? HabitsPage(arabic: _arabic)
          : _currentTab == 2
          ? DashboardPageDeferred(
              arabic: _arabic,
              addTasksCallback: _addAiTasks,
            )
          : Column(
              children: [
                // Ink strip keeps the dark band behind the system status bar
                // while the scrolling header passes beneath it.
                Container(
                  height: MediaQuery.of(context).padding.top,
                  color: kPaper,
                ),
                Expanded(
                  child: _buildTodayBody(
                    pendingToday: pendingToday,
                    focusTask: focusTask,
                    tomorrowTask: tomorrowTask,
                    progress: progress,
                  ),
                ),
              ],
            ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _currentTab == 0
          ? const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              statusBarBrightness: Brightness.light,
            )
          : const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              statusBarBrightness: Brightness.light,
            ),
      child: scaffold,
    );
  }

  Widget _buildTodayBody({
    required int pendingToday,
    required Task? focusTask,
    required Task? tomorrowTask,
    required double progress,
  }) {
    final taskRows = _buildGroupedRows();
    final hasTasks = _tasks.where((t) => !t.done && !t.failed).isNotEmpty;
    final firstRun =
        _tasks.isEmpty &&
        _habits.isEmpty &&
        _prayerCounts.values.every((v) => v == 0);
    // Pre-header widgets that scroll together with the task list.
    final headerWidgets = <Widget>[
      Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          color: kPaper,
          border: Border(bottom: BorderSide(color: kBorder)),
        ),
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            const Positioned.fill(
              child: CustomPaint(painter: _TodayHeaderShapes()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(25, 18, 25, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        shortDateLabel(DateTime.now(), _arabic).toUpperCase(),
                        style: AppText.overline.copyWith(color: kInk),
                      ),
                      const Spacer(),
                      _HeaderIcon(
                        tooltip: _text('Settings', 'الإعدادات'),
                        icon: Icons.settings_outlined,
                        onTap: _openSettings,
                      ),
                      const SizedBox(width: 6),
                      _MilosButton(onTap: _openMilos),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _text('Today', 'اليوم'),
                    style: AppText.display.copyWith(fontSize: 54),
                  ),
                  const SizedBox(height: 10),
                  Text.rich(
                    TextSpan(
                      text: _text(
                        'A small step forward is still a ',
                        'ما زالت الخطوة الصغيرة ',
                      ),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: kInk,
                        height: 1.4,
                      ),
                      children: [
                        TextSpan(
                          text: _text('good day.', 'يومًا جيدًا.'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: kTealInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 26),
                  if (firstRun)
                    _firstRunChecklist()
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _HeaderRing(progress: progress, arabic: _arabic),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _mastheadStat(
                                '$_todayTotal',
                                _text('TOTAL TASKS', 'المهام الكلية'),
                                kInk,
                              ),
                              _mastheadStat(
                                '$_completed',
                                _text('COMPLETED', 'منجزة'),
                                kTeal,
                              ),
                              _mastheadStat(
                                '$pendingToday',
                                _text('IN PROGRESS', 'قيد التنفيذ'),
                                kAmber,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 3, 22, 0),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_pendingUpdate != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: AppCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      color: kAmberSoft,
                      borderColor: const Color(0xFFF2D3BC),
                      radius: AppRadius.md,
                      child: Row(
                        children: [
                          const Icon(
                            Icons.system_update_rounded,
                            size: 18,
                            color: kOrange,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _text(
                                'Milos v${_pendingUpdate!.version} is available → Settings',
                                'يتوفر Milos v${_pendingUpdate!.version} ← الإعدادات',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: kOrange,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => setState(() => _pendingUpdate = null),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: _muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!firstRun)
                  _NextUpCard(
                    task: focusTask,
                    habit: _nextHabit,
                    prayerCounts: _prayerCounts,
                    arabic: _arabic,
                    hasHabits: _habits.isNotEmpty,
                    onTask: focusTask == null
                        ? null
                        : () => _showTaskDetails(focusTask),
                    onPrayer: _prayersDone == 5 ? null : _completeNextPrayer,
                    onHabit: _nextHabit == null ? null : _completeNextHabit,
                  ),
                const SizedBox(height: 22),
                _HomeTasksHeader(
                  pendingToday: pendingToday,
                  arabic: _arabic,
                  onArchive: _openArchive,
                ),
                const SizedBox(height: 13),
              ],
            ),
          ),
        ),
      ),
    ];
    final footerWidgets = <Widget>[
      if (!firstRun) ...[
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _ProgressPanel(
                completed: _completed,
                total: _todayTotal,
                arabic: _arabic,
                streakCount: _streakCount,
                weekDots: _weekDots,
              ),
            ),
          ),
        ),
      ],
      if (_tasks.isNotEmpty) ...[
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _EveningClose(
                arabic: _arabic,
                finished: _completed,
                failed: _tasks
                    .where((task) => _isToday(task.remindAt) && task.failed)
                    .length,
                tomorrowTitle: tomorrowTask?.title,
                onCoach: () => _openEveningCoach(tomorrowTask),
              ),
            ),
          ),
        ),
      ],
      const SizedBox(height: 18),
      _GentleNote(arabic: _arabic),
      const SizedBox(height: 110),
    ];

    if (_loading) {
      return SingleChildScrollView(
        child: Column(children: [...headerWidgets, ...footerWidgets]),
      );
    }
    if (!hasTasks) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 0),
        child: Column(children: [...headerWidgets, ...footerWidgets]),
      );
    }

    // Virtualized list: header cards above, task rows in the middle,
    // footer cards below. Only visible tiles are built.
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: headerWidgets.length + taskRows.length + footerWidgets.length,
      itemBuilder: (context, index) {
        if (index < headerWidgets.length) return headerWidgets[index];
        final contentIndex = index - headerWidgets.length;
        if (contentIndex < taskRows.length) {
          final row = taskRows[contentIndex];
          if (row.isHeader) return row.header!;
          return Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: row.tile,
              ),
            ),
          );
        }
        return footerWidgets[contentIndex - taskRows.length];
      },
    );
  }
}

class _ListRow {
  const _ListRow.header(this.header) : isHeader = true, tile = null;
  const _ListRow.task(this.tile) : isHeader = false, header = null;

  final bool isHeader;
  final Widget? header;
  final TaskTile? tile;
}

class _HomeTasksHeader extends StatelessWidget {
  const _HomeTasksHeader({
    required this.pendingToday,
    required this.arabic,
    required this.onArchive,
  });

  final int pendingToday;
  final bool arabic;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Container(
        width: 4,
        height: 26,
        decoration: const BoxDecoration(
          color: kTeal,
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          _localized(arabic, 'YOUR TASKS', 'مهامك').toUpperCase(),
          style: AppText.overline.copyWith(color: _ink, fontSize: 12),
        ),
      ),
      if (pendingToday > 0) ...[
        AppPill(
          child: Text(
            _localized(
              arabic,
              '$pendingToday left',
              '$pendingToday متبقية',
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
      TextButton(
        onPressed: onArchive,
        style: TextButton.styleFrom(
          foregroundColor: _muted,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        child: Text(_localized(arabic, 'Archive', 'الأرشيف')),
      ),
    ],
  );
}

class _NextUpCard extends StatelessWidget {
  const _NextUpCard({
    required this.task,
    required this.habit,
    required this.prayerCounts,
    required this.arabic,
    required this.hasHabits,
    this.onTask,
    this.onPrayer,
    this.onHabit,
  });

  final Task? task;
  final HabitItem? habit;
  final bool hasHabits;
  final Map<String, int> prayerCounts;
  final bool arabic;
  final VoidCallback? onTask;
  final VoidCallback? onPrayer;
  final VoidCallback? onHabit;

  String _t(String en, String ar) => _localized(arabic, en, ar);

  @override
  Widget build(BuildContext context) {
    final pendingPrayers = [
      for (var i = 0; i < HabitStore.prayerNames.length; i++)
        if ((prayerCounts[HabitStore.prayerNames[i]] ?? 0) == 0)
          arabic ? HabitStore.prayerNamesAr[i] : HabitStore.prayerNames[i],
    ];
    return Material(
      color: kPaper,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: kBorder),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _t('NEXT UP', 'الخطوة التالية'),
              style: const TextStyle(
                color: _teal,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.6,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              onTap: onTask,
              leading: const Icon(Icons.bolt_rounded, color: kTeal),
              titleTextStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: kInk,
              ),
              subtitleTextStyle: const TextStyle(
                fontSize: 12,
                color: kMuted,
              ),
              title: Text(_t('Focus task', 'مهمة التركيز')),
              subtitle: Text(
                task?.title ??
                    _t(
                      'Nothing waiting. Add what matters.',
                      'لا شيء في الانتظار. أضف ما يهمك.',
                    ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              onTap: onPrayer,
              leading: const Icon(
                Icons.self_improvement_rounded,
                color: kTeal,
              ),
              titleTextStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: kInk,
              ),
              subtitleTextStyle: const TextStyle(
                fontSize: 12,
                color: kMuted,
              ),
              title: Text(
                _t(
                  'Prayers — ${5 - pendingPrayers.length}/5 today',
                  'الصلوات — ${5 - pendingPrayers.length}/5 اليوم',
                ),
              ),
              subtitle: Text(
                pendingPrayers.isEmpty
                    ? _t('All five checked', 'تم تسجيل الصلوات الخمس')
                    : pendingPrayers.join(_t(', ', '، ')),
              ),
              trailing: Icon(
                pendingPrayers.isEmpty
                    ? Icons.check_rounded
                    : Icons.add_rounded,
                color: kTeal,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              onTap: onHabit,
              leading: const Icon(Icons.eco_outlined, color: kTeal),
              titleTextStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: kInk,
              ),
              subtitleTextStyle: const TextStyle(
                fontSize: 12,
                color: kMuted,
              ),
              title: Text(_t('Next habit', 'العادة التالية')),
              subtitle: Text(
                habit == null
                    ? (hasHabits
                          ? _t(
                              'Every habit is done today',
                              'كل العادات منجزة اليوم',
                            )
                          : _t(
                              'No habits yet — add your first',
                              'لا توجد عادات بعد — أضف أول عادة',
                            ))
                    : arabic
                    ? habit!.titleAr
                    : habit!.titleEn,
              ),
              trailing: Icon(
                habit == null ? Icons.check_rounded : Icons.add_rounded,
                color: kTeal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProgressPanel extends StatelessWidget {
  const _ProgressPanel({
    required this.completed,
    required this.total,
    required this.arabic,
    required this.streakCount,
    required this.weekDots,
  });
  final int completed;
  final int total;
  final bool arabic;
  final int streakCount;
  final List<bool> weekDots;

  @override
  Widget build(BuildContext context) {
    final weekProgress = weekDots.isEmpty
        ? 0.0
        : weekDots.where((done) => done).length / 7;
    final todayIndex = DateTime.now().weekday - 1;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: kTealSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.insights_rounded,
                  color: kTealInk,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      total == 0
                          ? _localized(
                              arabic,
                              'Nothing added yet',
                              'لا يوجد شيء مضاف بعد',
                            )
                          : _localized(
                              arabic,
                              '$completed of $total done today',
                              'تم إنجاز $completed من أصل $total اليوم',
                            ),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      total == 0
                          ? _localized(
                              arabic,
                              'Add something to start your progress.',
                              'أضف شيئاً لبدء التقدم.',
                            )
                          : _localized(
                              arabic,
                              'Only tasks count here. Habits and prayers have separate progress.',
                              'تُحتسب المهام فقط هنا. للعادات والصلوات تقدم منفصل.',
                            ),
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        color: _muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (streakCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: kAmberSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.local_fire_department_rounded,
                        size: 16,
                        color: kOrange,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$streakCount',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: kOrange,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(7, (i) {
              const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
              const dayLabelsAr = ['ن', 'ث', 'ر', 'خ', 'ج', 'س', 'أ'];
              final filled = i < weekDots.length && weekDots[i];
              final isToday = i == todayIndex;
              return Column(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled
                          ? kTeal
                          : isToday
                          ? kTealSoft
                          : kPaper,
                      border: Border.all(
                        color: filled
                            ? kTeal
                            : isToday
                            ? kTealInk
                            : kBorder,
                        width: isToday && !filled ? 1.5 : 1,
                      ),
                    ),
                    child: filled
                        ? const Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: kInk,
                          )
                        : isToday
                        ? Center(
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: kTealInk,
                                shape: BoxShape.circle,
                              ),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    arabic ? dayLabelsAr[i] : dayLabels[i],
                    style: TextStyle(
                      fontSize: 10,
                      color: filled ? kTealInk : _muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              );
            }),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Text(
                _localized(arabic, 'THIS WEEK', 'هذا الأسبوع'),
                style: AppText.label.copyWith(color: _muted),
              ),
              const Spacer(),
              Text(
                '${(weekProgress * 100).round()}%',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: kTealInk,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: weekProgress,
              minHeight: 8,
              backgroundColor: kInk.withValues(alpha: 0.10),
              valueColor: const AlwaysStoppedAnimation<Color>(kTeal),
            ),
          ),
        ],
      ),
    );
  }
}

class _EveningClose extends StatelessWidget {
  const _EveningClose({
    required this.arabic,
    required this.finished,
    required this.failed,
    required this.tomorrowTitle,
    required this.onCoach,
  });

  final bool arabic;
  final int finished;
  final int failed;
  final String? tomorrowTitle;
  final VoidCallback onCoach;

  @override
  Widget build(BuildContext context) {
    String t(String en, String ar) => _localized(arabic, en, ar);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: kInk,
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: kOnInkSoft,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: kTeal,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t('Evening close', 'ختام اليوم'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    color: kWhite,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: kTealDeep,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  t('REFLECT', 'تأمل'),
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: kTeal,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: Text(
                  t('Finished: $finished', 'أنجزت: $finished'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: kTeal,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t('Slipped: $failed', 'أخفقت: $failed'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: kAmber,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kCard,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Text(
              t(
                "Tomorrow's one thing: ${tomorrowTitle ?? 'Not chosen yet'}",
                'مهمة الغد: ${tomorrowTitle ?? 'لم أخترها بعد'}',
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                color: kWhite,
              ),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              onPressed: onCoach,
              style: FilledButton.styleFrom(
                backgroundColor: kTeal,
                foregroundColor: kInk,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(t('Analyze with Milos', 'حلل يومك مع ميلوس')),
            ),
          ),
        ],
      ),
    );
  }
}

class _GentleNote extends StatelessWidget {
  const _GentleNote({required this.arabic});
  final bool arabic;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(
          Icons.wb_twilight_rounded,
          size: 14,
          color: kSky,
        ),
        const SizedBox(width: 7),
        Text(
          _localized(
            arabic,
            'Leave a little room for the unexpected.',
            'اترك مساحة صغيرة لما هو غير متوقع.',
          ),
          style: const TextStyle(fontSize: 11, color: _muted),
        ),
      ],
    ),
  );
}

/// Masthead progress ring — thick teal arc on an ink track with a bold
/// percentage and micro-label, per design/direction2-c.jpg.
class _HeaderRing extends StatelessWidget {
  const _HeaderRing({required this.progress, required this.arabic});
  final double progress;
  final bool arabic;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 108,
    height: 108,
    child: Stack(
      alignment: Alignment.center,
      children: [
        SizedBox(
          width: 108,
          height: 108,
          child: CircularProgressIndicator(
            value: progress,
            strokeWidth: 9,
            backgroundColor: kBorder,
            valueColor: const AlwaysStoppedAnimation<Color>(kTeal),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${(progress * 100).round()}%',
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
                color: kInk,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              arabic ? 'التقدم' : 'PROGRESS',
              style: const TextStyle(
                fontSize: 9,
                letterSpacing: 1.4,
                fontWeight: FontWeight.w700,
                color: kMuted,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _TodayHeaderShapes extends CustomPainter {
  const _TodayHeaderShapes();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final circleDiameter = w * 0.46;
    canvas.drawOval(
      Rect.fromLTWH(w * 0.69, -w * 0.08, circleDiameter, circleDiameter),
      Paint()..color = kTeal,
    );

    final rightTriangle = Path()
      ..moveTo(w * 0.67, w * 0.13)
      ..lineTo(w * 0.86, w * 0.235)
      ..lineTo(w * 0.67, w * 0.34)
      ..close();
    canvas.drawPath(rightTriangle, Paint()..color = kAmber);

    canvas.drawRect(
      Rect.fromLTWH(w * 0.855, w * 0.37, w * 0.145, h - w * 0.37),
      Paint()..color = kInk,
    );

    final leftTriangle = Path()
      ..moveTo(w * 0.70, w * 0.485)
      ..lineTo(w * 0.855, w * 0.37)
      ..lineTo(w * 0.855, w * 0.60)
      ..close();
    canvas.drawPath(leftTriangle, Paint()..color = kAmber);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Round, quiet icon button used in the Today header.
class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: kWhite,
          shape: BoxShape.circle,
          border: Border.fromBorderSide(BorderSide(color: kBorder)),
        ),
        child: Icon(icon, size: 18, color: kMuted),
      ),
    ),
  );
}

class _MilosButton extends StatelessWidget {
  const _MilosButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        border: Border.all(color: kBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipOval(
            child: Image.asset(
              'assets/images/milos_logo.webp',
              width: 20,
              height: 20,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 6),
          const Text(
            'Milos',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: kInk,
            ),
          ),
        ],
      ),
    ),
  );
}


/// Closes the day-complete celebration on its own — never pops another route.
class _CelebrationAutoClose extends StatefulWidget {
  const _CelebrationAutoClose({required this.child});
  final Widget child;

  @override
  State<_CelebrationAutoClose> createState() => _CelebrationAutoCloseState();
}

class _CelebrationAutoCloseState extends State<_CelebrationAutoClose> {
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
