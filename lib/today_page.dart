import 'dart:async';

import 'package:flutter/material.dart';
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
import 'update_service.dart';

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

  String get _todayLabel => longDateLabel(DateTime.now(), _arabic);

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
      pageBuilder: (_, _, _) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.celebration_rounded, color: _teal, size: 52),
            const SizedBox(height: 12),
            Text(
              _text('A fine day’s work!', 'يوم رائع الإنجاز!'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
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
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
          child: child,
        ),
      ),
    );
    unawaited(
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted && Navigator.of(context, rootNavigator: true).canPop()) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      }),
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
              backgroundColor: const Color(0xFFC36E36),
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
        accentColor = const Color(0xFFC36E36);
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
  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) {
      return _text('Good morning,', 'صباح الخير،');
    } else if (hour < 17) {
      return _text('Good afternoon,', 'مساء الخير،');
    } else if (hour < 21) {
      return _text('Good evening,', 'مساء النور،');
    } else {
      return _text('Good night,', 'تصبح على خير،');
    }
  }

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
    return Scaffold(
      floatingActionButton: _currentTab == 0
          ? FloatingActionButton.extended(
              heroTag: 'add_fab',
              onPressed: _addTask,
              backgroundColor: _teal,
              foregroundColor: Colors.white,
              elevation: 4,
              icon: const Icon(Icons.add_rounded),
              label: Text(
                _text('Add', 'إضافة'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            )
          : null,
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE9EFED))),
        ),
        child: NavigationBar(
          selectedIndex: _currentTab,
          onDestinationSelected: (index) {
            setState(() => _currentTab = index);
            if (index == 0) _loadTasks();
          },
          backgroundColor: Colors.white,
          indicatorColor: const Color(0xFFDDF2ED),
          destinations: [
            NavigationDestination(
              icon: const Icon(
                Icons.check_circle_outline_rounded,
                color: _muted,
              ),
              selectedIcon: const Icon(
                Icons.check_circle_rounded,
                color: _teal,
              ),
              label: _text('Tasks', 'المهام'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.self_improvement_rounded, color: _muted),
              selectedIcon: const Icon(
                Icons.self_improvement_rounded,
                color: _teal,
              ),
              label: _text('Habits', 'العادات'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.insights_rounded, color: _muted),
              selectedIcon: const Icon(Icons.insights_rounded, color: _teal),
              label: _text('Dashboard', 'التقدم'),
            ),
          ],
        ),
      ),
      body: _currentTab == 1
          ? HabitsPage(arabic: _arabic)
          : _currentTab == 2
          ? DashboardPageDeferred(
              arabic: _arabic,
              addTasksCallback: _addAiTasks,
            )
          : SafeArea(
              bottom: false,
              child: _buildTodayBody(
                pendingToday: pendingToday,
                focusTask: focusTask,
                tomorrowTask: tomorrowTask,
                progress: progress,
              ),
            ),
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
    // Pre-header widgets that scroll together with the task list.
    final headerWidgets = <Widget>[
      SizedBox(
        height: 174,
        width: double.infinity,
        child: ClipPath(
          clipper: _NotchClipper(),
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 25),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _todayLabel,
                          style: const TextStyle(
                            fontSize: 10,
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.w700,
                            color: _muted,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _greeting,
                          style: const TextStyle(fontSize: 15, color: _ink),
                        ),
                      ],
                    ),
                    const Spacer(),
                    // Archive button
                    IconButton(
                      tooltip: _text('Archive', 'الأرشيف'),
                      icon: const Icon(
                        Icons.inventory_2_outlined,
                        color: _muted,
                      ),
                      onPressed: _openArchive,
                    ),
                    IconButton(
                      icon: const Icon(Icons.settings_outlined, color: _muted),
                      onPressed: _openSettings,
                    ),
                    _MilosButton(onTap: _openMilos),
                  ],
                ),
                const Spacer(),
                Text(
                  _text('Today', 'اليوم'),
                  style: const TextStyle(
                    fontSize: 40,
                    height: 1,
                    letterSpacing: -1.6,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _text(
                    'A fresh page, at your own pace.',
                    'يوم جديد، على مهل.',
                  ),
                  style: const TextStyle(fontSize: 13, color: _muted),
                ),
                const SizedBox(height: 22),
              ],
            ),
          ),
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
                    child: Material(
                      color: const Color(0xFFFFF4EC),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        onTap: _openSettings,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFFE07A30)
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.system_update_rounded,
                                size: 18,
                                color: Color(0xFFC36E36),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _text(
                                    'MILOS v${_pendingUpdate!.version} is available → Settings',
                                    'يتوفر MILOS v${_pendingUpdate!.version} ← الإعدادات',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFC36E36),
                                  ),
                                ),
                              ),
                              GestureDetector(
                                onTap: () =>
                                    setState(() => _pendingUpdate = null),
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
                    ),
                  ),
                _NextUpCard(
                  task: focusTask,
                  habit: _nextHabit,
                  prayerCounts: _prayerCounts,
                  arabic: _arabic,
                  onTask: focusTask == null
                      ? null
                      : () => _showTaskDetails(focusTask),
                  onPrayer: _prayersDone == 5 ? null : _completeNextPrayer,
                  onHabit: _nextHabit == null ? null : _completeNextHabit,
                ),
                const SizedBox(height: 12),
                _ProgressPanel(
                  completed: _completed,
                  total: _todayTotal,
                  progress: progress,
                  arabic: _arabic,
                  streakCount: _streakCount,
                  weekDots: _weekDots,
                ),
                const SizedBox(height: 25),
                Row(
                  children: [
                    Text(
                      _text('Your tasks', 'مهامك'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.4,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8F5F2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _tasks.isEmpty
                            ? _text('Start fresh', 'ابدأ الآن')
                            : _text(
                                '$pendingToday left',
                                '$pendingToday متبقية',
                              ),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _teal,
                        ),
                      ),
                    ),
                    const Spacer(),
                    // "See archive" button
                    GestureDetector(
                      onTap: _openArchive,
                      child: Text(
                        _text('Archive', 'الأرشيف'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _muted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
              ],
            ),
          ),
        ),
      ),
    ];
    final footerWidgets = <Widget>[
      const SizedBox(height: 5),
      _EveningClose(
        arabic: _arabic,
        finished: _completed,
        failed: _tasks
            .where((task) => _isToday(task.remindAt) && task.failed)
            .length,
        tomorrowTitle: tomorrowTask?.title,
        onCoach: () => _openEveningCoach(tomorrowTask),
      ),
      const SizedBox(height: 5),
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
        child: Column(
          children: [
            ...headerWidgets,
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: _EmptyTasks(arabic: _arabic),
                ),
              ),
            ),
            ...footerWidgets,
          ],
        ),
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

