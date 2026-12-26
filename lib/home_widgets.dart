import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'dev_log.dart';
import 'habit_store.dart';
import 'streak_store.dart';
import 'task.dart';
import 'task_store.dart';

/// Feeds the Android home screen widgets in
/// `android/app/src/main/kotlin/com/example/milos/widgets/`.
///
/// Built from the individual designs in "codegpt designe/"
/// (01-task-row, 02-prayer-tracker, 03-streak, 04-skill-progress,
/// 05-evening-close, 06-overdue-rollover) plus the Next Up summary
/// and Daily Progress cards. Data is pushed to the native side over
/// a MethodChannel (see MainActivity.kt) as a flat map of strings
/// and ints; the Kotlin providers only read that map. Taps made on
/// a widget while MILOS is closed are applied to the widget snapshot
/// natively at once (visible feedback in place) and also queued;
/// [drainActions] applies the queued actions to the real stores on
/// the next foreground resume and re-pushes a fresh snapshot.
class HomeWidgets {
  HomeWidgets._();

  static const _channel = MethodChannel('com.example.milos/home_widgets');

  /// Must match WidgetStore.SEP in Kotlin.
  static const _sep = '§';

  /// Builds the full widget data snapshot and asks Android to redraw.
  /// Never throws: a widget failure must not break the calling screen.
  static Future<void> refreshAll({bool arabic = false}) async {
    try {
      final data = await _buildData(arabic);
      await _channel.invokeMethod<void>('pushData', {'data': data});
    } catch (e, stack) {
      debugLog('Home widget push skipped: $e', stack);
    }
  }

  /// Applies taps queued by the native receiver while the app was
  /// closed (task checks and prayer circles), then re-pushes data.
  static Future<void> drainActions({bool arabic = false}) async {
    try {
      final raw = await _channel.invokeMethod<String>('drainActions') ?? '';
      if (raw.trim().isEmpty) return;

      var changed = false;
      for (final entry in raw.split(';')) {
        final parts = entry.split(_sep);
        final action = parts.first;
        final arg = parts.length > 1 ? parts[1] : '';
        switch (action) {
          case 'completeTask':
            changed = await _completeTask(arg) || changed;
          case 'incrementPrayer':
            final index = int.tryParse(arg) ?? -1;
            if (index >= 0 && index < HabitStore.prayerNames.length) {
              await HabitStore.incrementPrayer(HabitStore.prayerNames[index]);
              changed = true;
            }
          case 'moveTask':
            changed = await _moveTaskToToday(arg) || changed;
          case 'moveAllTasks':
            changed = await _moveAllOverdueToToday() || changed;
        }
      }
      if (changed) await refreshAll(arabic: arabic);
    } catch (e, stack) {
      debugLog('Home widget action drain skipped: $e', stack);
    }
  }

  static Future<bool> _completeTask(String idArg) async {
    final taskId = int.tryParse(idArg);
    if (taskId == null) return false;
    final store = TaskStore();
    final tasks = await store.load();
    final index = tasks.indexWhere((t) => t.id == taskId);
    if (index < 0 || tasks[index].done) return false;
    tasks[index] = tasks[index].copyWith(done: true, updatedAt: DateTime.now());
    await store.save(tasks);
    await StreakStore.creditToday();
    return true;
  }

  /// Moves one overdue task to today at its usual time, mirroring
  /// _rolloverOverdue in today_page.dart.
  static Future<bool> _moveTaskToToday(String idArg) async {
    final taskId = int.tryParse(idArg);
    if (taskId == null) return false;
    final store = TaskStore();
    final tasks = await store.load();
    final index = tasks.indexWhere((t) => t.id == taskId);
    if (index < 0) return false;
    final task = tasks[index];
    if (task.done || task.failed) return false;
    tasks[index] = _movedToToday(task, DateTime.now());
    await store.save(tasks);
    return true;
  }

  static Future<bool> _moveAllOverdueToToday() async {
    final now = DateTime.now();
    final store = TaskStore();
    final tasks = await store.load();
    var changed = false;
    for (var i = 0; i < tasks.length; i++) {
      final task = tasks[i];
      if (task.done || task.failed) continue;
      if (!_isBeforeToday(task.remindAt, now)) continue;
      tasks[i] = _movedToToday(task, now);
      changed = true;
    }
    if (changed) await store.save(tasks);
    return changed;
  }

