import 'dart:convert';

import 'task.dart';

enum ChatTaskActionType { inspect, update, delete }

class ChatTaskAction {
  const ChatTaskAction(this.type, this.id, [this.changes = const {}]);

  final ChatTaskActionType type;
  final int id;
  final Map<String, dynamic> changes;
}

const _actionBlock = '<<ACTIONS_JSON>>';
const _endActionBlock = '<<END_ACTIONS_JSON>>';
const _editableFields = <String>{
  'title',
  'done',
  'failed',
  'importance',
  'superReminderIntervalMinutes',
  'scheduleMode',
  'repeat',
  'customRepeatEvery',
  'customRepeatUnit',
  'remindAt',
  'remindUntil',
  'steps',
  'completedSteps',
  'skillSteps',
  'inProgress',
  'category',
  'skillProgress',
  'nudge',
  'finishNudge',
};

List<ChatTaskAction> parseChatTaskActions(String reply) {
  final match = RegExp(r'<<ACTIONS_JSON>>\s*([\s\S]*?)\s*<<END_ACTIONS_JSON>>')
      .firstMatch(reply);
  if (match == null) return const [];
  try {
    final decoded = jsonDecode(match.group(1)!);
    if (decoded is! List) return const [];
    final actions = <ChatTaskAction>[];
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] as num?)?.toInt();
      final type = ChatTaskActionType.values.where(
        (value) => value.name == item['action'],
      );
      if (id == null || id <= 0 || type.isEmpty) continue;
      final rawChanges = item['changes'];
      final changes = rawChanges is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawChanges)
          : <String, dynamic>{};
      if (type.single == ChatTaskActionType.update && changes.isEmpty) {
        continue;
      }
      actions.add(ChatTaskAction(type.single, id, changes));
    }
    return actions;
  } catch (_) {
    return const [];
  }
}

Task applyChatTaskUpdate(Task current, Map<String, dynamic> changes) {
  if (changes.keys.any((key) => !_editableFields.contains(key))) {
    throw const FormatException(
      'The action contains an unsupported task field.',
    );
  }
  final json = <String, dynamic>{...current.toJson(), ...changes};
  json['id'] = current.id;
  json.remove('updatedAt');
  final updated = Task.fromJson(json).copyWith();
  if (updated.title.trim().isEmpty) {
    throw const FormatException('Task title cannot be empty.');
  }
  if (updated.scheduleMode == TaskScheduleMode.range &&
      !updated.remindUntil.isAfter(updated.remindAt)) {
    throw const FormatException('Task end must be after its start.');
  }
  if (updated.skillProgress < 0 || updated.skillProgress > 100) {
    throw const FormatException('Skill progress must be between 0 and 100.');
  }
  return updated;
}

String stripChatActionBlocks(String reply) => reply
    .replaceAll(RegExp('$_actionBlock[\\s\\S]*?$_endActionBlock'), '')
    .trim();

String stripChatMemoryBlocks(String reply) => reply
    .replaceAll(RegExp(r'<<MEMORY>>[\s\S]*?<<END_MEMORY>>'), '')
    .replaceAll(RegExp(r'<<FORGET>>[\s\S]*?<<END_FORGET>>'), '')
    .trim();
