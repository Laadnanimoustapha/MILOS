import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MilosApp());
}

/// Fresh-slate entry point. The engine (stores, services, AI, sync, auth)
/// lives untouched in lib/ — the UI is being rebuilt from zero.
class MilosApp extends StatelessWidget {
  const MilosApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Milos',
    debugShowCheckedModeBanner: false,
    home: const Scaffold(body: Center(child: Text('Milos — fresh start'))),
  );
}
