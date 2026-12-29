import 'dart:math' show cos, sin;

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'task.dart';

const _teal = kTeal;
const _ink = kInk;
const _muted = kMuted;

String _localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

String _dateLabel(BuildContext context, DateTime date, bool arabic) =>
    dateLabel(context, date, arabic);

/// Animated check-mark checkbox for marking tasks done.
class AnimatedDoneCheckbox extends StatefulWidget {
  const AnimatedDoneCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    required this.color,
  });
  final bool value;
  final ValueChanged<bool?> onChanged;
  final Color color;

  @override
  State<AnimatedDoneCheckbox> createState() => _AnimatedDoneCheckboxState();
}

class _AnimatedDoneCheckboxState extends State<AnimatedDoneCheckbox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _checkAnim;
  late final Animation<double> _burstAnim;
  bool _previousValue = false;

  @override
  void initState() {
    super.initState();
    _previousValue = widget.value;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.85), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.85, end: 1.15), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.15, end: 1.0), weight: 30),
    ]).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _checkAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.25, 0.75, curve: Curves.easeOut),
    );
    _burstAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.35, 1.0, curve: Curves.easeOut),
    );
  }

  @override
  void didUpdateWidget(covariant AnimatedDoneCheckbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_previousValue && widget.value) {
      // Task just marked as done - play animation
      _controller.forward(from: 0);
    } else if (_previousValue && !widget.value) {
      // Task un-done - reset quickly
      _controller.reverse();
    }
    _previousValue = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 28,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final isDone = widget.value;
          return Transform.scale(
            scale: _scaleAnim.value,
            child: GestureDetector(
              onTap: () => widget.onChanged(!isDone),
              child: ClipRect(
              child: CustomPaint(
                painter: _CheckboxPainter(
                  progress: _controller.value,
                  checkProgress: _checkAnim.value,
                  burstProgress: _burstAnim.value,
                  isDone: isDone,
                  color: widget.color,
                  borderColor: kBorder,
                ),
                size: const Size(28, 28),
              ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CheckboxPainter extends CustomPainter {
  _CheckboxPainter({
    required this.progress,
    required this.checkProgress,
    required this.burstProgress,
    required this.isDone,
    required this.color,
    required this.borderColor,
  });
  final double progress;
  final double checkProgress;
  final double burstProgress;
  final bool isDone;
  final Color color;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    // Burst particles (subtle celebration)
    if (burstProgress > 0) {
      final burstPaint = Paint()
        ..color = color.withValues(alpha: (1.0 - burstProgress) * 0.6)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 6; i++) {
        final angle = (i * 60) * 3.14159 / 180;
        final startRadius = radius * 0.8;
        final endRadius = radius * (0.8 + 0.4 * burstProgress);
        final start =
            center + Offset(startRadius * cos(angle), startRadius * sin(angle));
        final end =
            center + Offset(endRadius * cos(angle), endRadius * sin(angle));
        canvas.drawLine(start, end, burstPaint);
      }
    }

    // Background circle fill when done
    if (progress > 0) {
      final fillPaint = Paint()..color = color.withValues(alpha: progress);
      canvas.drawCircle(center, radius - 1, fillPaint);
    }

    // Border
    paint.color = isDone ? color : borderColor;
    canvas.drawCircle(center, radius - 1, paint);

    // Checkmark
    if (checkProgress > 0) {
      final checkPaint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final checkLength = radius * 0.55;
      final start = center + Offset(-checkLength * 0.35, 0);
      final mid = center + Offset(-checkLength * 0.05, checkLength * 0.3);
      final end = center + Offset(checkLength * 0.5, -checkLength * 0.35);

      final path = Path();
      path.moveTo(start.dx, start.dy);
      path.lineTo(mid.dx, mid.dy);
      path.lineTo(end.dx, end.dy);

      final metrics = path.computeMetrics();
      for (final metric in metrics) {
        final length = metric.length * checkProgress;
        final extracted = metric.extractPath(0, length);
        canvas.drawPath(extracted, checkPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckboxPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.checkProgress != checkProgress ||
      oldDelegate.burstProgress != burstProgress ||
      oldDelegate.isDone != isDone;
}

class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.arabic,
    required this.onTap,
    required this.onChanged,
    required this.onRemindTomorrow,
    required this.onDelete,
    required this.onMarkFailed,
    this.isFocusNext = false,
  });
  final Task task;
  final bool arabic;
  final VoidCallback onTap;
  final ValueChanged<bool?> onChanged;
  final VoidCallback onRemindTomorrow;
  final VoidCallback onDelete;
  final VoidCallback onMarkFailed;
  final bool isFocusNext;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final startTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(task.remindAt),
    );
    final reminderTime = task.scheduleMode == TaskScheduleMode.fixed
        ? '${_dateLabel(context, task.remindAt, arabic)} · ${_localized(arabic, 'at', 'عند')} $startTime${_repeatLabel(task)}'
        : '${_dateLabel(context, task.remindAt, arabic)} · $startTime'
              '–${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(task.remindUntil))}${_repeatLabel(task)}';

    return Material(
      color: kWhite,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(
              color: isFocusNext ? _teal.withValues(alpha: 0.7) : kBorder,
              width: isFocusNext ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              if (isFocusNext)
                Container(
                  width: 4,
                  height: 44,
                  margin: const EdgeInsetsDirectional.only(end: 10),
                  decoration: const BoxDecoration(
                    color: kTeal,
                    borderRadius: BorderRadius.all(Radius.circular(999)),
                  ),
                ),
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: task.done ? kTealSoft : kPaper,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AnimatedDoneCheckbox(
                    value: task.done,
                    onChanged: onChanged,
                    color: _teal,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.2,
                        color: task.done ? _muted : _ink,
                        decoration: task.done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (task.category == TaskCategory.learning) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: const BoxDecoration(
                              color: kTealSoft,
                              borderRadius: BorderRadius.all(
                                Radius.circular(999),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.school_outlined,
                                  size: 12,
                                  color: kTealInk,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${_localized(arabic, "Skill: ", "مهارة: ")}${task.skillProgress}%',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: kTealInk,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: importanceColors[task.importance]!
                                .withValues(alpha: 0.12),
                            borderRadius: const BorderRadius.all(
                              Radius.circular(AppRadius.pill),
                            ),
                          ),
                          child: Text(
                            _localized(
                              arabic,
                              importanceLabels[task.importance]!,
                              switch (task.importance) {
                                TaskImportance.normal => 'عادية',
                                TaskImportance.necessary => 'مهمة',
                                TaskImportance.superNecessary => 'مهمة جداً',
                              },
                            ),
                            style: TextStyle(
                              fontSize: 9,
                              letterSpacing: .5,
                              fontWeight: FontWeight.w700,
                              color: importanceColors[task.importance]!,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.schedule_rounded,
                          size: 12,
                          color: _muted,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            reminderTime,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, color: _muted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              PopupMenuButton<String>(
                tooltip: _localized(arabic, 'Task options', 'خيارات المهمة'),
                icon: const Icon(
                  Icons.more_vert_rounded,
                  size: 19,
                  color: kMuted,
                ),
                onSelected: (value) {
                  if (value == 'tomorrow') onRemindTomorrow();
                  if (value == 'details') onTap();
                  if (value == 'delete') onDelete();
                  if (value == 'failed') onMarkFailed();
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'details',
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: _teal,
                        ),
                        const SizedBox(width: 9),
                        Text(_localized(arabic, 'Details', 'التفاصيل')),
                      ],
                    ),
                  ),
                  if (!task.done)
                    PopupMenuItem<String>(
                      value: 'tomorrow',
                      child: Row(
                        children: [
                          const Icon(
                            Icons.event_repeat_rounded,
                            size: 18,
                            color: _teal,
                          ),
                          const SizedBox(width: 9),
                          Text(
                            _localized(
                              arabic,
                              'Remind tomorrow',
                              'ذكّرني غداً',
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!task.done)
                    PopupMenuItem<String>(
                      value: 'failed',
                      child: Row(
                        children: [
                          const Icon(
                            Icons.cancel_outlined,
                            size: 18,
                            color: kDanger,
                          ),
                          const SizedBox(width: 9),
                          Text(
                            _localized(
                              arabic,
                              'Mark as Failed',
                              'وضع علامة فاشل',
                            ),
                            style: const TextStyle(color: kDanger),
                          ),
                        ],
                      ),
                    ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: [
                        const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: Color(0xFFC36E36),
                        ),
                        const SizedBox(width: 9),
                        Text(
                          _localized(arabic, 'Delete', 'حذف'),
                          style: const TextStyle(color: Color(0xFFC36E36)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _repeatLabel(Task task) => switch (task.repeat) {
    TaskRepeat.none => '',
    TaskRepeat.daily => _localized(arabic, ' · Daily', ' · يومياً'),
    TaskRepeat.weekly => _localized(arabic, ' · Weekly', ' · أسبوعياً'),
    TaskRepeat.monthly => _localized(arabic, ' · Monthly', ' · شهرياً'),
    TaskRepeat.custom => _localized(
      arabic,
      ' · Every ${task.customRepeatEvery} ${task.customRepeatUnit.name}',
      ' · كل ${task.customRepeatEvery} ${switch (task.customRepeatUnit) {
        TaskRepeatUnit.days => 'أيام',
        TaskRepeatUnit.weeks => 'أسابيع',
        TaskRepeatUnit.months => 'أشهر',
      }}',
    ),
  };
}

class DateSectionHeader extends StatelessWidget {
  const DateSectionHeader({
    super.key,
    required this.title,
    required this.count,
    this.showDivider = true,
    this.accentColor,
    this.onRollover,
    this.rolloverLabel,
  });

  final String title;
  final int count;
  final bool showDivider;
  final Color? accentColor;
  final VoidCallback? onRollover;
  final String? rolloverLabel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: showDivider ? 20.0 : 8.0, bottom: 12.0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showDivider)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Divider(height: 1, thickness: 1, color: kBorder),
          ),
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: -.1,
                color: accentColor ?? _ink,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: (accentColor ?? _teal).withValues(alpha: 0.14),
                borderRadius: const BorderRadius.all(Radius.circular(999)),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: accentColor ?? _teal,
                ),
              ),
            ),
            if (onRollover != null) ...[
              const Spacer(),
              GestureDetector(
                onTap: onRollover,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF4EC),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.redo_rounded,
                        size: 12,
                        color: Color(0xFFC36E36),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        rolloverLabel ?? 'Move to Today',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFC36E36),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    ),
  );
}
