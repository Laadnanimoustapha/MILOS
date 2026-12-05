import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'task.dart';

const _teal = kTeal;
const _ink = kInk;
const _muted = kMuted;
const _paper = kPaper;

String _dateLabel(BuildContext context, DateTime date, bool arabic) =>
    dateLabel(context, date, arabic);

class _PickerButton extends StatelessWidget {
  const _PickerButton({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: _paper,
    borderRadius: BorderRadius.circular(15),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(15),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        child: Row(
          children: [
            Icon(icon, color: _teal, size: 18),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 9,
                        letterSpacing: .8,
                        fontWeight: FontWeight.w800,
                        color: _muted,
                      ),
                    ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class TaskDetailsSheet extends StatefulWidget {
  const TaskDetailsSheet({
    super.key,
    required this.task,
    required this.arabic,
    required this.onDelete,
    this.onUpdate,
    this.onMarkFailed,
  });

  final Task task;
  final bool arabic;
  final VoidCallback onDelete;
  final ValueChanged<Task>? onUpdate;
  final VoidCallback? onMarkFailed;

  @override
  State<TaskDetailsSheet> createState() => _TaskDetailsSheetState();
}

class _TaskDetailsSheetState extends State<TaskDetailsSheet> {
  late Task _task;
  late final TextEditingController _titleController;
  late DateTime _remindAt;
  late DateTime _remindUntil;

  @override
  void initState() {
    super.initState();
    _task = widget.task;
    _titleController = TextEditingController(text: _task.title);
    _remindAt = _task.remindAt;
    _remindUntil = _task.remindUntil;
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _remindAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (date == null) return;
    setState(() {
      _remindAt = DateTime(
        date.year,
        date.month,
        date.day,
        _remindAt.hour,
        _remindAt.minute,
      );
      _remindUntil = DateTime(
        date.year,
        date.month,
        date.day,
        _remindUntil.hour,
        _remindUntil.minute,
      );
    });
  }

  Future<void> _pickTime(bool start) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start ? _remindAt : _remindUntil),
    );
    if (selected == null || !mounted) return;
    final value = DateTime(
      _remindAt.year,
      _remindAt.month,
      _remindAt.day,
      selected.hour,
      selected.minute,
    );
    if (_task.scheduleMode == TaskScheduleMode.range &&
        (start ? !_remindUntil.isAfter(value) : !value.isAfter(_remindAt))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              'The end must be after the start.',
              'يجب أن يكون الانتهاء بعد البداية.',
            ),
          ),
        ),
      );
      return;
    }
    setState(() {
      if (start) {
        _remindAt = value;
        if (_task.scheduleMode == TaskScheduleMode.fixed) _remindUntil = value;
      } else {
        _remindUntil = value;
      }
    });
  }

  void _saveDetails() {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;
    final updated = _task.copyWith(
      title: title,
      remindAt: _remindAt,
      remindUntil: _remindUntil,
      inProgress: false,
    );
    widget.onUpdate?.call(updated);
    Navigator.pop(context);
  }

  String _t(String en, String ar) => widget.arabic ? ar : en;

  Future<void> _editPlan() async {
    final controller = TextEditingController(text: _task.steps.join('\n'));
    final plan = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_t('Edit learning plan', 'تعديل خطة التعلم')),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 4,
          maxLines: 10,
          decoration: InputDecoration(
            hintText: _t('One step per line', 'اكتب كل خطوة في سطر'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              controller.text
                  .split('\n')
                  .map((line) => line.trim())
                  .where((line) => line.isNotEmpty)
                  .toList(),
            ),
            child: Text(_t('Save', 'حفظ')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (plan == null) return;
    final oldSteps = _task.skillSteps;
    final steps = List<SkillStep>.generate(
      plan.length,
      (index) => SkillStep(
        title: plan[index],
        date: index < oldSteps.length
            ? oldSteps[index].date
            : _task.remindAt.add(Duration(days: index * 2)),
        done: index < oldSteps.length && oldSteps[index].done,
      ),
    );
    final completed = <int>[
      for (var i = 0; i < steps.length; i++)
        if (steps[i].done) i,
    ];
    final updated = _task.copyWith(
      steps: plan,
      skillSteps: steps,
      completedSteps: completed,
      skillProgress: steps.isEmpty
          ? 0
          : (completed.length * 100 ~/ steps.length),
      done: steps.isNotEmpty && steps.every((step) => step.done),
    );
    setState(() => _task = updated);
    widget.onUpdate?.call(updated);
  }

  void _toggleStep(int stepIndex) {
    final list = List<int>.from(_task.completedSteps);
    if (list.contains(stepIndex)) {
      list.remove(stepIndex);
    } else {
      list.add(stepIndex);
    }
    var skillSteps = _task.skillSteps;
    var progress = _task.skillProgress;
    if (_task.category == TaskCategory.learning &&
        stepIndex < skillSteps.length) {
      skillSteps = List<SkillStep>.of(skillSteps);
      skillSteps[stepIndex] = skillSteps[stepIndex].copyWith(
        done: list.contains(stepIndex),
      );
      progress = ((list.length / skillSteps.length) * 100).round();
    }
    final updated = _task.copyWith(
      completedSteps: list,
      skillSteps: skillSteps,
      skillProgress: progress,
      done: skillSteps.isNotEmpty && skillSteps.every((step) => step.done),
    );
    setState(() => _task = updated);
    widget.onUpdate?.call(updated);
  }

  void _updateSkillProgress(int val) {
    final updated = _task.copyWith(skillProgress: val);
    setState(() => _task = updated);
    widget.onUpdate?.call(updated);
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final startTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(_remindAt),
    );
    final endTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(_remindUntil),
    );
    final dateStr = _dateLabel(context, _remindAt, widget.arabic);

    return FractionallySizedBox(
      heightFactor: .85,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCE5E2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Text(
                          _t('Task Details', 'تفاصيل المهمة'),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: _ink,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: _t('Save changes', 'حفظ التغييرات'),
                          onPressed: _saveDetails,
                          icon: const Icon(Icons.save_outlined, color: _teal),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _task.done
                                ? const Color(0xFFE8F5F2)
                                : (_task.failed
                                      ? const Color(0xFFFDECEC)
                                      : const Color(0xFFFFF4EC)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _task.done
                                ? _t('Completed', 'مكتملة')
                                : (_task.failed
                                      ? _t('Failed', 'فشلت')
                                      : (_task.inProgress
                                            ? _t('In progress', 'قيد التنفيذ')
                                            : _t('Pending', 'قيد الانتظار'))),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _task.done
                                  ? _teal
                                  : (_task.failed
                                        ? const Color(0xFFE74C3C)
                                        : const Color(0xFFC36E36)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE9EFED)),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _titleController,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                        decoration: InputDecoration(
                          labelText: _t('Title', 'العنوان'),
                          filled: true,
                          fillColor: _paper,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _saveDetails(),
                      ),
                      const SizedBox(height: 18),
                      if (_task.category == TaskCategory.learning) ...[
                        _detailRow(
                          Icons.school_rounded,
                          _t('Category', 'التصنيف'),
                          _t('Skill Learning', 'تعلم مهارة'),
                          color: _teal,
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _t('Skill Mastery', 'إتقان المهارة'),
                              style: const TextStyle(
                                fontSize: 13,
                                color: _muted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              '${_task.effectiveSkillProgress}%',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: _teal,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: _task.effectiveSkillProgress.toDouble(),
                          min: 0,
                          max: 100,
                          divisions: 20,
                          activeColor: _teal,
                          inactiveColor: const Color(0xFFEAF1EF),
                          onChanged: _task.skillSteps.isEmpty
                              ? (val) => _updateSkillProgress(val.round())
                              : null,
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: TextButton.icon(
                            onPressed: _editPlan,
                            icon: const Icon(Icons.edit_outlined, size: 17),
                            label: Text(_t('Edit plan', 'تعديل الخطة')),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      _detailRow(
                        Icons.flag_rounded,
                        _t('Priority', 'الأولوية'),
                        _t(
                          importanceLabels[_task.importance]!,
                          switch (_task.importance) {
                            TaskImportance.normal => 'عادية',
                            TaskImportance.necessary => 'مهمة',
                            TaskImportance.superNecessary => 'مهمة جداً',
                          },
                        ),
                        color: importanceColors[_task.importance],
                      ),
                      const SizedBox(height: 14),
                      _PickerButton(
                        icon: Icons.calendar_today_rounded,
                        title: dateStr,
                        subtitle: _t('DATE', 'التاريخ'),
                        onTap: _pickDate,
                      ),
                      const SizedBox(height: 12),
                      if (_task.scheduleMode == TaskScheduleMode.fixed)
                        _PickerButton(
                          icon: Icons.access_time_rounded,
                          title: startTime,
                          subtitle: _t('TIME', 'الوقت'),
                          onTap: () => _pickTime(true),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _PickerButton(
                                icon: Icons.access_time_rounded,
                                title: startTime,
                                subtitle: _t('FROM', 'من'),
                                onTap: () => _pickTime(true),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _PickerButton(
                                icon: Icons.access_time_rounded,
                                title: endTime,
                                subtitle: _t('UNTIL', 'إلى'),
                                onTap: () => _pickTime(false),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 14),
                      _detailRow(
                        Icons.repeat_rounded,
                        _t('Repeat', 'التكرار'),
                        _repeatText(),
                      ),
                      if (_task.steps.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _t('Steps Checklist', 'خطوات الإنجاز'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                                color: _muted,
                              ),
                            ),
                            Text(
                              '${_task.completedSteps.length}/${_task.steps.length}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _teal,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (var i = 0; i < _task.steps.length; i++) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _toggleStep(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: Checkbox(
                                      value: _task.completedSteps.contains(i),
                                      onChanged: (_) => _toggleStep(i),
                                      activeColor: _teal,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _task.steps[i],
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: _task.completedSteps.contains(i)
                                            ? _muted
                                            : _ink,
                                        decoration:
                                            _task.completedSteps.contains(i)
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE9EFED))),
                ),
                child: Row(
                  children: [
                    if (widget.onMarkFailed != null) ...[
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: widget.onMarkFailed,
                            icon: const Icon(
                              Icons.cancel_outlined,
                              color: Color(0xFFE74C3C),
                            ),
                            label: Text(
                              _t('Failed', 'فشلت'),
                              style: const TextStyle(
                                color: Color(0xFFE74C3C),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFFFAD2CE)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: widget.onDelete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: Color(0xFFC36E36),
                          ),
                          label: Text(
                            _t('Delete', 'حذف'),
                            style: const TextStyle(
                              color: Color(0xFFC36E36),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFFFFD4C2)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(
    IconData icon,
    String label,
    String value, {
    Color? color,
  }) => Row(
    children: [
      Icon(icon, size: 18, color: color ?? _teal),
      const SizedBox(width: 10),
      Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          color: _muted,
          fontWeight: FontWeight.w500,
        ),
      ),
      const Spacer(),
      Text(
        value,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: color ?? _ink,
        ),
      ),
    ],
  );

  String _repeatText() => switch (_task.repeat) {
    TaskRepeat.none => _t('Does not repeat', 'لا يتكرر'),
    TaskRepeat.daily => _t('Daily', 'يومياً'),
    TaskRepeat.weekly => _t('Weekly', 'أسبوعياً'),
    TaskRepeat.monthly => _t('Monthly', 'شهرياً'),
    TaskRepeat.custom => _t(
      'Every ${_task.customRepeatEvery} ${_task.customRepeatUnit.name}',
      'كل ${_task.customRepeatEvery} ${switch (_task.customRepeatUnit) {
        TaskRepeatUnit.days => 'أيام',
        TaskRepeatUnit.weeks => 'أسابيع',
        TaskRepeatUnit.months => 'أشهر',
      }}',
    ),
  };
}
