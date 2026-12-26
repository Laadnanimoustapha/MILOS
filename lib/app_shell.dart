import 'dart:async';

import 'package:flutter/material.dart';

import 'app_language.dart';
import 'app_theme.dart';
import 'auth_service.dart';
import 'login_page.dart';
import 'reminder_service.dart';
import 'today_page.dart';
import 'home_widgets.dart';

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
    // Fill the home screen widgets on every cold start so they are never
    // showing stale data from the previous session.
    unawaited(HomeWidgets.refreshAll(arabic: _language == AppLanguage.arabic));
  }

  Future<void> _setLanguage(AppLanguage language) async {
    await AppLanguageStore.save(language);
    if (mounted) setState(() => _language = language);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Milos',
    debugShowCheckedModeBanner: false,
    theme: MilosTheme.light(),
    builder: (context, child) => Directionality(
      textDirection: _language == AppLanguage.arabic
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: child!,
    ),
    home: _loadingStartup
        ? const Scaffold(
            body: Center(child: CircularProgressIndicator(color: kTeal)),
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
