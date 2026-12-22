import 'package:flutter/material.dart';

import 'app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MilosApp());
}

/// Fresh-slate entry point. The engine (stores, services, AI, sync, auth)
/// lives untouched in lib/ — the UI is being rebuilt from zero around the
/// bold-editorial direction (desinge.md, design/direction2-c.jpg).
class MilosApp extends StatelessWidget {
  const MilosApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Milos',
    debugShowCheckedModeBanner: false,
    theme: MilosTheme.light(),
    home: const _DirectionPreview(),
  );
}

/// Designed placeholder: shows the new design language on first launch while
/// the real screens are rebuilt domain by domain.
class _DirectionPreview extends StatelessWidget {
  const _DirectionPreview();

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final dateLabel =
        '${weekdaysShortEn[now.weekday - 1]}, ${monthsShortEn[now.month - 1]} ${now.day}'
            .toUpperCase();

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: null,
        child: const Icon(Icons.add_rounded, size: 30),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            // Decorative geometry — teal circle, amber triangle, ink block.
            Positioned(
              top: -46,
              right: -40,
              child: Container(
                width: 170,
                height: 170,
                decoration: const BoxDecoration(
                  color: kTeal,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              top: 96,
              right: 44,
              child: Transform.rotate(
                angle: 1.9,
                child: const Icon(
                  Icons.change_history_rounded,
                  size: 74,
                  color: kAmber,
                ),
              ),
            ),
            Positioned(
              top: 210,
              right: -30,
              child: Container(
                width: 120,
                height: 150,
                color: kInk,
              ),
            ),
            // Content.
            ListView(
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 120),
              children: [
                Text(dateLabel, style: AppText.overline),
                const SizedBox(height: 10),
                Text('Today', style: AppText.display),
                const SizedBox(height: 12),
                Text.rich(
                  TextSpan(
                    text: 'A small step forward is still a ',
                    style: AppText.body,
                    children: [
                      TextSpan(
                        text: 'good day.',
                        style: AppText.body.copyWith(
                          color: kTealPressed,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 34),
                // Ink panel preview (dark section of the direction).
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                  decoration: const BoxDecoration(
                    color: kInk,
                    borderRadius: BorderRadius.all(
                      Radius.circular(AppRadius.lg),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Your Tasks',
                              style: AppText.headline.copyWith(
                                color: kWhite,
                              ),
                            ),
                          ),
                          Text(
                            'See All  ›',
                            style: AppText.label.copyWith(color: kTeal),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _mockRow(
                        title: 'Design new feature icons',
                        sub: 'Figma · 2h',
                        pill: 'IN PROGRESS',
                        pillBg: kTealDeep,
                        pillFg: kTeal,
                        done: true,
                      ),
                      const SizedBox(height: 12),
                      _mockRow(
                        title: 'Gym workout',
                        sub: '45 min',
                        pill: 'HEALTH',
                        pillBg: kTealDeep,
                        pillFg: kTeal,
                        done: false,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Real screens rebuild next — Today, Tasks, Habits, Dashboard, Chat, Settings.',
                  style: AppText.caption,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _mockRow({
    required String title,
    required String sub,
    required String pill,
    required Color pillBg,
    required Color pillFg,
    required bool done,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    decoration: const BoxDecoration(
      color: kCard,
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
    ),
    child: Row(
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? kTeal : kCard,
            border: done ? null : Border.all(color: kTeal, width: 2),
          ),
          child: done
              ? const Icon(Icons.check_rounded, size: 16, color: kInk)
              : null,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: kWhite,
                ),
              ),
              const SizedBox(height: 2),
              Text(sub, style: const TextStyle(fontSize: 12, color: kOnDark)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Text(
            pill,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: .8,
              color: pillFg,
            ),
          ),
        ),
      ],
    ),
  );
}
