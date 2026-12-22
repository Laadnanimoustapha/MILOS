import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Shared building blocks for every screen — NIMOS calm-paper language:
/// flat surfaces on the canvas, hairline separators, sage labels. Zero
/// dependencies — Flutter SDK widgets only.

/// Content surface that sits ON the paper: warm fill, hairline border, small
/// radius, never a shadow (designe.md: hierarchy comes from whitespace).
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
    this.radius = AppRadius.lg,
    this.borderColor = kBorder,
    this.flat = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;

  /// Hairline color; pass null for a borderless (pure whitespace) card.
  final Color? borderColor;

  /// Kept for call-site compatibility — cards are always flat now.
  final bool flat;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: color ?? kPaper,
      borderRadius: BorderRadius.circular(radius),
      border: borderColor == null ? null : Border.all(color: borderColor!),
    ),
    child: child,
  );
}

/// Screen heading: quiet page title + muted subtitle. No decorative bars —
/// the calm direction earns hierarchy from type alone.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.pageTitle),
            const SizedBox(height: Gap.xs),
            Text(subtitle, style: AppText.caption),
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: Gap.md), trailing!],
    ],
  );
}

/// Section heading: sage UPPERCASE tracked label — the signature NIMOS
/// marker (Arabic titles are unaffected by upper-casing).
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = EdgeInsets.zero,
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      children: [
        Expanded(
          child: Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.overline.copyWith(color: kTealInk),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Empty state: hairline circle with an outline sage glyph, quiet copy.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => AppCard(
    borderColor: null,
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 58,
          height: 58,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            border: Border.fromBorderSide(BorderSide(color: kBorder)),
          ),
          child: Icon(icon, size: 26, color: kTeal),
        ),
        const SizedBox(height: Gap.lg),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w500,
            letterSpacing: -.1,
            color: kInk,
          ),
        ),
        const SizedBox(height: Gap.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, height: 1.5, color: kMuted),
        ),
        if (action case final action?) ...[
          const SizedBox(height: Gap.lg),
          action,
        ],
      ],
    ),
  );
}

/// Small pill badge for counts and statuses — sage tint on paper.
class AppPill extends StatelessWidget {
  const AppPill({
    super.key,
    required this.child,
    this.background = kTealSoft,
    this.foreground = kTealInk,
    this.padding = const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
  });

  final Widget child;
  final Color background;
  final Color foreground;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    child: DefaultTextStyle(
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: .6,
        color: foreground,
      ),
      child: child,
    ),
  );
}
