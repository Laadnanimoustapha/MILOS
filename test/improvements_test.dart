import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:milos/chat_actions.dart';
import 'package:milos/daily_report_service.dart';
import 'package:milos/memory_store.dart';
import 'package:milos/sync_reconciliation.dart';
import 'package:milos/task.dart';

Task _task(int id, String title, {bool done = false, DateTime? updatedAt}) =>
    Task(
      id: id,
      title: title,
      remindAt: DateTime(2026, 12, 4, 9),
      remindUntil: DateTime(2026, 12, 4, 10),
      done: done,
      updatedAt: updatedAt,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'memory deduplicates stable facts and forgets one exact request',
    () async {
      final store = MemoryStore();
      await store.add('Prefers morning workouts');
      await store.add('  prefers   morning workouts ');
      expect(await store.load(), ['Prefers morning workouts']);

      expect(await store.forget('morning workouts'), 1);
      expect(await store.load(), isEmpty);
      expect(await store.forget('unknown fact'), 0);
    },
  );

  test('chat actions validate edits and preserve completed task data', () {
    final original = _task(7, 'Read');
    final actions = parseChatTaskActions(
      '<<ACTIONS_JSON>>[{"action":"update","id":7,"changes":{"title":"Read 10 pages","done":true}}]<<END_ACTIONS_JSON>>',
    );
    expect(actions, hasLength(1));
    final updated = applyChatTaskUpdate(original, actions.single.changes);
    expect(updated.done, isTrue);
    expect(updated.title, 'Read 10 pages');
    expect(Task.fromJson(updated.toJson()).done, isTrue);
    expect(updated.updatedAt, isNotNull);

    expect(
      () => applyChatTaskUpdate(original, {'id': 99}),
      throwsFormatException,
    );
    expect(
      () => applyChatTaskUpdate(original, {
        'remindUntil': original.remindAt.toIso8601String(),
      }),
      throwsFormatException,
    );
  });

  test('task reconciliation uses newest edits, keeps remote additions, and honors deletions', () {
    final older = DateTime.utc(2026, 12, 4, 8);
    final newer = DateTime.utc(2026, 12, 4, 9);
    final deletedAt = DateTime.utc(2026, 12, 4, 10).toIso8601String();
    final merged = reconcileTasks(
      localTasks: [_task(1, 'Done locally', done: true, updatedAt: newer)],
      remoteTasks: [
        _task(1, 'Old remote', updatedAt: older),
        _task(2, 'Remote addition', updatedAt: older),
        _task(3, 'Deleted remotely', updatedAt: older),
      ],
      localDeletions: const {},
      remoteDeletions: {'3': deletedAt},
    );

    expect(merged.tasks.map((task) => task.id), [1, 2]);
    expect(merged.tasks.singleWhere((task) => task.id == 1).done, isTrue);
    expect(
      merged.tasks.singleWhere((task) => task.id == 1).title,
      'Done locally',
    );
    expect(merged.deletedTasks['3'], deletedAt);
  });

  test(
    'day completion fires only on a transition to all ordinary tasks done',
    () {
      final pending = _task(1, 'One');
      final done = pending.copyWith(done: true);
      expect(
        ordinaryDayBecameComplete([pending], [done], DateTime(2026, 12, 4)),
        isTrue,
      );
      expect(
        ordinaryDayBecameComplete([], [done], DateTime(2026, 12, 4)),
        isFalse,
      );
      expect(
        ordinaryDayBecameComplete([done], [done], DateTime(2026, 12, 4)),
        isFalse,
      );
    },
  );

  test('learning skill steps can be edited and completed through validated actions', () {
    final skill = Task(
      id: 4,
      title: 'Learn swimming',
      remindAt: DateTime(2026, 12, 4, 9),
      remindUntil: DateTime(2026, 12, 4, 10),
      category: TaskCategory.learning,
      steps: const ['Breathing', 'Floating'],
      skillSteps: [
        SkillStep(title: 'Breathing', date: DateTime(2026, 12, 4, 9)),
        SkillStep(title: 'Floating', date: DateTime(2026, 12, 6, 9)),
      ],
    );
    final updated = applyChatTaskUpdate(skill, {
      'skillSteps': [
        ...skill.skillSteps.map((step) => step.toJson()),
        {'title': 'Kicking', 'date': '2026-12-08T09:00:00', 'done': false},
      ],
      'steps': ['Breathing', 'Floating', 'Kicking'],
    });
    expect(updated.skillSteps, hasLength(3));
    final completed = applyChatTaskUpdate(updated, {
      'completedSteps': [0],
      'skillSteps': [
        updated.skillSteps[0].copyWith(done: true).toJson(),
        ...updated.skillSteps.skip(1).map((step) => step.toJson()),
      ],
      'skillProgress': 33,
    });
    expect(completed.effectiveSkillProgress, 33);
  });

  test(
    'daily report settings reject invalid time and retain timezone',
    () async {
      SharedPreferences.setMockInitialValues({
        DailyReportService.settingsKey: jsonEncode({
          'enabled': false,
          'time': '20:00',
          'timezone': 'Africa/Casablanca',
        }),
      });
      expect(
        () => DailyReportService.saveSettings(enabled: true, time: '25:00'),
        throwsFormatException,
      );
      final settings = await DailyReportService.loadSettings();
      expect(settings['timezone'], 'Africa/Casablanca');
    },
  );
}
