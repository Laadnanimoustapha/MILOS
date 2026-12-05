import 'task.dart';

class TaskSyncMerge {
  const TaskSyncMerge(this.tasks, this.deletedTasks);

  final List<Task> tasks;
  final Map<String, String> deletedTasks;
}

DateTime? _time(String? value) =>
    value == null ? null : DateTime.tryParse(value)?.toUtc();

Map<String, String> mergeDeletionTimes(
  Map<String, String> local,
  Map<String, String> remote,
) {
  final merged = <String, String>{...remote};
  for (final entry in local.entries) {
    final localTime = _time(entry.value);
    final remoteTime = _time(merged[entry.key]);
    if (localTime != null &&
        (remoteTime == null || !localTime.isBefore(remoteTime))) {
      merged[entry.key] = entry.value;
    }
  }
  return merged;
}

TaskSyncMerge reconcileTasks({
  required List<Task> localTasks,
  required List<Task> remoteTasks,
  required Map<String, String> localDeletions,
  required Map<String, String> remoteDeletions,
}) {
  final deletions = mergeDeletionTimes(localDeletions, remoteDeletions);
  final byId = <int, Task>{for (final task in remoteTasks) task.id: task};
  for (final local in localTasks) {
    final remote = byId[local.id];
    final localTime = local.updatedAt?.toUtc();
    final remoteTime = remote?.updatedAt?.toUtc();
    if (remote == null ||
        localTime == null ||
        remoteTime == null ||
        !localTime.isBefore(remoteTime)) {
      byId[local.id] = local;
    }
  }

  final tasks = <Task>[];
  for (final entry in byId.entries) {
    final deletedAt = _time(deletions['${entry.key}']);
    final updatedAt = entry.value.updatedAt?.toUtc();
    if (deletedAt != null &&
        (updatedAt == null || !updatedAt.isAfter(deletedAt))) {
      continue;
    }
    tasks.add(entry.value);
  }
  tasks.sort((a, b) => a.id.compareTo(b.id));
  return TaskSyncMerge(tasks, deletions);
}
