import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Shared building blocks for every screen. Pages compose these instead of
/// re-declaring cards, headers and empty states, so the product reads as one
/// system. Zero dependencies — Flutter SDK widgets only.

/// White working surface that floats on soft shadow (hairline only when a
/// tinted/amber banner explicitly asks for a border).
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
    this.radius = AppRadius.lg,
    this.borderColor,
    this.flat = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;

  /// When set, the card draws this hairline instead of a shadow (banners).
  final Color? borderColor;

  /// Opt out of depth entirely (cards that sit on other cards).
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final shadowed = !flat && borderColor == null;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? kWhite,
        borderRadius: BorderRadius.circular(radius),
        border: borderColor == null ? null : Border.all(color: borderColor!),
        boxShadow: shadowed ? const [kShadowSoft] : null,
      ),
      child: child,
    );
  }
}

/// Screen heading for the redesign: a teal accent bar, a heavy display title
/// and a muted one-line subtitle.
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
      Container(
        width: 5,
        height: 44,
        margin: const EdgeInsetsDirectional.only(end: 14, top: 2),
        decoration: BoxDecoration(
          color: kTeal,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.pageTitle),
            const SizedBox(height: Gap.xs),
            Text(subtitle, style: AppText.caption.copyWith(fontSize: 13)),
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: Gap.md), trailing!],
    ],
  );
}

/// Section heading inside a page: heavy label led by a short teal dash,
/// with an optional trailing action.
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
        Container(
          width: 18,
          height: 5,
          margin: const EdgeInsetsDirectional.only(end: 10, top: 4),
          decoration: BoxDecoration(
            color: kTeal,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.section,
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Empty state for the redesign: inverted ink disc with a teal glyph, heavy
/// title, helper line.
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
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: const BoxDecoration(
            color: kInk,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 28, color: kTeal),
        ),
        const SizedBox(height: Gap.lg),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -.3,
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
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
        fontWeight: FontWeight.w800,
        letterSpacing: .3,
        color: foreground,
      ),
      child: child,
    ),
  );
}
