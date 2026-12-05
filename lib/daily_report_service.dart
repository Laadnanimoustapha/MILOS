import 'dart:convert';

import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'chat_store.dart';
import 'dev_log.dart';
import 'reminder_service.dart';
import 'sync_service.dart';

class DailyReportService {
  static const settingsKey = 'milos.daily_report.settings';
  static const _importedKey = 'milos.daily_report.imported';
  static String? lastError;

  static Future<Map<String, dynamic>> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(settingsKey);
    Map<String, dynamic> settings = {};
    if (raw != null) {
      try {
        settings = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
    }
    var timezone = settings['timezone'] as String? ?? '';
    if (timezone.isEmpty) {
      try {
        timezone = (await FlutterTimezone.getLocalTimezone()).identifier;
      } catch (_) {
        timezone = 'UTC';
      }
    }
    return <String, dynamic>{
      'enabled': settings['enabled'] == true,
      'time': settings['time'] as String? ?? '20:00',
      'timezone': timezone,
    };
  }

  static Future<void> saveSettings({
    required bool enabled,
    required String time,
  }) async {
    if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      throw const FormatException('Report time must use 24-hour HH:mm format.');
    }
    final current = await loadSettings();
    final settings = <String, dynamic>{
      'enabled': enabled,
      'time': time,
      'timezone': current['timezone'],
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(settingsKey, jsonEncode(settings));
    await ReminderService.instance.scheduleDailyReport(time, enabled: enabled);
    SyncService.syncNow();
  }

  static Future<int> fetchAndInsertReports() async {
    lastError = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final imported = prefs.getStringList(_importedKey)?.toSet() ?? <String>{};
      final response = await ApiClient.fetchDailyReports();
      final reports = response['reports'] as List? ?? const [];
      final store = ChatStore();
      final sessions = await store.loadSessions();
      var inserted = 0;
      for (final item in reports) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id'] as String? ?? '';
        final date = item['date'] as String? ?? '';
        final content = item['content'] as String? ?? '';
        if (id.isEmpty || imported.contains(id) || content.isEmpty) continue;
        final createdAt = DateTime.fromMillisecondsSinceEpoch(
          item['createdAt'] as int? ?? DateTime.now().millisecondsSinceEpoch,
        );
        final session = ChatSession(
          id: store.nextId(sessions),
          title: 'Daily report — $date',
          model: 'daily-report',
          createdAt: createdAt,
          messages: [
            ChatMessage(
              role: 'assistant',
              content: content,
              timestamp: createdAt,
            ),
          ],
        );
        sessions.add(session);
        imported.add(id);
        inserted++;
      }
      if (inserted > 0) {
        await store.saveSessions(sessions);
        await prefs.setStringList(_importedKey, imported.toList());
      }
      return inserted;
    } catch (error) {
      lastError = '$error';
      debugLog('Daily report fetch failed: $error');
      return 0;
    }
  }
}
