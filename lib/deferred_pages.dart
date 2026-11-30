import 'dart:async';

import 'package:flutter/material.dart';

import 'app_language.dart';
import 'dashboard_page.dart' deferred as dashboard;
import 'task.dart';

export 'app_language.dart' show LanguageSettingsPage;

/// Deferred wrappers for rarely-opened, code-heavy pages. The underlying
/// library only loads on first navigation, keeping startup work minimal.

class DashboardPageDeferred extends StatefulWidget {
  const DashboardPageDeferred({
    super.key,
    required this.arabic,
    required this.addTasksCallback,
  });
  final bool arabic;
  final Future<void> Function(List<Task> tasks) addTasksCallback;

  @override
  State<DashboardPageDeferred> createState() => _DashboardPageDeferredState();
}

class _DashboardPageDeferredState extends State<DashboardPageDeferred> {
  Future<void>? _loader;

  @override
  void initState() {
    super.initState();
    _loader = dashboard.loadLibrary();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _loader,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      }
      if (snapshot.hasError) {
        return Scaffold(body: Center(child: Text('${snapshot.error}')));
      }
      return dashboard.DashboardPage(
        arabic: widget.arabic,
        addTasksCallback: widget.addTasksCallback,
      );
    },
  );
}

/// LanguageSettingsPage lives in app_language.dart, which must be eagerly
/// imported for the AppLanguage enum, so it cannot be deferred separately.
/// It is only reachable from the settings button and is small.
typedef LanguageSettingsPageBuilder = LanguageSettingsPage Function({
  required AppLanguage selected,
  required ValueChanged<AppLanguage> onSelected,
  VoidCallback? onDataCleared,
  VoidCallback? onLoggedOut,
});

class LanguageSettingsPageDeferred extends StatelessWidget {
  const LanguageSettingsPageDeferred({
    super.key,
    required this.selected,
    required this.onSelected,
    this.onDataCleared,
    this.onLoggedOut,
  });
  final AppLanguage selected;
  final ValueChanged<AppLanguage> onSelected;
  final VoidCallback? onDataCleared;
  final VoidCallback? onLoggedOut;

  @override
  Widget build(BuildContext context) => LanguageSettingsPage(
    selected: selected,
    onSelected: onSelected,
    onDataCleared: onDataCleared,
    onLoggedOut: onLoggedOut,
  );
}