  static Task _movedToToday(Task task, DateTime now) {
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
    return task.copyWith(remindAt: newAt, remindUntil: newUntil);
  }

  static bool _isBeforeToday(DateTime value, DateTime now) =>
      value.year < now.year ||
      (value.year == now.year &&
          (value.month < now.month ||
              (value.month == now.month && value.day < now.day)));

  static Future<Map<String, Object>> _buildData(bool arabic) async {
    String l(String english, String arabicText) => localized(arabic, english, arabicText);

    final now = DateTime.now();
    final tasks = await TaskStore().load();
    final todayAll = tasks.where((t) => _isToday(t.remindAt, now)).toList();
    final todaySorted = [...todayAll]..sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      return a.remindAt.compareTo(b.remindAt);
    });
    final doneCount = todayAll.where((t) => t.done).length;
    final total = todayAll.length;
    final pct = total == 0 ? 0 : ((doneCount / total) * 100).round();

    final open = todayAll.where((t) => !t.done && !t.failed).toList()
      ..sort((a, b) {
        final byImportance =
            _importanceRank(b.importance).compareTo(_importanceRank(a.importance));
        return byImportance != 0
            ? byImportance
            : a.remindAt.compareTo(b.remindAt);
      });
    final focus = open.isEmpty ? null : open.first;

    final prayerCounts = await HabitStore.loadPrayerCounts();
    final prayerNames = arabic ? HabitStore.prayerNamesAr : HabitStore.prayerNames;
    final prayersDone =
        HabitStore.prayerNames.where((n) => (prayerCounts[n] ?? 0) > 0).length;
    final pendingPrayers = [
      for (var i = 0; i < HabitStore.prayerNames.length; i++)
        if ((prayerCounts[HabitStore.prayerNames[i]] ?? 0) == 0) prayerNames[i],
    ];

    final streak = await StreakStore.loadStreak();
    final weekDots = await StreakStore.currentWeekDots();

    final habits = await HabitStore.loadCustomHabits();
    HabitItem? nextHabit;
    for (final habit in habits) {
      if (!habit.isDoneToday()) {
        nextHabit = habit;
        break;
      }
    }

    final learning = tasks.where((t) => t.category == TaskCategory.learning && !t.failed).toList()
      ..sort((a, b) {
        final bySteps = (b.skillSteps.isNotEmpty ? 1 : 0)
            .compareTo(a.skillSteps.isNotEmpty ? 1 : 0);
        if (bySteps != 0) return bySteps;
        final byProgress =
            b.effectiveSkillProgress.compareTo(a.effectiveSkillProgress);
        return byProgress != 0 ? byProgress : a.remindAt.compareTo(b.remindAt);
      });
    final skill = learning.isEmpty ? null : learning.first;
    final steps = skill?.skillSteps ?? const <SkillStep>[];
    final doneSteps = steps.where((s) => s.done).length;
    final currentStep = steps.indexWhere((s) => !s.done);
    var stepStart = 0;
    if (steps.length > 4) {
      stepStart = currentStep < 0
          ? steps.length - 4
          : (currentStep - 2).clamp(0, steps.length - 4);
    }

    final failedToday = todayAll.where((t) => t.failed).length;
    final tomorrow = DateTime(now.year, now.month, now.day).add(
      const Duration(days: 1),
    );
    final tomorrowPending =
        tasks
            .where(
              (t) =>
                  !t.done &&
                  !t.failed &&
                  t.remindAt.year == tomorrow.year &&
                  t.remindAt.month == tomorrow.month &&
                  t.remindAt.day == tomorrow.day,
            )
            .toList()
          ..sort((a, b) => a.remindAt.compareTo(b.remindAt));
    final tomorrowTask = tomorrowPending.isEmpty ? null : tomorrowPending.first;

    final overdue =
        tasks.where((t) => !t.done && !t.failed && _isBeforeToday(t.remindAt, now)).toList()
          ..sort((a, b) {
            final byDate = a.remindAt.compareTo(b.remindAt);
            if (byDate != 0) return byDate;
            return _importanceRank(b.importance).compareTo(
              _importanceRank(a.importance),
            );
          });

    final data = <String, Object>{
      // Next Up (phone 01)
      'nu_header': l('NEXT UP', 'القادم'),
      'nu_focus_label': l('Focus task', 'المهمة القادمة'),
      'nu_focus_sub': focus == null
          ? l('Nothing waiting', 'لا شيء في الانتظار')
          : '${_clean(focus.title)} · ${_window(focus)}',
      'nu_prayers_title':
          '${l('Prayers', 'الصلوات')} — $prayersDone/5 ${l('today', 'اليوم')}',
      'nu_prayers_sub': pendingPrayers.isEmpty
          ? l('All five checked', 'تمت الصلوات الخمس كلها')
          : pendingPrayers.join(', '),
      'nu_habit_label': l('Next habit', 'العادة التالية'),
      'nu_habit_sub': nextHabit == null
          ? l('All habits done today', 'كل العادات منجزة اليوم')
          : _habitTitle(nextHabit, arabic) +
              (nextHabit.streak > 0 ? ' · ${daysLabel(nextHabit.streak, arabic)}' : ''),

      // Today's tasks (phone 02)
      'tk_header': total == 0
          ? l('NOTHING ADDED YET', 'لا شيء بعد')
          : '${l('TODAY', 'اليوم')} · $total '
              '${total == 1 ? l('TASK', 'مهمة') : l('TASKS', 'مهام')}',
      'tk_pct': pct,
      'tk_total': total,
      'tk_done_count': doneCount,
      'tk_empty_text': l('Nothing added yet', 'لا شيء بعد'),

      // Prayers (phone 03)
      'pr_header': l('PRAYERS TODAY', 'صلوات اليوم'),
      'pr_count_text': '$prayersDone / 5',
      'pr_caption': pendingPrayers.isEmpty
          ? l('All five checked to close the day.', 'تمت الصلوات الخمس، يومك اكتمل.')
          : '${l('Still waiting:', 'بقي:')} ${pendingPrayers.join(', ')}',
      'pr_pct': prayersDone * 100 ~/ 5,
      'pr_next_label': l('next', 'التالي'),

      // Streak (phone 04)
      'sk_header': l('CURRENT STREAK', 'السلسلة الحالية'),
      'sk_count': streak,
      'sk_foot': total == 0
          ? l('Add a task to keep it going.', 'أضف مهمة للحفاظ عليها.')
          : doneCount >= total
          ? l('Day complete. Keep it alive.', 'اكتمل اليوم. حافظ عليها.')
          : l(
              "Finish today's tasks to keep it.",
              'أنجز مهام اليوم للحفاظ عليها.',
            ),
      'sk_days_label': l('DAYS STRONG', 'أيام متتالية'),
      'sk_today': now.weekday - 1,

      // Skill (phone 05)
      'sl_header': l('LEARNING', 'التعلم'),
      'sl_name': skill == null ? l('No skill yet', 'لا مهارة بعد') : _clean(skill.title),
      'sl_sub': skill == null
          ? l('Add a learning task in MILOS', 'أضف مهمة تعلم في MILOS')
          : steps.isEmpty
          ? l('Steps in progress', 'خطوات قيد التقدم')
          : '$doneSteps ${l('of', 'من')} ${steps.length} ${l('steps done', 'خطوات منجزة')}',
      'sl_pct_label': l('EFFECTIVE', 'التقدم'),
      'sl_empty_text': skill == null
          ? l(
              'Add a learning task in MILOS and its steps will appear here.',
              'أضف مهمة تعلم في MILOS وستظهر خطواتها هنا.',
            )
          : steps.isEmpty
          ? l('No steps yet for this skill.', 'لا خطوات لهذه المهارة بعد.')
          : '',
      'sl_pct': skill?.effectiveSkillProgress ?? 0,

      // Daily progress (phone 01 progress card)
      'pg_header': l('PROGRESS', 'التقدم'),
      'pg_link': l('See all', 'عرض الكل'),
      'pg_pct': pct,
      'pg_of': total == 0
          ? l('Nothing added yet', 'لا شيء بعد')
          : arabic
          ? '$doneCount من $total منجزة اليوم'
          : '$doneCount of $total done today',
      'pg_streak': streak == 0
          ? l('No streak yet', 'لا سلسلة بعد')
          : arabic
          ? 'سلسلة من ${daysLabel(streak, true)}'
          : '$streak-day streak',
      'pg_note': total == 0
          ? l('Add something to start your progress.', 'أضف شيئا لبدء تقدمك.')
          : doneCount >= total
          ? l('All done. Close the day well.', 'أنجزت كل شيء اليوم.')
          : l('One task at a time.', 'مهمة واحدة في كل مرة.'),

      // Evening Close (design 05)
      'ev_label': _dateLabel(now, arabic),
      'ev_title': l('Evening close', 'إغلاق المساء'),
      'ev_finished': doneCount,
      'ev_finished_label': l('FINISHED', 'منجزة'),
      'ev_slipped_label': l('SLIPPED', 'فاتت'),
      'ev_slipped': failedToday,
      'ev_tomorrow_label': l("TOMORROW'S ONE THING", 'مهمة الغد الواحدة'),
      'ev_tomorrow': tomorrowTask == null
          ? l('Not chosen yet', 'لم تُختر بعد')
          : _clean(tomorrowTask.title),
      'ev_button': l('✦ Analyze with Milos', '✦ حلل مع Milos'),
      'ev_note': l(
        'Leave a little room for the unexpected.',
        'اترك مساحة صغيرة لما هو غير متوقع.',
      ),

      // Overdue rollover (design 06)
      'od_header': overdue.isEmpty
          ? l('OVERDUE', 'متأخرة')
          : '${l('OVERDUE', 'متأخرة')} · ${_monthDay(overdue.first.remindAt, arabic)}',
      'od_count_text': '${overdue.length}',
      'od_total': overdue.length,
      'od_empty_text': l('Nothing overdue. All clear.', 'لا شيء متأخر. كل شيء واضح.'),
      'od_all_text': l('Move all to Today', 'انقل الكل إلى اليوم'),
    };

    for (var slot = 0; slot < 3; slot++) {
      if (slot < todaySorted.length) {
        final task = todaySorted[slot];
        data['tk_title_$slot'] = _clean(task.title);
        data['tk_sub_$slot'] = _taskSub(task, arabic);
        data['tk_pill_$slot'] = _importancePill(task.importance, arabic);
        data['tk_imp_$slot'] = _importanceKey(task.importance);
        data['tk_done_$slot'] = task.done ? 1 : 0;
        data['tk_id_$slot'] = '${task.id}';
      } else {
        data['tk_title_$slot'] = '';
      }
    }

    for (var i = 0; i < HabitStore.prayerNames.length; i++) {
      data['pr_name_$i'] = prayerNames[i];
      data['pr_count_$i'] = prayerCounts[HabitStore.prayerNames[i]] ?? 0;
    }

    for (var i = 0; i < 7; i++) {
      data['sk_day_$i'] = i < weekDots.length && weekDots[i] ? 1 : 0;
    }

    for (var slot = 0; slot < 4; slot++) {
      final index = stepStart + slot;
      if (index < steps.length) {
        final step = steps[index];
        data['sl_step_title_$slot'] = _clean(step.title);
        data['sl_step_date_$slot'] = _monthDay(step.date);
        if (step.done) {
          data['sl_step_state_$slot'] = 'done';
          data['sl_step_mark_$slot'] = '✓';
        } else if (index == currentStep) {
          data['sl_step_state_$slot'] = 'current';
          data['sl_step_mark_$slot'] = '›';
        } else {
          data['sl_step_state_$slot'] = 'todo';
          data['sl_step_mark_$slot'] = '${index + 1}';
        }
      } else {
        data['sl_step_title_$slot'] = '';
      }
    }

    final todayStart = DateTime(now.year, now.month, now.day);
    for (var slot = 0; slot < 3; slot++) {
      if (slot < overdue.length) {
        final task = overdue[slot];
        final taskDay = DateTime(
          task.remindAt.year,
          task.remindAt.month,
          task.remindAt.day,
        );
        final daysLate = todayStart.difference(taskDay).inDays;
        final high = task.importance == TaskImportance.superNecessary;
        data['od_title_$slot'] = _clean(task.title);
        data['od_sub_$slot'] =
            (arabic
                ? '${daysLabel(daysLate, true)} تأخير'
                : '$daysLate ${daysLate == 1 ? 'day' : 'days'} late') +
            (high ? ' · ${l('HIGH', 'عالية')}' : '');
        data['od_move_$slot'] = l('Move to Today', 'انقل إلى اليوم');
        data['od_id_$slot'] = '${task.id}';
        data['od_high_$slot'] = high ? 1 : 0;
      } else {
        data['od_title_$slot'] = '';
      }
    }

    return data;
  }

  static bool _isToday(DateTime value, DateTime now) =>
      value.year == now.year && value.month == now.month && value.day == now.day;

  static int _importanceRank(TaskImportance importance) => switch (importance) {
    TaskImportance.superNecessary => 2,
    TaskImportance.necessary => 1,
    TaskImportance.normal => 0,
  };

  static String _importanceKey(TaskImportance importance) => switch (importance) {
    TaskImportance.superNecessary => 'high',
    TaskImportance.necessary => 'important',
    TaskImportance.normal => 'normal',
  };

  static String _importancePill(TaskImportance importance, bool arabic) =>
      switch (importance) {
        TaskImportance.superNecessary => localized(arabic, 'HIGH', 'عالية'),
        TaskImportance.necessary => localized(arabic, 'IMPORTANT', 'مهمة'),
        TaskImportance.normal => localized(arabic, 'NORMAL', 'عادية'),
      };

  /// "9:00" for a fixed task, "9:00 — 10:30" for a range.
  static String _window(Task task) {
    String hm(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (task.scheduleMode == TaskScheduleMode.fixed) return hm(task.remindAt);
    return '${hm(task.remindAt)} — ${hm(task.remindUntil)}';
  }

  static String _taskSub(Task task, bool arabic) {
    final parts = <String>[_window(task)];
    final repeat = _repeatLabel(task, arabic);
    if (repeat.isNotEmpty) parts.add(repeat);
    if (task.category == TaskCategory.learning) {
      parts.add(
        '${localized(arabic, 'Skill', 'مهارة')}: ${task.effectiveSkillProgress}%',
      );
    }
    return parts.join(' · ');
  }

  static String _repeatLabel(Task task, bool arabic) {
    switch (task.repeat) {
      case TaskRepeat.none:
        return '';
      case TaskRepeat.daily:
        return localized(arabic, 'daily', 'يومي');
      case TaskRepeat.weekly:
        return localized(arabic, 'weekly', 'أسبوعي');
      case TaskRepeat.monthly:
        return localized(arabic, 'monthly', 'شهري');
      case TaskRepeat.custom:
        final n = task.customRepeatEvery;
        final (singular, plural) = switch (task.customRepeatUnit) {
          TaskRepeatUnit.days => arabic ? ('يوم', 'أيام') : ('day', 'days'),
          TaskRepeatUnit.weeks => arabic ? ('أسبوع', 'أسابيع') : ('week', 'weeks'),
          TaskRepeatUnit.months => arabic ? ('شهر', 'أشهر') : ('month', 'months'),
        };
        final word = n == 1 ? singular : plural;
        return arabic ? 'كل $n $word' : 'every $n $word';
    }
  }

  static String _habitTitle(HabitItem habit, bool arabic) {
    final title = arabic ? habit.titleAr : habit.titleEn;
    return title.isNotEmpty ? title : (arabic ? habit.titleEn : habit.titleAr);
  }

  static String _monthDay(DateTime date, [bool arabic = false]) {
    if (arabic) {
      const months = [
        'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
        'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
      ];
      return '${date.day} ${months[date.month - 1]}';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}';
  }

  /// "FRIDAY, DECEMBER 25" style label for the Evening Close card.
  static String _dateLabel(DateTime date, bool arabic) {
    if (arabic) {
      const weekdays = [
        'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس',
        'الجمعة', 'السبت', 'الأحد',
      ];
      const months = [
        'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
        'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
      ];
      return '${weekdays[date.weekday - 1]}، ${date.day} ${months[date.month - 1]}';
    }
    const weekdays = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday',
      'Friday', 'Saturday', 'Sunday',
    ];
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return '${weekdays[date.weekday - 1]}, ${months[date.month - 1]} ${date.day}'
        .toUpperCase();
  }

  /// Single-line widget text: collapse whitespace and newlines.
  static String _clean(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();
}
