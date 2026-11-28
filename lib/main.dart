import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'add_skill_sheet.dart';
import 'ai_chat_page.dart';
import 'app_language.dart';
import 'archive_page.dart';
import 'auth_service.dart';
import 'dashboard_page.dart';
import 'habits_page.dart';
import 'habit_store.dart';
import 'login_page.dart';
import 'reminder_service.dart';
import 'streak_store.dart';
import 'sync_service.dart';
import 'task.dart';
import 'task_store.dart';
import 'update_service.dart';

const _teal = Color(0xFF4CAF9E);
const _ink = Color(0xFF253533);
const _muted = Color(0xFF82908D);
const _paper = Color(0xFFF5F8F7);
String _localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

String _dateLabel(BuildContext context, DateTime date, bool arabic) {
  if (!arabic) return MaterialLocalizations.of(context).formatMediumDate(date);
  const months = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'ماي',
    'يونيو',
    'يوليو',
    'غشت',
    'شتنبر',
    'أكتوبر',
    'نونبر',
    'دجنبر',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

const _importanceLabels = {
  TaskImportance.normal: 'NORMAL',
  TaskImportance.necessary: 'NECESSARY',
  TaskImportance.superNecessary: 'SUPER NECESSARY',
};
const _importanceColors = {
  TaskImportance.normal: _teal,
  TaskImportance.necessary: Color(0xFF3988A0),
  TaskImportance.superNecessary: Color(0xFFC36E36),
};
const _superReminderIntervals = [5, 10, 15, 30, 60];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    // The foreground response callback is a no-op here: the actual task
    // mutation (mark done / snooze) runs inside ReminderService._handleResponse.
    // TodayPage refreshes on the next AppLifecycleState.resumed event.
    await ReminderService.instance.initialize(onForegroundResponse: (_) {});
  } catch (_) {
    // The task list remains available if device notifications are unavailable.
  }
  runApp(const MilosApp());
}

class MilosApp extends StatefulWidget {
  const MilosApp({super.key});

  @override
  State<MilosApp> createState() => _MilosAppState();
}

