import 'package:flutter/material.dart';

import 'app_theme.dart';

/// The app mark used on the first-run and sign-in screens.
class AuthLogo extends StatelessWidget {
  const AuthLogo({super.key, this.size = 68});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: kInk,
      shape: BoxShape.circle,
      border: Border.all(color: const Color(0x40FFFFFF), width: 1.5),
    ),
    child: ClipOval(
      child: Image.asset(
        'assets/images/milos_logo.webp',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => Icon(
          Icons.auto_awesome_rounded,
          color: kTeal,
          size: size * 0.42,
        ),
      ),
    ),
  );
}

/// Shared dark header for the authentication flow.
///
/// The geometry is deliberately flat and clipped to the panel: the ink,
/// teal, and amber shapes provide visual interest without adding shadows.
class AuthHero extends StatelessWidget {
  const AuthHero({
    super.key,
    required this.title,
    required this.subtitle,
    required this.topInset,
    this.subtitleDirection = TextDirection.ltr,
    this.arabicTitle = false,
  });

  final String title;
  final String subtitle;
  final double topInset;
  final TextDirection subtitleDirection;
  final bool arabicTitle;

  @override
  Widget build(BuildContext context) {
    final titleDirection = arabicTitle ? TextDirection.rtl : TextDirection.ltr;

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sheet),
      child: Container(
        color: kInk,
        padding: EdgeInsets.fromLTRB(24, topInset + 24, 24, 30),
        child: Stack(
          clipBehavior: Clip.antiAlias,
          children: [
            Positioned(
              top: -54,
              right: -42,
              child: Container(
                width: 168,
                height: 168,
                decoration: const BoxDecoration(
                  color: Color(0x2618BFAE),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              left: -34,
              bottom: -58,
              child: Container(
                width: 132,
                height: 132,
                decoration: const BoxDecoration(
                  color: Color(0x33E8951E),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: Column(
                children: [
                  const AuthLogo(),
                  const SizedBox(height: 14),
                  const Text(
                    'MILOS',
                    style: TextStyle(
                      color: kTeal,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2.4,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    textDirection: titleDirection,
                    style: TextStyle(
                      color: kWhite,
                      fontSize: 30,
                      height: 1.12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: arabicTitle ? 0.0 : -1.0,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    textDirection: subtitleDirection,
                    style: const TextStyle(
                      color: kOnDark,
                      fontSize: 14,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A centered, scrollable canvas shared by the two first-run screens.
///
/// Keeping the layout in one place gives both screens the same margins and
/// prevents the form from becoming cramped on small phones.
class AuthLayout extends StatelessWidget {
  const AuthLayout({super.key, required this.hero, required this.form});

  final Widget hero;
  final Widget form;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: kPaper,
    body: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [hero, const SizedBox(height: 20), form],
            ),
          ),
        ),
      ),
    ),
  );
}
