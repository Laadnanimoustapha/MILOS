import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:milos/app_language.dart';
import 'package:milos/task.dart';
import 'package:milos/task_store.dart';
import 'package:milos/today_page.dart';

void main() {
  testWidgets('task list shows its footer after the task rows', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      SharedPreferences.setMockInitialValues({
        'milos.update.last_check':
            '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}',
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();

      final now = DateTime.now();
      await TaskStore().save([
        Task(
          id: 1,
          title: 'Test task',
          remindAt: now.add(const Duration(hours: 1)),
          remindUntil: now.add(const Duration(hours: 2)),
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: TodayPage(
            language: AppLanguage.english,
            onLanguageChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Leave a little room for the unexpected.'),
        300,
        scrollable: find.byType(Scrollable).first,
      );

      expect(
        find.text('Leave a little room for the unexpected.'),
        findsOneWidget,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('default habits do not create task progress for a new account', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      SharedPreferences.setMockInitialValues({
        'milos.update.last_check':
            '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}',
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      await TaskStore().save([]);

      await tester.pumpWidget(
        MaterialApp(
          home: TodayPage(
            language: AppLanguage.english,
            onLanguageChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nothing added yet'), findsOneWidget);
      expect(find.text('0 of 3 done today'), findsNothing);
      expect(find.text('Reading Quran / Book'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'overall total excludes prayers but keeps separate prayer progress',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        SharedPreferences.setMockInitialValues({
          'milos.habits.custom': '[]',
          'milos.habits.prayers.${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}':
              '{"Fajr":1,"Dhuhr":1,"Asr":1,"Maghrib":1,"Isha":1}',
        });
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        final now = DateTime.now();
        final at = DateTime(now.year, now.month, now.day, 8);
        await TaskStore().save([
          Task(
            id: 1,
            title: 'Ordinary task',
            remindAt: at,
            remindUntil: at.add(const Duration(hours: 1)),
          ),
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: TodayPage(
              language: AppLanguage.english,
              onLanguageChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('0 of 1 done today'), findsOneWidget);
        expect(find.text('All five checked'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
