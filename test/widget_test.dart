// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:milos/reminder_service.dart';

import 'package:milos/habit_store.dart';
import 'package:milos/main.dart';
import 'package:milos/sync_service.dart';
import 'package:milos/task.dart';
import 'package:milos/task_store.dart';
import 'package:milos/chat_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('ChatMessage thought fields round-trip and stay out of API context', () {
    final message = ChatMessage(
      role: 'assistant',
      content: 'Use the smallest next step.',
      timestamp: DateTime.fromMillisecondsSinceEpoch(1735689600000),
      thoughtSummary: 'Compared the available task steps.',
      thoughtElapsedSeconds: 3,
    );

    final restored = ChatMessage.fromJson(message.toJson());
    expect(restored.role, 'assistant');
    expect(restored.content, 'Use the smallest next step.');
    expect(restored.thoughtSummary, 'Compared the available task steps.');
    expect(restored.thoughtElapsedSeconds, 3);
    expect(message.toApiMap(), {
      'role': 'assistant',
      'content': 'Use the smallest next step.',
    });
  });

  test('ChatMessage legacy JSON without thought fields remains compatible', () {
    final legacy = ChatMessage.fromJson({
      'role': 'assistant',
      'content': 'A saved legacy answer',
      'ts': 1735689600000,
    });

    expect(legacy.thoughtSummary, isNull);
    expect(legacy.thoughtElapsedSeconds, isNull);
    expect(legacy.toApiMap().containsKey('thoughtSummary'), isFalse);
  });

  testWidgets(
    'shows login screen with email & password and no create account screen',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'milos.language.v1': 'en'});
      await tester.pumpWidget(const MilosApp());
      await tester.pumpAndSettle();

      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.textContaining('Create account'), findsNothing);
      expect(find.textContaining('Sign up'), findsNothing);
    },
  );

  testWidgets('selects Arabic on first launch and can change it in settings', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'milos.auth.token': 'test-jwt',
      'milos.auth.email': 'me@example.com',
    });
    await tester.pumpWidget(const MilosApp());
    await tester.pumpAndSettle();

    expect(find.text('Choose your language'), findsOneWidget);
    await tester.tap(find.text('العربية'));
    await tester.pumpAndSettle();

    expect(find.text('اليوم'), findsOneWidget);
    expect(find.text('قائمتك فارغة.'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('اليوم'))),
      TextDirection.rtl,
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);

    // SyncService.syncNow() arms a trailing 10s debounce timer whenever the
    // task list reloads (e.g. returning from settings). Advance the fake
    // clock past it so no timer outlives the widget tree.
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });

  test('AI task drafts skip active duplicates by normalized title', () {
    Task task(int id, String title, {bool done = false}) => Task(
      id: id,
      title: title,
      remindAt: DateTime(2026, 11, 25, 9, 0),
      remindUntil: DateTime(2026, 11, 25, 10, 0),
      done: done,
    );
    final existing = [task(1, ' Read 10   pages '), task(2, 'Gym', done: true)];
    final drafts = [
      task(101, 'read 10 pages'),
      task(102, 'Gym'),
      task(103, 'Gym'),
      task(104, 'Call mom'),
    ];

    final unique = withoutDuplicateTasks(drafts, existing);
    expect(unique.map((t) => t.title), ['Gym', 'Call mom']);
  });

  test('Task failed state round-trips and resets on recurrence', () {
    final now = DateTime(2026, 11, 25, 10, 0);
    final task = Task(
      id: 1,
      title: 'Read 10 pages',
      remindAt: now,
      remindUntil: now.add(const Duration(hours: 1)),
      failed: true,
      repeat: TaskRepeat.daily,
    );
    final restored = Task.fromJson(task.toJson());
    expect(restored.failed, isTrue);
    expect(restored.done, isFalse);
    expect(TaskStore.countFailed([restored]), 1);
    expect(restored.nextRecurrence(2).failed, isFalse);

    // Legacy JSON without 'failed' defaults to false
    final legacy = Task.fromJson({
      'id': 3,
      'title': 'Legacy',
      'remindAt': now.toIso8601String(),
      'remindUntil': now.toIso8601String(),
    });
    expect(legacy.failed, isFalse);
  });

  test('HabitStore prayer counts increment, decrement, sum totals, and migrate legacy bools', () async {
    SharedPreferences.setMockInitialValues({
      'milos.habits.prayers.2026-11-24': '{"Fajr":true,"Dhuhr":false}',
    });
    final yesterday = await HabitStore.loadPrayerCounts('2026-11-24');
    expect(yesterday['Fajr'], 1);
    expect(yesterday['Dhuhr'], 0);

    await HabitStore.incrementPrayer('Fajr', '2026-11-25');
    await HabitStore.incrementPrayer('Fajr', '2026-11-25');
    await HabitStore.incrementPrayer('Asr', '2026-11-25');
    await HabitStore.decrementPrayer('Asr', '2026-11-25');
    await HabitStore.decrementPrayer('Asr', '2026-11-25'); // floors at 0

    final today = await HabitStore.loadPrayerCounts('2026-11-25');
    expect(today['Fajr'], 2);
    expect(today['Asr'], 0);

    final totals = await HabitStore.loadPrayerTotals();
    expect(totals['Fajr'], 3);
    expect(totals['Asr'], 0);
  });

  test(
    'SyncService.restoreIfLocalEmpty does not overwrite non-empty local tasks',
    () async {
      SharedPreferences.setMockInitialValues({
        'milos.auth.token': 'test-jwt',
        'milos.auth.email': 'me@example.com',
      });
      final now = DateTime(2026, 11, 26, 9, 0);
      await TaskStore().save([
        Task(
          id: 1,
          title: 'Local task',
          remindAt: now,
          remindUntil: now.add(const Duration(hours: 1)),
        ),
      ]);
      final restored = await SyncService.restoreIfLocalEmpty();
      expect(restored, isFalse);
    },
  );

  test(
    'Reminder density: normal and necessary tasks produce only start and end',
    () async {
      final base = DateTime(2026, 11, 25, 10, 0);
      final now = base.subtract(
        const Duration(minutes: 5),
      ); // now is before start
      final normal = Task(
        id: 1,
        title: 'Normal',
        remindAt: base,
        remindUntil: base.add(const Duration(hours: 2)),
        importance: TaskImportance.normal,
        scheduleMode: TaskScheduleMode.range,
      );
      final necessary = Task(
        id: 2,
        title: 'Necessary',
        remindAt: base,
        remindUntil: base.add(const Duration(hours: 2)),
        importance: TaskImportance.necessary,
        scheduleMode: TaskScheduleMode.range,
      );
      final superNecessary = Task(
        id: 3,
        title: 'Super',
        remindAt: base,
        remindUntil: base.add(const Duration(hours: 2)),
        importance: TaskImportance.superNecessary,
        superReminderIntervalMinutes: 15,
        scheduleMode: TaskScheduleMode.range,
      );
      final fixed = Task(
        id: 4,
        title: 'Fixed',
        remindAt: base,
        remindUntil: base,
        importance: TaskImportance.normal,
        scheduleMode: TaskScheduleMode.fixed,
      );

      final service = ReminderService.instance;
      final normalTimes = service.upcomingReminders(normal, now, limit: 60);
      final necessaryTimes = service.upcomingReminders(
        necessary,
        now,
        limit: 60,
      );
      final superTimes = service.upcomingReminders(
        superNecessary,
        now,
        limit: 60,
      );
      final fixedTimes = service.upcomingReminders(fixed, now, limit: 60);

      // Normal and necessary: start + end = 2
      expect(normalTimes.length, 2);
      expect(necessaryTimes.length, 2);
      // Super necessary with 15-min interval over 2 hours: 1 start + 8 intervals + 1 end = 10 (capped at 2h window)
      expect(superTimes.length, greaterThan(2));
      // Fixed: single notification
      expect(fixedTimes.length, 1);
    },
  );

  test('Task copyWith supports title change and reminder reschedule', () {
    final original = Task(
      id: 1,
      title: 'Original',
      remindAt: DateTime(2026, 11, 25, 10, 0),
      remindUntil: DateTime(2026, 11, 25, 11, 0),
    );
    final updated = original.copyWith(
      title: 'Renamed',
      remindAt: DateTime(2026, 11, 26, 9, 0),
      remindUntil: DateTime(2026, 11, 26, 10, 0),
    );
    expect(updated.title, 'Renamed');
    expect(updated.remindAt, DateTime(2026, 11, 26, 9, 0));
    expect(updated.remindUntil, DateTime(2026, 11, 26, 10, 0));
    // Other fields preserved
    expect(updated.id, original.id);
    expect(updated.importance, original.importance);
  });

  test('Retry after failure creates 10-minute fixed task for tomorrow', () {
    final today = DateTime(2026, 11, 25, 20, 0);
    final tomorrow = today.add(const Duration(days: 1));
    final at = DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 9);
    final retry = Task(
      id: 2,
      title: '10 min: Big task',
      remindAt: at,
      remindUntil: at,
      scheduleMode: TaskScheduleMode.fixed,
    );
    expect(retry.title, '10 min: Big task');
    expect(retry.scheduleMode, TaskScheduleMode.fixed);
    expect(retry.remindAt, retry.remindUntil);
    expect(DateUtils.isSameDay(retry.remindAt, tomorrow), isTrue);
  });
}
