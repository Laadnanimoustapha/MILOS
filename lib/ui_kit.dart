import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Shared building blocks for every screen. Pages compose these instead of
/// re-declaring cards, headers and empty states, so the product reads as one
/// system. Zero dependencies — Flutter SDK widgets only.

/// White working surface with a hairline border and soft corners.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
    this.radius = AppRadius.lg,
    this.borderColor = kBorder,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;
  final Color borderColor;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: color ?? kWhite,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor),
    ),
    child: child,
  );
}

/// Consistent screen heading: display title plus a muted one-line subtitle.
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

/// Section heading inside a page, with an optional trailing action.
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
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.section,
          ),
        ),
        if (trailing case final trailing?) trailing,
      ],
    ),
  );
}

/// Quiet empty state: icon in a tinted circle, title, and helper line.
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
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
            color: kTealSoft,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 26, color: kTeal),
        ),
        const SizedBox(height: Gap.lg),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: kInk,
          ),
        ),
        const SizedBox(height: Gap.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, height: 1.45, color: kMuted),
        ),
        if (action case final action?) ...[
          const SizedBox(height: Gap.lg),
          action,
        ],
      ],
    ),
  );
}

/// Small pill badge for counts and statuses.
class AppPill extends StatelessWidget {
  const AppPill({
    super.key,
    required this.child,
    this.background = kTealSoft,
    this.foreground = kTeal,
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
        color: foreground,
      ),
      child: child,
    ),
  );
}
