import 'package:flutter/material.dart';

import 'add_skill_sheet.dart';
import 'app_theme.dart';
import 'task.dart';

const _teal = kTeal;
const _ink = kInk;
const _muted = kMuted;
const _paper = kPaper;

String _localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

String _dateLabel(BuildContext context, DateTime date, bool arabic) =>
    dateLabel(context, date, arabic);

class AddTaskSheet extends StatefulWidget {
  const AddTaskSheet({super.key, required this.arabic});
  final bool arabic;

  @override
  State<AddTaskSheet> createState() => _AddTaskSheetState();
}

class _AddTaskSheetState extends State<AddTaskSheet> {
  final _controller = TextEditingController();
  late DateTime _date;
  late TimeOfDay _from;
  late TimeOfDay _until;
  TaskImportance _importance = TaskImportance.normal;
  int _superReminderIntervalMinutes = 15;
  TaskScheduleMode _scheduleMode = TaskScheduleMode.range;
  TaskRepeat _repeat = TaskRepeat.none;
  int _customRepeatEvery = 1;
  TaskRepeatUnit _customRepeatUnit = TaskRepeatUnit.days;
  TaskCategory _category = TaskCategory.regular;
  bool _showMore = false;
  String? _error;
  bool get _arabic => widget.arabic;
  String _text(String english, String arabic) =>
      _localized(_arabic, english, arabic);

  @override
  void initState() {
    super.initState();
    final nextHour = DateTime.now().add(const Duration(hours: 1));
    _date = DateTime(nextHour.year, nextHour.month, nextHour.day);
    _from = TimeOfDay.fromDateTime(nextHour);
    final endHour = nextHour.hour + 3;
    _until = TimeOfDay(hour: endHour > 23 ? 23 : endHour, minute: 0);
    if (_until.hour == _from.hour) {
      _until = const TimeOfDay(hour: 23, minute: 59);
    }
  }