class _NextUpCard extends StatelessWidget {
  const _NextUpCard({
    required this.task,
    required this.habit,
    required this.prayerCounts,
    required this.arabic,
    this.onTask,
    this.onPrayer,
    this.onHabit,
  });

  final Task? task;
  final HabitItem? habit;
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
      color: const Color(0xFFE8F5F2),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFD4EDE8)),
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
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              onTap: onTask,
              leading: const Icon(Icons.bolt_rounded, color: _teal),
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
              leading: const Icon(Icons.self_improvement_rounded, color: _teal),
              title: Text(_t('Prayers still at zero', 'صلوات لم تُسجل بعد')),
              subtitle: Text(
                pendingPrayers.isEmpty
                    ? _t('All five checked', 'تم تسجيل الصلوات الخمس')
                    : pendingPrayers.join(_t(', ', '، ')),
              ),
              trailing: Icon(
                pendingPrayers.isEmpty
                    ? Icons.check_rounded
                    : Icons.add_rounded,
                color: _teal,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              onTap: onHabit,
              leading: const Icon(Icons.eco_outlined, color: _teal),
              title: Text(_t('Next habit', 'العادة التالية')),
              subtitle: Text(
                habit == null
                    ? _t('Every habit is done today', 'كل العادات منجزة اليوم')
                    : arabic
                    ? habit!.titleAr
                    : habit!.titleEn,
              ),
              trailing: Icon(
                habit == null ? Icons.check_rounded : Icons.add_rounded,
                color: _teal,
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
    required this.progress,
    required this.arabic,
    required this.streakCount,
    required this.weekDots,
  });
  final int completed;
  final int total;
  final double progress;
  final bool arabic;
  final int streakCount;
  final List<bool> weekDots;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(17),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFE9EFED)),
    ),
    child: Column(
      children: [
        Row(
          children: [
            SizedBox(
              width: 54,
              height: 54,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 50,
                    height: 50,
                    child: CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 4,
                      backgroundColor: const Color(0xFFEAF1EF),
                      valueColor: const AlwaysStoppedAnimation<Color>(_teal),
                    ),
                  ),
                  Text(
                    '${(progress * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 15),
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
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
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
                    style: const TextStyle(fontSize: 11, color: _muted),
                  ),
                ],
              ),
            ),
            // Streak flame badge
            if (streakCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF4EC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.local_fire_department_rounded,
                      size: 16,
                      color: Color(0xFFE07A30),
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '$streakCount',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFE07A30),
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                width: 35,
                height: 35,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF7FC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.spa_outlined,
                  size: 18,
                  color: Color(0xFF65B8D8),
                ),
              ),
          ],
        ),
        // 7-day consistency dots (Mon–Sun)
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(7, (i) {
            const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
            const dayLabelsAr = ['ن', 'ث', 'ر', 'خ', 'ج', 'س', 'أ'];
            final filled = i < weekDots.length && weekDots[i];
            return Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled ? _teal : const Color(0xFFEAF1EF),
                  ),
                  child: filled
                      ? const Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: Colors.white,
                        )
                      : null,
                ),
                const SizedBox(height: 4),
                Text(
                  arabic ? dayLabelsAr[i] : dayLabels[i],
                  style: const TextStyle(
                    fontSize: 9,
                    color: _muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            );
          }),
        ),
      ],
    ),
  );
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks({required this.arabic});
  final bool arabic;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE9EFED)),
    ),
    child: Column(
      children: [
        const Icon(Icons.check_circle_outline_rounded, color: _teal, size: 28),
        const SizedBox(height: 8),
        Text(
          _localized(arabic, 'Your list is empty.', 'قائمتك فارغة.'),
          style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
        ),
        const SizedBox(height: 4),
        Text(
          _localized(
            arabic,
            'Tap New task to add your first one.',
            'اضغط على «مهمة جديدة» لإضافة أول مهمة.',
          ),
          style: const TextStyle(fontSize: 12, color: _muted),
        ),
      ],
    ),
  );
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE9EFED)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Evening close', 'ختام اليوم'),
            style: const TextStyle(fontWeight: FontWeight.w800, color: _ink),
          ),
          const SizedBox(height: 8),
          Text(t('Finished: $finished', 'أنجزت: $finished')),
          Text(t('Slipped: $failed', 'أخفقت: $failed')),
          Text(
            t(
              "Tomorrow's one thing: ${tomorrowTitle ?? 'Not chosen yet'}",
              'مهمة الغد: ${tomorrowTitle ?? 'لم أخترها بعد'}',
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onCoach,
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(t('Review with Milos', 'راجع اليوم مع ميلوس')),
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
          color: Color(0xFF75BDD8),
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

class _NotchClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height * .72);
    path.cubicTo(
      size.width * .83,
      size.height * .72,
      size.width * .79,
      size.height * .98,
      size.width * .5,
      size.height * .98,
    );
    path.cubicTo(
      size.width * .21,
      size.height * .98,
      size.width * .17,
      size.height * .72,
      0,
      size.height * .72,
    );
    return path..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _MilosButton extends StatelessWidget {
  const _MilosButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F5F2),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFCDE8E1)),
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
              color: _teal,
            ),
          ),
        ],
      ),
    ),
  );
}