class _MilosAppState extends State<MilosApp> {
  AppLanguage? _language;
  bool _loggedIn = false;
  bool _loadingStartup = true;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    final language = await AppLanguageStore.load();
    final session = await AuthStore.loadSession();
    if (!mounted) return;
    setState(() {
      _language = language;
      _loggedIn = session.token != null;
      _loadingStartup = false;
    });
  }

  Future<void> _setLanguage(AppLanguage language) async {
    await AppLanguageStore.save(language);
    if (mounted) setState(() => _language = language);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Milos',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: _paper,
      colorScheme: ColorScheme.fromSeed(seedColor: _teal),
      fontFamily: 'Roboto',
    ),
    builder: (context, child) => Directionality(
      textDirection: _language == AppLanguage.arabic
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: child!,
    ),
    home: _loadingStartup
        ? const Scaffold(
            body: Center(child: CircularProgressIndicator(color: _teal)),
          )
        : _language == null
        ? LanguageChoicePage(onSelected: _setLanguage)
        : !_loggedIn
        ? LoginPage(
            arabic: _language == AppLanguage.arabic,
            onLoggedIn: () => setState(() => _loggedIn = true),
          )
        : TodayPage(
            language: _language!,
            onLanguageChanged: _setLanguage,
            onLoggedOut: () => setState(() => _loggedIn = false),
          ),
  );
}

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

  bool get _arabic => widget.language == AppLanguage.arabic;
  String _text(String english, String arabic) => _arabic ? arabic : english;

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
      // Only restore from server backup when local task storage is empty
      // (e.g., fresh install or new device after login).
      if (fresh.isEmpty) {
        final restored = await SyncService.restoreIfLocalEmpty();
        if (restored) {
          fresh = await _store.load();
          unawaited(_loadStreak());
        }
      }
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

  Future<void> _loadDailyData() async {
    try {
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
        unawaited(SyncService.syncNow());
        await _loadDailyData();
        return;
      }
    }
  }

  Future<void> _completeNextHabit() async {
    for (final habit in _habits) {
      if (!habit.isDoneToday()) {
        await HabitStore.toggleHabitDone(habit.id);
        unawaited(SyncService.syncNow());
        await _loadDailyData();
        return;
      }
    }
  }

  Future<void> _maybeReviewOverdue() async {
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
        title: Text(_text('Yesterday needs a decision', 'قرر بشأن مهام الأمس')),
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
      setState(() => _tasks.removeWhere((task) => ids.contains(task.id)));
      await _saveTasks();
      for (final task in overdue) {
        try {
          await ReminderService.instance.cancel(task);
        } catch (_) {}
      }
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
      unawaited(SyncService.syncNow());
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
    final info = await UpdateService.checkOncePerDay();
    if (info != null && mounted) {
      setState(() => _pendingUpdate = info);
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
      unawaited(SyncService.syncNow());
    }
  }

  Future<void> _saveTasks() async {
    try {
      await _store.save(_tasks);
      unawaited(SyncService.syncNow());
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
    final nextId = _tasks.isEmpty
        ? 1
        : _tasks.map((item) => item.id).reduce((a, b) => a > b ? a : b) + 1;
    setState(
      () => _tasks.add(
        Task(
          id: nextId,
          title: _text('10 min: ${task.title}', '١٠ دقائق: ${task.title}'),
          remindAt: at,
          remindUntil: at,
          scheduleMode: TaskScheduleMode.fixed,
        ),
      ),
    );
    await _saveTasks();
    await _refreshReminders();
  }

  bool _isToday(DateTime d) {
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

  int get _todayTotal => _tasks.where((t) => _isToday(t.remindAt)).length;
  int get _completed =>
      _tasks.where((t) => _isToday(t.remindAt) && t.done).length;
  int get _prayersDone =>
      _prayerCounts.values.where((count) => count > 0).length;
  int get _habitsDone => _habits.where((habit) => habit.isDoneToday()).length;
  int get _dayTotal =>
      _todayTotal + HabitStore.prayerNames.length + _habits.length;
  int get _dayCompleted => _completed + _prayersDone + _habitsDone;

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
                  DateUtils.isSameDay(task.remindAt, tomorrow),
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

  String get _todayLabel {
    final now = DateTime.now();
    const weekdays = [
      'MONDAY',
      'TUESDAY',
      'WEDNESDAY',
      'THURSDAY',
      'FRIDAY',
      'SATURDAY',
      'SUNDAY',
    ];
    const months = [
      'JANUARY',
      'FEBRUARY',
      'MARCH',
      'APRIL',
      'MAY',
      'JUNE',
      'JULY',
      'AUGUST',
      'SEPTEMBER',
      'OCTOBER',
      'NOVEMBER',
      'DECEMBER',
    ];
    if (_arabic) {
      const arabicWeekdays = [
        'الاثنين',
        'الثلاثاء',
        'الأربعاء',
        'الخميس',
        'الجمعة',
        'السبت',
        'الأحد',
      ];
      const arabicMonths = [
        'يناير',
        'فبراير',
        'مارس',
        'أبريل',
        'ماي',
        'يونيو',
        'يوليو',
        'غشت',
        'شتنبر',
        'أكتوبر',
        'نونبر',
        'دجنبر',
      ];
      return '${arabicWeekdays[now.weekday - 1]}، ${now.day} ${arabicMonths[now.month - 1]}';
    }
    return '${weekdays[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';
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
    setState(() {});
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LanguageSettingsPage(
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
  }

  Future<void> _addAiTasks(List<Task> drafts) async {
    int nextId = _tasks.isEmpty
        ? 1
        : _tasks.map((t) => t.id).reduce((a, b) => a > b ? a : b) + 1;
    final toAdd = drafts
        .map(
          (d) => Task(
            id: nextId++,
            title: d.title,
            remindAt: d.remindAt,
            remindUntil: d.remindUntil,
            importance: d.importance,
            superReminderIntervalMinutes: d.superReminderIntervalMinutes,
            scheduleMode: d.scheduleMode,
            repeat: d.repeat,
            customRepeatEvery: d.customRepeatEvery,
            customRepeatUnit: d.customRepeatUnit,
            steps: d.steps,
            completedSteps: d.completedSteps,
            skillSteps: d.skillSteps,
            category: d.category,
            skillProgress: d.skillProgress,
          ),
        )
        .toList();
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
      builder: (context) => _AddTaskSheet(arabic: _arabic),
    );
    if (draft == null) return;

    final nextId = _tasks.isEmpty
        ? 1
        : _tasks.map((item) => item.id).reduce((a, b) => a > b ? a : b) + 1;
    final task = Task(
      id: nextId,
      title: draft.title,
      remindAt: draft.remindAt,
      remindUntil: draft.remindUntil,
      importance: draft.importance,
      superReminderIntervalMinutes: draft.superReminderIntervalMinutes,
      scheduleMode: draft.scheduleMode,
      repeat: draft.repeat,
      customRepeatEvery: draft.customRepeatEvery,
      customRepeatUnit: draft.customRepeatUnit,
      category: draft.category,
      skillSteps: draft.skillSteps,
      steps: draft.steps,
    );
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
        final nextId = _tasks.isEmpty
            ? 1
            : _tasks.map((t) => t.id).reduce((a, b) => a > b ? a : b) + 1;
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
    if (isDone) await _maybeUpdateStreak();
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
      builder: (context) => _TaskDetailsSheet(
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

    final updated = task.copyWith(
      remindAt: tomorrowAt(task.remindAt),
      remindUntil: tomorrowAt(task.remindUntil),
    );
    setState(() => _tasks[_tasks.indexOf(task)] = updated);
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

  List<Widget> _buildGroupedTaskList() {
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

    final widgets = <Widget>[];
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
      } else if (date == today) {
        sectionTitle = _text('Today', 'اليوم');
        accentColor = _teal;
      } else if (date == tomorrow) {
        sectionTitle = _text('Tomorrow', 'غداً');
      } else {
        if (_arabic) {
          const weekdays = [
            'الاثنين',
            'الثلاثاء',
            'الأربعاء',
            'الخميس',
            'الجمعة',
            'السبت',
            'الأحد',
          ];
          const months = [
            'يناير',
            'فبراير',
            'مارس',
            'أبريل',
            'ماي',
            'يونيو',
            'يوليو',
            'غشت',
            'شتنبر',
            'أكتوبر',
            'نونبر',
            'دجنبر',
          ];
          sectionTitle =
              '${weekdays[date.weekday - 1]}، ${date.day} ${months[date.month - 1]}';
        } else {
          const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
          const months = [
            'Jan',
            'Feb',
            'Mar',
            'Apr',
            'May',
            'Jun',
            'Jul',
            'Aug',
            'Sep',
            'Oct',
            'Nov',
            'Dec',
          ];
          sectionTitle =
              '${weekdays[date.weekday - 1]}, ${months[date.month - 1]} ${date.day}';
        }
      }

      widgets.add(
        _DateSectionHeader(
          title: sectionTitle,
          count: tasks.length,
          showDivider: !isFirstSection,
          accentColor: accentColor,
          // For overdue sections, offer a one-tap rollover to today.
          onRollover: isOverdue ? () => _rolloverOverdue(tasks) : null,
          rolloverLabel: _text('Move to Today', 'نقل إلى اليوم'),
        ),
      );
      isFirstSection = false;

      for (final task in tasks) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _TaskTile(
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

    return widgets;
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
    final progress = _dayTotal == 0 ? 0.0 : _dayCompleted / _dayTotal;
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
          ? DashboardPage(arabic: _arabic, addTasksCallback: _addAiTasks)
          : SafeArea(
              bottom: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 110),
                child: Column(
                  children: [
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                        style: const TextStyle(
                                          fontSize: 15,
                                          color: _ink,
                                        ),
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
                                    icon: const Icon(
                                      Icons.settings_outlined,
                                      color: _muted,
                                    ),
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
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: _muted,
                                ),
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
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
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
                                              onTap: () => setState(
                                                () => _pendingUpdate = null,
                                              ),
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
                                onPrayer: _prayersDone == 5
                                    ? null
                                    : _completeNextPrayer,
                                onHabit: _nextHabit == null
                                    ? null
                                    : _completeNextHabit,
                              ),
                              const SizedBox(height: 12),
                              _ProgressPanel(
                                completed: _dayCompleted,
                                total: _dayTotal,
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
                              if (_loading)
                                const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(24),
                                    child: CircularProgressIndicator(
                                      color: _teal,
                                    ),
                                  ),
                                )
                              else if (_tasks
                                  .where((t) => !t.done && !t.failed)
                                  .isEmpty)
                                _EmptyTasks(arabic: _arabic)
                              else
                                ..._buildGroupedTaskList(),
                              const SizedBox(height: 5),
                              _EveningClose(
                                arabic: _arabic,
                                finished: _completed,
                                failed: _tasks
                                    .where(
                                      (task) =>
                                          _isToday(task.remindAt) &&
                                          task.failed,
                                    )
                                    .length,
                                tomorrowTitle: tomorrowTask?.title,
                                onCoach: () => _openEveningCoach(tomorrowTask),
                              ),
                              const SizedBox(height: 5),
                              _GentleNote(arabic: _arabic),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _AddTaskSheet extends StatefulWidget {
  const _AddTaskSheet({required this.arabic});
  final bool arabic;

  @override
  State<_AddTaskSheet> createState() => _AddTaskSheetState();
}

class _AddTaskSheetState extends State<_AddTaskSheet> {
  final _controller = TextEditingController();
  late DateTime _date;
  late TimeOfDay _from;
  late TimeOfDay _until;
  TaskImportance _importance = TaskImportance.normal;
  int _superReminderIntervalMinutes = 15;
  TaskScheduleMode _scheduleMode = TaskScheduleMode.range;
  TaskRepeat _repeat = TaskRepeat.none;
  int _customRepeatEvery = 1;
  TaskRepeatUnit _customRepeatUnit = TaskRepeatUnit.days;
  TaskCategory _category = TaskCategory.regular;
  bool _showMore = false;
  String? _error;
  bool get _arabic => widget.arabic;
  String _text(String english, String arabic) =>
      _localized(_arabic, english, arabic);

  @override
  void initState() {
    super.initState();
    final nextHour = DateTime.now().add(const Duration(hours: 1));
    _date = DateTime(nextHour.year, nextHour.month, nextHour.day);
    _from = TimeOfDay.fromDateTime(nextHour);
    final endHour = nextHour.hour + 3;
    _until = TimeOfDay(hour: endHour > 23 ? 23 : endHour, minute: 0);
    if (_until.hour == _from.hour) {
      _until = const TimeOfDay(hour: 23, minute: 59);
    }
  }

  DateTime _at(TimeOfDay time) =>
      DateTime(_date.year, _date.month, _date.day, time.hour, time.minute);

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateUtils.dateOnly(DateTime.now()),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (selected != null) setState(() => _date = selected);
  }

  Future<void> _pickTime({required bool start}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await showTimePicker(
      context: context,
      initialTime: start || _scheduleMode == TaskScheduleMode.fixed
          ? _from
          : _until,
    );
    if (selected != null) {
      setState(() {
        if (start) {
          _from = selected;
          if (_scheduleMode == TaskScheduleMode.fixed) _until = selected;
        } else {
          _until = selected;
        }
        _error = null;
      });
    }
    // Prevent keyboard re-opening after time picker closes.
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _save() {
    final title = _controller.text.trim();
    final mode = _showMore ? _scheduleMode : TaskScheduleMode.fixed;
    final from = _showMore
        ? _at(_from)
        : DateTime.now().add(const Duration(hours: 1));
    final until = mode == TaskScheduleMode.fixed ? from : _at(_until);
    if (title.isEmpty) {
      setState(
        () => _error = _text(
          'Give your task a name first.',
          'اكتب اسماً للمهمة أولاً.',
        ),
      );
    } else if (_showMore && !from.isAfter(DateTime.now())) {
      setState(
        () => _error = _text(
          'Choose a reminder time in the future.',
          'اختر وقت تذكير في المستقبل.',
        ),
      );
    } else if (mode == TaskScheduleMode.range && !until.isAfter(from)) {
      setState(
        () => _error = _text(
          'The reminder end must be after its start.',
          'يجب أن يكون وقت انتهاء التذكير بعد وقت بدايته.',
        ),
      );
    } else {
      final intervalMinutes = _scheduleMode == TaskScheduleMode.fixed
          ? 1
          : switch (_importance) {
              TaskImportance.normal => 60,
              TaskImportance.necessary => 30,
              TaskImportance.superNecessary => _superReminderIntervalMinutes,
            };
      final windowMinutes = until.difference(from).inMinutes;
      final reminderCount = mode == TaskScheduleMode.fixed
          ? 1
          : _importance == TaskImportance.superNecessary
          ? windowMinutes ~/ intervalMinutes +
                1 +
                (windowMinutes % intervalMinutes == 0 ? 0 : 1)
          : 2;
      if (reminderCount > 60) {
        setState(
          () => _error = _text(
            'Choose a longer interval or a shorter reminder window (max 60 reminders).',
            'اختر فاصلاً زمنياً أطول أو مدة تذكير أقصر (الحد الأقصى ٦٠ تذكيراً).',
          ),
        );
        return;
      }
      Navigator.pop(
        context,
        Task(
          id: 0,
          title: title,
          remindAt: from,
          remindUntil: until,
          importance: _importance,
          superReminderIntervalMinutes: _superReminderIntervalMinutes,
          scheduleMode: mode,
          repeat: _repeat,
          customRepeatEvery: _customRepeatEvery,
          customRepeatUnit: _customRepeatUnit,
          category: _category,
          skillProgress: 0,
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_category == TaskCategory.learning) {
      return AddSkillSheet(
        arabic: _arabic,
        onBack: () => setState(() => _category = TaskCategory.regular),
      );
    }
    return FractionallySizedBox(
      heightFactor: _showMore ? .92 : .58,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCE5E2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        _text('Capture it now', 'دوّنها الآن'),
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _text(
                          'Name it now. Scheduling is optional.',
                          'اكتبها الآن، ويمكنك جدولتها لاحقاً.',
                        ),
                        style: TextStyle(fontSize: 13, color: _muted),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ChoiceRow<TaskCategory>(
                          values: TaskCategory.values,
                          selected: _category,
                          labels: [
                            _text('Task', 'مهمة'),
                            _text('Skill', 'مهارة'),
                          ],
                          onSelected: (category) =>
                              setState(() => _category = category),
                        ),
                        const SizedBox(height: 16),
                        _FormLabel(_text('TASK', 'المهمة')),
                        const SizedBox(height: 7),
                        TextField(
                          controller: _controller,
                          autofocus: false,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: _text(
                              'What would you like to do?',
                              'ما الذي ترغب في إنجازه؟',
                            ),
                            filled: true,
                            fillColor: _paper,
                            prefixIcon: const Icon(
                              Icons.edit_outlined,
                              color: _teal,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 17,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onSubmitted: (_) => _save(),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _showMore = !_showMore),
                          icon: Icon(
                            _showMore
                                ? Icons.expand_less_rounded
                                : Icons.tune_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _showMore
                                ? _text('Less options', 'خيارات أقل')
                                : _text('More options', 'خيارات إضافية'),
                          ),
                        ),
                        if (_showMore) ...[
                          const SizedBox(height: 12),
                          _FormLabel(_text('PRIORITY', 'الأولوية')),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: _paper,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                for (final priority in TaskImportance.values)
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Material(
                                        color: _importance == priority
                                            ? const Color(0xFFDDF2ED)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(12),
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          onTap: () => setState(
                                            () => _importance = priority,
                                          ),
                                          child: SizedBox(
                                            height: 48,
                                            child: Center(
                                              child: Text(
                                                switch (priority) {
                                                  TaskImportance.normal =>
                                                    _text('Normal', 'عادية'),
                                                  TaskImportance.necessary =>
                                                    _text('Necessary', 'مهمة'),
                                                  TaskImportance
                                                      .superNecessary =>
                                                    _text(
                                                      'Super\nnecessary',
                                                      'مهمة جداً',
                                                    ),
                                                },
                                                maxLines: 2,
                                                overflow: TextOverflow.clip,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: _importance == priority
                                                      ? _teal
                                                      : _muted,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_importance == TaskImportance.superNecessary &&
                              _scheduleMode == TaskScheduleMode.range) ...[
                            const SizedBox(height: 14),
                            _FormLabel(_text('REMIND ME EVERY', 'ذكّرني كل')),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 7,
                              children: [
                                for (final minutes in _superReminderIntervals)
                                  ChoiceChip(
                                    label: Text(
                                      minutes == 60
                                          ? _text('1 hour', 'ساعة واحدة')
                                          : _text(
                                              '$minutes min',
                                              '$minutes دقيقة',
                                            ),
                                    ),
                                    selected:
                                        _superReminderIntervalMinutes ==
                                        minutes,
                                    onSelected: (_) => setState(
                                      () => _superReminderIntervalMinutes =
                                          minutes,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 20),
                          _FormLabel(_text('DATE', 'التاريخ')),
                          const SizedBox(height: 7),
                          _PickerButton(
                            icon: Icons.calendar_today_rounded,
                            title: _dateLabel(context, _date, _arabic),
                            onTap: _pickDate,
                          ),
                          const SizedBox(height: 18),
                          _FormLabel(_text('REMINDER TYPE', 'نوع التذكير')),
                          const SizedBox(height: 7),
                          _ChoiceRow<TaskScheduleMode>(
                            values: TaskScheduleMode.values,
                            selected: _scheduleMode,
                            labels: [
                              _text('Time range', 'فترة زمنية'),
                              _text('One time', 'مرة واحدة'),
                            ],
                            onSelected: (mode) => setState(() {
                              _scheduleMode = mode;
                              if (mode == TaskScheduleMode.fixed) {
                                _until = _from;
                              }
                            }),
                          ),
                          const SizedBox(height: 18),
                          _FormLabel(_text('REPEAT', 'التكرار')),
                          const SizedBox(height: 7),
                          DropdownButtonFormField<TaskRepeat>(
                            initialValue: _repeat,
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: _paper,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            items: [
                              DropdownMenuItem(
                                value: TaskRepeat.none,
                                child: Text(
                                  _text('Does not repeat', 'لا يتكرر'),
                                ),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.daily,
                                child: Text(_text('Every day', 'كل يوم')),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.weekly,
                                child: Text(_text('Every week', 'كل أسبوع')),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.monthly,
                                child: Text(_text('Every month', 'كل شهر')),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.custom,
                                child: Text(_text('Custom', 'مخصص')),
                              ),
                            ],
                            onChanged: (repeat) => setState(
                              () => _repeat = repeat ?? TaskRepeat.none,
                            ),
                          ),
                          if (_repeat == TaskRepeat.custom) ...[
                            const SizedBox(height: 9),
                            Row(
                              children: [
                                Text(
                                  _text('Every', 'كل'),
                                  style: const TextStyle(color: _muted),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 68,
                                  child: TextFormField(
                                    initialValue: '$_customRepeatEvery',
                                    keyboardType: TextInputType.number,
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: _paper,
                                      isDense: true,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                    onChanged: (value) => _customRepeatEvery =
                                        (int.tryParse(value) ?? 1)
                                            .clamp(1, 365)
                                            .toInt(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child:
                                      DropdownButtonFormField<TaskRepeatUnit>(
                                        initialValue: _customRepeatUnit,
                                        decoration: InputDecoration(
                                          filled: true,
                                          fillColor: _paper,
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            borderSide: BorderSide.none,
                                          ),
                                        ),
                                        items: [
                                          DropdownMenuItem(
                                            value: TaskRepeatUnit.days,
                                            child: Text(_text('days', 'أيام')),
                                          ),
                                          DropdownMenuItem(
                                            value: TaskRepeatUnit.weeks,
                                            child: Text(
                                              _text('weeks', 'أسابيع'),
                                            ),
                                          ),
                                          DropdownMenuItem(
                                            value: TaskRepeatUnit.months,
                                            child: Text(
                                              _text('months', 'أشهر'),
                                            ),
                                          ),
                                        ],
                                        onChanged: (unit) => setState(
                                          () => _customRepeatUnit =
                                              unit ?? TaskRepeatUnit.days,
                                        ),
                                      ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 18),
                          _FormLabel(
                            _scheduleMode == TaskScheduleMode.fixed
                                ? _text('REMIND ME AT', 'ذكّرني عند')
                                : _text('REMINDER WINDOW', 'فترة التذكير'),
                          ),
                          const SizedBox(height: 7),
                          if (_scheduleMode == TaskScheduleMode.range)
                            Row(
                              children: [
                                Expanded(
                                  child: _PickerButton(
                                    icon: Icons.notifications_active_outlined,
                                    title: _from.format(context),
                                    subtitle: _text('FROM', 'من'),
                                    onTap: () => _pickTime(start: true),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 17,
                                    color: _muted,
                                  ),
                                ),
                                Expanded(
                                  child: _PickerButton(
                                    icon: Icons.notifications_none_rounded,
                                    title: _until.format(context),
                                    subtitle: _text('UNTIL', 'إلى'),
                                    onTap: () => _pickTime(start: false),
                                  ),
                                ),
                              ],
                            )
                          else
                            _PickerButton(
                              icon: Icons.notifications_active_outlined,
                              title: _from.format(context),
                              onTap: () => _pickTime(start: true),
                            ),
                          const SizedBox(height: 10),
                          if (_scheduleMode == TaskScheduleMode.range)
                            Row(
                              children: [
                                const Icon(
                                  Icons.repeat_rounded,
                                  size: 16,
                                  color: _teal,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    '${_intervalDescription()} · ${_text('final reminder at', 'آخر تذكير عند')} ${_until.format(context)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: _muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: const TextStyle(
                              color: Color(0xFFB54141),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(top: BorderSide(color: Color(0xFFE9EFED))),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(_text('Save task', 'حفظ المهمة')),
                      style: FilledButton.styleFrom(
                        backgroundColor: _teal,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _intervalDescription() => switch (_importance) {
    TaskImportance.normal => _text(
      'Start and finish only',
      'عند البداية والنهاية فقط',
    ),
    TaskImportance.necessary => _text(
      'Start and finish only',
      'عند البداية والنهاية فقط',
    ),
    TaskImportance.superNecessary => _text(
      'Every ${_superReminderIntervalMinutes == 60 ? 'hour' : '$_superReminderIntervalMinutes minutes'}',
      _superReminderIntervalMinutes == 60
          ? 'كل ساعة'
          : 'كل $_superReminderIntervalMinutes دقيقة',
    ),
  };
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.values,
    required this.selected,
    required this.labels,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final List<String> labels;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: _paper,
      borderRadius: BorderRadius.circular(15),
    ),
    child: Row(
      children: [
        for (var index = 0; index < values.length; index++)
          Expanded(
            child: Material(
              color: selected == values[index]
                  ? const Color(0xFFDDF2ED)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onSelected(values[index]),
                child: SizedBox(
                  height: 42,
                  child: Center(
                    child: Text(
                      labels[index],
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected == values[index] ? _teal : _muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _FormLabel extends StatelessWidget {
  const _FormLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 10,
      letterSpacing: 1.1,
      fontWeight: FontWeight.w800,
      color: _muted,
    ),
  );
}

class _PickerButton extends StatelessWidget {
  const _PickerButton({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: _paper,
    borderRadius: BorderRadius.circular(15),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(15),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        child: Row(
          children: [
            Icon(icon, color: _teal, size: 18),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 9,
                        letterSpacing: .8,
                        fontWeight: FontWeight.w800,
                        color: _muted,
                      ),
                    ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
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
              pendingPrayers.isEmpty ? Icons.check_rounded : Icons.add_rounded,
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
                            'Tasks, prayers and habits count together.',
                            'المهام والصلوات والعادات تُحتسب معاً.',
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

/// A delightful animated checkbox for marking tasks done.
/// Plays a scale + checkmark draw animation with a subtle burst effect.
class _AnimatedDoneCheckbox extends StatefulWidget {
  const _AnimatedDoneCheckbox({
    required this.value,
    required this.onChanged,
    required this.color,
  });
  final bool value;
  final ValueChanged<bool?> onChanged;
  final Color color;

  @override
  State<_AnimatedDoneCheckbox> createState() => _AnimatedDoneCheckboxState();
}

class _AnimatedDoneCheckboxState extends State<_AnimatedDoneCheckbox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _checkAnim;
  late final Animation<double> _burstAnim;
  bool _previousValue = false;

  @override
  void initState() {
    super.initState();
    _previousValue = widget.value;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.85), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.85, end: 1.15), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.15, end: 1.0), weight: 30),
    ]).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _checkAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.25, 0.75, curve: Curves.easeOut),
    );
    _burstAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.35, 1.0, curve: Curves.easeOut),
    );
  }

  @override
  void didUpdateWidget(covariant _AnimatedDoneCheckbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_previousValue && widget.value) {
      // Task just marked as done - play animation
      _controller.forward(from: 0);
    } else if (_previousValue && !widget.value) {
      // Task un-done - reset quickly
      _controller.reverse();
    }
    _previousValue = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 28,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final isDone = widget.value;
          return Transform.scale(
            scale: _scaleAnim.value,
            child: GestureDetector(
              onTap: () => widget.onChanged(!isDone),
              child: CustomPaint(
                painter: _CheckboxPainter(
                  progress: _controller.value,
                  checkProgress: _checkAnim.value,
                  burstProgress: _burstAnim.value,
                  isDone: isDone,
                  color: widget.color,
                  borderColor: const Color(0xFFB8C7C2),
                ),
                size: const Size(28, 28),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CheckboxPainter extends CustomPainter {
  _CheckboxPainter({
    required this.progress,
    required this.checkProgress,
    required this.burstProgress,
    required this.isDone,
    required this.color,
    required this.borderColor,
  });
  final double progress;
  final double checkProgress;
  final double burstProgress;
  final bool isDone;
  final Color color;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    // Burst particles (subtle celebration)
    if (burstProgress > 0) {
      final burstPaint = Paint()
        ..color = color.withValues(alpha: (1.0 - burstProgress) * 0.6)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 6; i++) {
        final angle = (i * 60) * 3.14159 / 180;
        final startRadius = radius * 0.8;
        final endRadius = radius * (0.8 + 0.4 * burstProgress);
        final start =
            center + Offset(startRadius * cos(angle), startRadius * sin(angle));
        final end =
            center + Offset(endRadius * cos(angle), endRadius * sin(angle));
        canvas.drawLine(start, end, burstPaint);
      }
    }

    // Background circle fill when done
    if (progress > 0) {
      final fillPaint = Paint()..color = color.withValues(alpha: progress);
      canvas.drawCircle(center, radius - 1, fillPaint);
    }

    // Border
    paint.color = isDone ? color : borderColor;
    canvas.drawCircle(center, radius - 1, paint);

    // Checkmark
    if (checkProgress > 0) {
      final checkPaint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final checkLength = radius * 0.55;
      final start = center + Offset(-checkLength * 0.35, 0);
      final mid = center + Offset(-checkLength * 0.05, checkLength * 0.3);
      final end = center + Offset(checkLength * 0.5, -checkLength * 0.35);

      final path = Path();
      path.moveTo(start.dx, start.dy);
      path.lineTo(mid.dx, mid.dy);
      path.lineTo(end.dx, end.dy);

      final metrics = path.computeMetrics();
      for (final metric in metrics) {
        final length = metric.length * checkProgress;
        final extracted = metric.extractPath(0, length);
        canvas.drawPath(extracted, checkPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckboxPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.checkProgress != checkProgress ||
      oldDelegate.burstProgress != burstProgress ||
      oldDelegate.isDone != isDone;
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({
    required this.task,
    required this.arabic,
    required this.onTap,
    required this.onChanged,
    required this.onRemindTomorrow,
    required this.onDelete,
    required this.onMarkFailed,
    this.isFocusNext = false,
  });
  final Task task;
  final bool arabic;
  final VoidCallback onTap;
  final ValueChanged<bool?> onChanged;
  final VoidCallback onRemindTomorrow;
  final VoidCallback onDelete;
  final VoidCallback onMarkFailed;
  final bool isFocusNext;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final startTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(task.remindAt),
    );
    final reminderTime = task.scheduleMode == TaskScheduleMode.fixed
        ? '${_dateLabel(context, task.remindAt, arabic)} · ${_localized(arabic, 'at', 'عند')} $startTime${_repeatLabel(task)}'
        : '${_dateLabel(context, task.remindAt, arabic)} · $startTime'
              '–${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(task.remindUntil))}${_repeatLabel(task)}';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: isFocusNext
                  ? _teal.withValues(alpha: 0.6)
                  : const Color(0xFFE9EFED),
              width: isFocusNext ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              if (isFocusNext)
                Container(
                  width: 3,
                  height: 36,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: _teal,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              _AnimatedDoneCheckbox(
                value: task.done,
                onChanged: onChanged,
                color: _teal,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: task.done ? _muted : _ink,
                        decoration: task.done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (task.category == TaskCategory.learning) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE8F5F2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '📚 ${_localized(arabic, "Skill: ", "مهارة: ")}${task.skillProgress}%',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _teal,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Text(
                          _localized(
                            arabic,
                            _importanceLabels[task.importance]!,
                            switch (task.importance) {
                              TaskImportance.normal => 'عادية',
                              TaskImportance.necessary => 'مهمة',
                              TaskImportance.superNecessary => 'مهمة جداً',
                            },
                          ),
                          style: TextStyle(
                            fontSize: 9,
                            letterSpacing: .5,
                            fontWeight: FontWeight.w800,
                            color: _importanceColors[task.importance]!,
                          ),
                        ),
                        Container(
                          width: 3,
                          height: 3,
                          margin: const EdgeInsets.symmetric(horizontal: 7),
                          decoration: BoxDecoration(
                            color: _importanceColors[task.importance]!,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            reminderTime,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, color: _muted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              PopupMenuButton<String>(
                tooltip: _localized(arabic, 'Task options', 'خيارات المهمة'),
                icon: const Icon(
                  Icons.more_vert_rounded,
                  size: 19,
                  color: Color(0xFF9EAEAA),
                ),
                onSelected: (value) {
                  if (value == 'tomorrow') onRemindTomorrow();
                  if (value == 'details') onTap();
                  if (value == 'delete') onDelete();
                  if (value == 'failed') onMarkFailed();
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'details',
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: _teal,
                        ),
                        const SizedBox(width: 9),
                        Text(_localized(arabic, 'Details', 'التفاصيل')),
                      ],
                    ),
                  ),
                  if (!task.done)
                    PopupMenuItem<String>(
                      value: 'tomorrow',
                      child: Row(
                        children: [
                          const Icon(
                            Icons.event_repeat_rounded,
                            size: 18,
                            color: _teal,
                          ),
                          const SizedBox(width: 9),
                          Text(
                            _localized(
                              arabic,
                              'Remind tomorrow',
                              'ذكّرني غداً',
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!task.done)
                    PopupMenuItem<String>(
                      value: 'failed',
                      child: Row(
                        children: [
                          const Icon(
                            Icons.cancel_outlined,
                            size: 18,
                            color: Color(0xFFE74C3C),
                          ),
                          const SizedBox(width: 9),
                          Text(
                            _localized(
                              arabic,
                              'Mark as Failed',
                              'وضع علامة فاشل',
                            ),
                            style: const TextStyle(color: Color(0xFFE74C3C)),
                          ),
                        ],
                      ),
                    ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: [
                        const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: Color(0xFFC36E36),
                        ),
                        const SizedBox(width: 9),
                        Text(
                          _localized(arabic, 'Delete', 'حذف'),
                          style: const TextStyle(color: Color(0xFFC36E36)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _repeatLabel(Task task) => switch (task.repeat) {
    TaskRepeat.none => '',
    TaskRepeat.daily => _localized(arabic, ' · Daily', ' · يومياً'),
    TaskRepeat.weekly => _localized(arabic, ' · Weekly', ' · أسبوعياً'),
    TaskRepeat.monthly => _localized(arabic, ' · Monthly', ' · شهرياً'),
    TaskRepeat.custom => _localized(
      arabic,
      ' · Every ${task.customRepeatEvery} ${task.customRepeatUnit.name}',
      ' · كل ${task.customRepeatEvery} ${switch (task.customRepeatUnit) {
        TaskRepeatUnit.days => 'أيام',
        TaskRepeatUnit.weeks => 'أسابيع',
        TaskRepeatUnit.months => 'أشهر',
      }}',
    ),
  };
}

class _DateSectionHeader extends StatelessWidget {
  const _DateSectionHeader({
    required this.title,
    required this.count,
    this.showDivider = true,
    this.accentColor,
    this.onRollover,
    this.rolloverLabel,
  });

  final String title;
  final int count;
  final bool showDivider;
  final Color? accentColor;
  final VoidCallback? onRollover;
  final String? rolloverLabel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: showDivider ? 18.0 : 4.0, bottom: 9.0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showDivider)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Divider(height: 1, thickness: 1, color: Color(0xFFE4ECE9)),
          ),
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: .2,
                color: accentColor ?? _ink,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: (accentColor ?? _teal).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: accentColor ?? _teal,
                ),
              ),
            ),
            if (onRollover != null) ...[
              const Spacer(),
              GestureDetector(
                onTap: onRollover,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF4EC),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.redo_rounded,
                        size: 12,
                        color: Color(0xFFC36E36),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        rolloverLabel ?? 'Move to Today',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFC36E36),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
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

class _TaskDetailsSheet extends StatefulWidget {
  const _TaskDetailsSheet({
    required this.task,
    required this.arabic,
    required this.onDelete,
    this.onUpdate,
    this.onMarkFailed,
  });

  final Task task;
  final bool arabic;
  final VoidCallback onDelete;
  final ValueChanged<Task>? onUpdate;
  final VoidCallback? onMarkFailed;

  @override
  State<_TaskDetailsSheet> createState() => _TaskDetailsSheetState();
}

class _TaskDetailsSheetState extends State<_TaskDetailsSheet> {
  late Task _task;
  late final TextEditingController _titleController;
  late DateTime _remindAt;
  late DateTime _remindUntil;

  @override
  void initState() {
    super.initState();
    _task = widget.task;
    _titleController = TextEditingController(text: _task.title);
    _remindAt = _task.remindAt;
    _remindUntil = _task.remindUntil;
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _remindAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (date == null) return;
    setState(() {
      _remindAt = DateTime(
        date.year,
        date.month,
        date.day,
        _remindAt.hour,
        _remindAt.minute,
      );
      _remindUntil = DateTime(
        date.year,
        date.month,
        date.day,
        _remindUntil.hour,
        _remindUntil.minute,
      );
    });
  }

  Future<void> _pickTime(bool start) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start ? _remindAt : _remindUntil),
    );
    if (selected == null || !mounted) return;
    final value = DateTime(
      _remindAt.year,
      _remindAt.month,
      _remindAt.day,
      selected.hour,
      selected.minute,
    );
    if (_task.scheduleMode == TaskScheduleMode.range &&
        (start ? !_remindUntil.isAfter(value) : !value.isAfter(_remindAt))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              'The end must be after the start.',
              'يجب أن يكون الانتهاء بعد البداية.',
            ),
          ),
        ),
      );
      return;
    }
    setState(() {
      if (start) {
        _remindAt = value;
        if (_task.scheduleMode == TaskScheduleMode.fixed) _remindUntil = value;
      } else {
        _remindUntil = value;
      }
    });
  }

  void _saveDetails() {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;
    final updated = _task.copyWith(
      title: title,
      remindAt: _remindAt,
      remindUntil: _remindUntil,
      inProgress: false,
    );
    widget.onUpdate?.call(updated);
    Navigator.pop(context);
  }

  String _t(String en, String ar) => widget.arabic ? ar : en;

  void _toggleStep(int stepIndex) {
    final list = List<int>.from(_task.completedSteps);
    if (list.contains(stepIndex)) {
      list.remove(stepIndex);
    } else {
      list.add(stepIndex);
    }
    final updated = _task.copyWith(completedSteps: list);
    setState(() => _task = updated);
    widget.onUpdate?.call(updated);
  }

  void _updateSkillProgress(int val) {
    final updated = _task.copyWith(skillProgress: val);
    setState(() => _task = updated);
    widget.onUpdate?.call(updated);
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final startTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(_remindAt),
    );
    final endTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(_remindUntil),
    );
    final dateStr = _dateLabel(context, _remindAt, widget.arabic);

    return FractionallySizedBox(
      heightFactor: .85,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCE5E2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Text(
                          _t('Task Details', 'تفاصيل المهمة'),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: _ink,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: _t('Save changes', 'حفظ التغييرات'),
                          onPressed: _saveDetails,
                          icon: const Icon(Icons.save_outlined, color: _teal),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _task.done
                                ? const Color(0xFFE8F5F2)
                                : (_task.failed
                                      ? const Color(0xFFFDECEC)
                                      : const Color(0xFFFFF4EC)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _task.done
                                ? _t('Completed', 'مكتملة')
                                : (_task.failed
                                      ? _t('Failed', 'فشلت')
                                      : (_task.inProgress
                                            ? _t('In progress', 'قيد التنفيذ')
                                            : _t('Pending', 'قيد الانتظار'))),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _task.done
                                  ? _teal
                                  : (_task.failed
                                        ? const Color(0xFFE74C3C)
                                        : const Color(0xFFC36E36)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE9EFED)),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _titleController,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                        decoration: InputDecoration(
                          labelText: _t('Title', 'العنوان'),
                          filled: true,
                          fillColor: _paper,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _saveDetails(),
                      ),
                      const SizedBox(height: 18),
                      if (_task.category == TaskCategory.learning) ...[
                        _detailRow(
                          Icons.school_rounded,
                          _t('Category', 'التصنيف'),
                          _t('Skill Learning', 'تعلم مهارة'),
                          color: _teal,
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _t('Skill Mastery', 'إتقان المهارة'),
                              style: const TextStyle(
                                fontSize: 13,
                                color: _muted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              '${_task.skillProgress}%',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: _teal,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: _task.skillProgress.toDouble(),
                          min: 0,
                          max: 100,
                          divisions: 20,
                          activeColor: _teal,
                          inactiveColor: const Color(0xFFEAF1EF),
                          onChanged: (val) => _updateSkillProgress(val.round()),
                        ),
                        const SizedBox(height: 14),
                      ],
                      _detailRow(
                        Icons.flag_rounded,
                        _t('Priority', 'الأولوية'),
                        _t(
                          _importanceLabels[_task.importance]!,
                          switch (_task.importance) {
                            TaskImportance.normal => 'عادية',
                            TaskImportance.necessary => 'مهمة',
                            TaskImportance.superNecessary => 'مهمة جداً',
                          },
                        ),
                        color: _importanceColors[_task.importance],
                      ),
                      const SizedBox(height: 14),
                      _PickerButton(
                        icon: Icons.calendar_today_rounded,
                        title: dateStr,
                        subtitle: _t('DATE', 'التاريخ'),
                        onTap: _pickDate,
                      ),
                      const SizedBox(height: 12),
                      if (_task.scheduleMode == TaskScheduleMode.fixed)
                        _PickerButton(
                          icon: Icons.access_time_rounded,
                          title: startTime,
                          subtitle: _t('TIME', 'الوقت'),
                          onTap: () => _pickTime(true),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _PickerButton(
                                icon: Icons.access_time_rounded,
                                title: startTime,
                                subtitle: _t('FROM', 'من'),
                                onTap: () => _pickTime(true),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _PickerButton(
                                icon: Icons.access_time_rounded,
                                title: endTime,
                                subtitle: _t('UNTIL', 'إلى'),
                                onTap: () => _pickTime(false),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 14),
                      _detailRow(
                        Icons.repeat_rounded,
                        _t('Repeat', 'التكرار'),
                        _repeatText(),
                      ),
                      if (_task.steps.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _t('Steps Checklist', 'خطوات الإنجاز'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                                color: _muted,
                              ),
                            ),
                            Text(
                              '${_task.completedSteps.length}/${_task.steps.length}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _teal,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (var i = 0; i < _task.steps.length; i++) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _toggleStep(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: Checkbox(
                                      value: _task.completedSteps.contains(i),
                                      onChanged: (_) => _toggleStep(i),
                                      activeColor: _teal,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _task.steps[i],
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: _task.completedSteps.contains(i)
                                            ? _muted
                                            : _ink,
                                        decoration:
                                            _task.completedSteps.contains(i)
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE9EFED))),
                ),
                child: Row(
                  children: [
                    if (widget.onMarkFailed != null) ...[
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: widget.onMarkFailed,
                            icon: const Icon(
                              Icons.cancel_outlined,
                              color: Color(0xFFE74C3C),
                            ),
                            label: Text(
                              _t('Failed', 'فشلت'),
                              style: const TextStyle(
                                color: Color(0xFFE74C3C),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFFFAD2CE)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: widget.onDelete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: Color(0xFFC36E36),
                          ),
                          label: Text(
                            _t('Delete', 'حذف'),
                            style: const TextStyle(
                              color: Color(0xFFC36E36),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFFFFD4C2)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(
    IconData icon,
    String label,
    String value, {
    Color? color,
  }) => Row(
    children: [
      Icon(icon, size: 18, color: color ?? _teal),
      const SizedBox(width: 10),
      Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          color: _muted,
          fontWeight: FontWeight.w500,
        ),
      ),
      const Spacer(),
      Text(
        value,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: color ?? _ink,
        ),
      ),
    ],
  );

  String _repeatText() => switch (_task.repeat) {
    TaskRepeat.none => _t('Does not repeat', 'لا يتكرر'),
    TaskRepeat.daily => _t('Daily', 'يومياً'),
    TaskRepeat.weekly => _t('Weekly', 'أسبوعياً'),
    TaskRepeat.monthly => _t('Monthly', 'شهرياً'),
    TaskRepeat.custom => _t(
      'Every ${_task.customRepeatEvery} ${_task.customRepeatUnit.name}',
      'كل ${_task.customRepeatEvery} ${switch (_task.customRepeatUnit) {
        TaskRepeatUnit.days => 'أيام',
        TaskRepeatUnit.weeks => 'أسابيع',
        TaskRepeatUnit.months => 'أشهر',
      }}',
    ),
  };
}
