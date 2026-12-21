// TEMPORARY debug probe — deleted after capturing exception messages.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:milos/main.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('probe login', (tester) async {
    SharedPreferences.setMockInitialValues({'milos.language.v1': 'en'});
    final sections = <String>[];
    await tester.pumpWidget(const MilosApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    Object? e;
    while ((e = tester.takeException()) != null) {
      sections.add('INIT: $e');
    }
    try {
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    } catch (err) {
      sections.add('SETTLE-THREW: $err');
    }
    while ((e = tester.takeException()) != null) {
      sections.add('POST-SETTLE: $e');
    }
    expect(sections, isEmpty, reason: 'LOGIN PROBE >>>\n${sections.join('\n~~~~\n')}');
  });

  testWidgets('probe language to today', (tester) async {
    SharedPreferences.setMockInitialValues({
      'milos.auth.token': 'test-jwt',
      'milos.auth.email': 'me@example.com',
    });
    final sections = <String>[];
    await tester.pumpWidget(const MilosApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    Object? e;
    while ((e = tester.takeException()) != null) {
      sections.add('INIT: $e');
    }
    await tester.tap(find.text('العربية'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    while ((e = tester.takeException()) != null) {
      sections.add('AFTER-TAP: $e');
    }
    try {
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    } catch (err) {
      sections.add('SETTLE-THREW: $err');
    }
    while ((e = tester.takeException()) != null) {
      sections.add('POST-SETTLE: $e');
    }
    expect(
      sections,
      isEmpty,
      reason: 'LANG PROBE >>>\n${sections.join('\n~~~~\n')}',
    );
  });
}