  DateTime _at(TimeOfDay time) =>
      DateTime(_date.year, _date.month, _date.day, time.hour, time.minute);

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateUtils.dateOnly(DateTime.now()),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (selected != null) setState(() => _date = selected);
  }

  Future<void> _pickTime({required bool start}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await showTimePicker(
      context: context,
      initialTime: start || _scheduleMode == TaskScheduleMode.fixed
          ? _from
          : _until,
    );
    if (selected != null) {
      setState(() {
        if (start) {
          _from = selected;
          if (_scheduleMode == TaskScheduleMode.fixed) _until = selected;
        } else {
          _until = selected;
        }
        _error = null;
      });
    }
    // Prevent keyboard re-opening after time picker closes.
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _save() {
    final title = _controller.text.trim();
    final mode = _showMore ? _scheduleMode : TaskScheduleMode.fixed;
    final from = _showMore
        ? _at(_from)
        : DateTime.now().add(const Duration(hours: 1));
    final until = mode == TaskScheduleMode.fixed ? from : _at(_until);
    if (title.isEmpty) {
      setState(
        () => _error = _text(
          'Give your task a name first.',
          'اكتب اسماً للمهمة أولاً.',
        ),
      );
    } else if (_showMore && !from.isAfter(DateTime.now())) {
      setState(
        () => _error = _text(
          'Choose a reminder time in the future.',
          'اختر وقت تذكير في المستقبل.',
        ),
      );
    } else if (mode == TaskScheduleMode.range && !until.isAfter(from)) {
      setState(
        () => _error = _text(
          'The reminder end must be after its start.',
          'يجب أن يكون وقت انتهاء التذكير بعد وقت بدايته.',
        ),
      );
    } else {
      final intervalMinutes = _scheduleMode == TaskScheduleMode.fixed
          ? 1
          : switch (_importance) {
              TaskImportance.normal => 60,
              TaskImportance.necessary => 30,
              TaskImportance.superNecessary => _superReminderIntervalMinutes,
            };
      final windowMinutes = until.difference(from).inMinutes;
      final reminderCount = mode == TaskScheduleMode.fixed
          ? 1
          : _importance == TaskImportance.superNecessary
          ? windowMinutes ~/ intervalMinutes +
                1 +
                (windowMinutes % intervalMinutes == 0 ? 0 : 1)
          : 2;
      if (reminderCount > 60) {
        setState(
          () => _error = _text(
            'Choose a longer interval or a shorter reminder window (max 60 reminders).',
            'اختر فاصلاً زمنياً أطول أو مدة تذكير أقصر (الحد الأقصى ٦٠ تذكيراً).',
          ),
        );
        return;
      }
      Navigator.pop(
        context,
        Task(
          id: 0,
          title: title,
          remindAt: from,
          remindUntil: until,
          importance: _importance,
          superReminderIntervalMinutes: _superReminderIntervalMinutes,
          scheduleMode: mode,
          repeat: _repeat,
          customRepeatEvery: _customRepeatEvery,
          customRepeatUnit: _customRepeatUnit,
          category: _category,
          skillProgress: 0,
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_category == TaskCategory.learning) {
      return AddSkillSheet(
        arabic: _arabic,
        onBack: () => setState(() => _category = TaskCategory.regular),
      );
    }
    return FractionallySizedBox(
      heightFactor: _showMore ? .92 : .58,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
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
                      const SizedBox(height: 18),
                      Text(
                        _text('Capture it now', 'دوّنها الآن'),
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _text(
                          'Name it now. Scheduling is optional.',
                          'اكتبها الآن، ويمكنك جدولتها لاحقاً.',
                        ),
                        style: TextStyle(fontSize: 13, color: _muted),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ChoiceRow<TaskCategory>(
                          values: TaskCategory.values,
                          selected: _category,
                          labels: [
                            _text('Task', 'مهمة'),
                            _text('Skill', 'مهارة'),
                          ],
                          onSelected: (category) =>
                              setState(() => _category = category),
                        ),
                        const SizedBox(height: 16),
                        _FormLabel(_text('TASK', 'المهمة')),
                        const SizedBox(height: 7),
                        TextField(
                          controller: _controller,
                          autofocus: false,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: _text(
                              'What would you like to do?',
                              'ما الذي ترغب في إنجازه؟',
                            ),
                            filled: true,
                            fillColor: _paper,
                            prefixIcon: const Icon(
                              Icons.edit_outlined,
                              color: _teal,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 17,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onSubmitted: (_) => _save(),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _showMore = !_showMore),
                          icon: Icon(
                            _showMore
                                ? Icons.expand_less_rounded
                                : Icons.tune_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _showMore
                                ? _text('Less options', 'خيارات أقل')
                                : _text('More options', 'خيارات إضافية'),
                          ),
                        ),
                        if (_showMore) ...[
                          const SizedBox(height: 12),
                          _FormLabel(_text('PRIORITY', 'الأولوية')),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: _paper,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                for (final priority in TaskImportance.values)
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Material(
                                        color: _importance == priority
                                            ? const Color(0xFFDDF2ED)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(12),
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          onTap: () => setState(
                                            () => _importance = priority,
                                          ),
                                          child: SizedBox(
                                            height: 48,
                                            child: Center(
                                              child: Text(
                                                switch (priority) {
                                                  TaskImportance.normal =>
                                                    _text('Normal', 'عادية'),
                                                  TaskImportance.necessary =>
                                                    _text('Necessary', 'مهمة'),
                                                  TaskImportance
                                                      .superNecessary =>
                                                    _text(
                                                      'Super\nnecessary',
                                                      'مهمة جداً',
                                                    ),
                                                },
                                                maxLines: 2,
                                                overflow: TextOverflow.clip,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: _importance == priority
                                                      ? _teal
                                                      : _muted,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_importance == TaskImportance.superNecessary &&
                              _scheduleMode == TaskScheduleMode.range) ...[
                            const SizedBox(height: 14),
                            _FormLabel(_text('REMIND ME EVERY', 'ذكّرني كل')),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 7,
                              children: [
                                for (final minutes in superReminderIntervals)
                                  ChoiceChip(
                                    label: Text(
                                      minutes == 60
                                          ? _text('1 hour', 'ساعة واحدة')
                                          : _text(
                                              '$minutes min',
                                              '$minutes دقيقة',
                                            ),
                                    ),
                                    selected:
                                        _superReminderIntervalMinutes ==
                                        minutes,
                                    onSelected: (_) => setState(
                                      () => _superReminderIntervalMinutes =
                                          minutes,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 20),
                          _FormLabel(_text('DATE', 'التاريخ')),
                          const SizedBox(height: 7),
                          _PickerButton(
                            icon: Icons.calendar_today_rounded,
                            title: _dateLabel(context, _date, _arabic),
                            onTap: _pickDate,
                          ),
                          const SizedBox(height: 18),
                          _FormLabel(_text('REMINDER TYPE', 'نوع التذكير')),
                          const SizedBox(height: 7),
                          _ChoiceRow<TaskScheduleMode>(
                            values: TaskScheduleMode.values,
                            selected: _scheduleMode,
                            labels: [
                              _text('Time range', 'فترة زمنية'),
                              _text('One time', 'مرة واحدة'),
                            ],
                            onSelected: (mode) => setState(() {
                              _scheduleMode = mode;
                              if (mode == TaskScheduleMode.fixed) {
                                _until = _from;
                              }
                            }),
                          ),
                          const SizedBox(height: 18),
                          _FormLabel(_text('REPEAT', 'التكرار')),
                          const SizedBox(height: 7),
                          DropdownButtonFormField<TaskRepeat>(
                            initialValue: _repeat,
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: _paper,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            items: [
                              DropdownMenuItem(
                                value: TaskRepeat.none,
                                child: Text(
                                  _text('Does not repeat', 'لا يتكرر'),
                                ),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.daily,
                                child: Text(_text('Every day', 'كل يوم')),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.weekly,
                                child: Text(_text('Every week', 'كل أسبوع')),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.monthly,
                                child: Text(_text('Every month', 'كل شهر')),
                              ),
                              DropdownMenuItem(
                                value: TaskRepeat.custom,
                                child: Text(_text('Custom', 'مخصص')),
                              ),
                            ],
                            onChanged: (repeat) => setState(
                              () => _repeat = repeat ?? TaskRepeat.none,
                            ),
                          ),
                          if (_repeat == TaskRepeat.custom) ...[
                            const SizedBox(height: 9),
                            Row(
                              children: [
                                Text(
                                  _text('Every', 'كل'),
                                  style: const TextStyle(color: _muted),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 68,
                                  child: TextFormField(
                                    initialValue: '$_customRepeatEvery',
                                    keyboardType: TextInputType.number,
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: _paper,
                                      isDense: true,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                    onChanged: (value) => _customRepeatEvery =
                                        (int.tryParse(value) ?? 1)
                                            .clamp(1, 365)
                                            .toInt(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child:
                                      DropdownButtonFormField<TaskRepeatUnit>(
                                        initialValue: _customRepeatUnit,
                                        decoration: InputDecoration(
                                          filled: true,
                                          fillColor: _paper,
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            borderSide: BorderSide.none,
                                          ),
                                        ),
                                        items: [
                                          DropdownMenuItem(
                                            value: TaskRepeatUnit.days,
                                            child: Text(_text('days', 'أيام')),
                                          ),
                                          DropdownMenuItem(
                                            value: TaskRepeatUnit.weeks,
                                            child: Text(
                                              _text('weeks', 'أسابيع'),
                                            ),
                                          ),
                                          DropdownMenuItem(
                                            value: TaskRepeatUnit.months,
                                            child: Text(
                                              _text('months', 'أشهر'),
                                            ),
                                          ),
                                        ],
                                        onChanged: (unit) => setState(
                                          () => _customRepeatUnit =
                                              unit ?? TaskRepeatUnit.days,
                                        ),
                                      ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 18),
                          _FormLabel(
                            _scheduleMode == TaskScheduleMode.fixed
                                ? _text('REMIND ME AT', 'ذكّرني عند')
                                : _text('REMINDER WINDOW', 'فترة التذكير'),
                          ),
                          const SizedBox(height: 7),
                          if (_scheduleMode == TaskScheduleMode.range)
                            Row(
                              children: [
                                Expanded(
                                  child: _PickerButton(
                                    icon: Icons.notifications_active_outlined,
                                    title: _from.format(context),
                                    subtitle: _text('FROM', 'من'),
                                    onTap: () => _pickTime(start: true),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 17,
                                    color: _muted,
                                  ),
                                ),
                                Expanded(
                                  child: _PickerButton(
                                    icon: Icons.notifications_none_rounded,
                                    title: _until.format(context),
                                    subtitle: _text('UNTIL', 'إلى'),
                                    onTap: () => _pickTime(start: false),
                                  ),
                                ),
                              ],
                            )
                          else
                            _PickerButton(
                              icon: Icons.notifications_active_outlined,
                              title: _from.format(context),
                              onTap: () => _pickTime(start: true),
                            ),
                          const SizedBox(height: 10),
                          if (_scheduleMode == TaskScheduleMode.range)
                            Row(
                              children: [
                                const Icon(
                                  Icons.repeat_rounded,
                                  size: 16,
                                  color: _teal,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    '${_intervalDescription()} · ${_text('final reminder at', 'آخر تذكير عند')} ${_until.format(context)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: _muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: const TextStyle(
                              color: Color(0xFFB54141),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(top: BorderSide(color: Color(0xFFE9EFED))),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(_text('Save task', 'حفظ المهمة')),
                      style: FilledButton.styleFrom(
                        backgroundColor: _teal,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _intervalDescription() => switch (_importance) {
    TaskImportance.normal => _text(
      'Start and finish only',
      'عند البداية والنهاية فقط',
    ),
    TaskImportance.necessary => _text(
      'Start and finish only',
      'عند البداية والنهاية فقط',
    ),
    TaskImportance.superNecessary => _text(
      'Every ${_superReminderIntervalMinutes == 60 ? 'hour' : '$_superReminderIntervalMinutes minutes'}',
      _superReminderIntervalMinutes == 60
          ? 'كل ساعة'
          : 'كل $_superReminderIntervalMinutes دقيقة',
    ),
  };
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.values,
    required this.selected,
    required this.labels,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final List<String> labels;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: _paper,
      borderRadius: BorderRadius.circular(15),
    ),
    child: Row(
      children: [
        for (var index = 0; index < values.length; index++)
          Expanded(
            child: Material(
              color: selected == values[index]
                  ? const Color(0xFFDDF2ED)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onSelected(values[index]),
                child: SizedBox(
                  height: 42,
                  child: Center(
                    child: Text(
                      labels[index],
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected == values[index] ? _teal : _muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _FormLabel extends StatelessWidget {
  const _FormLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 10,
      letterSpacing: 1.1,
      fontWeight: FontWeight.w800,
      color: _muted,
    ),
  );
}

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
