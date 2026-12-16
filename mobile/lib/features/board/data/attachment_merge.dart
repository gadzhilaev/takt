import '../../../shared/models/models.dart';

/// File mutations return a fresh task, but never advance the form's edit base.
TaskItem mergeAttachments(TaskItem base, TaskItem response) {
  if (base.id != response.id || base.projectId != response.projectId) {
    throw StateError('Ответ относится к другой задаче');
  }
  return base.copyWith(attachments: response.attachments);
}

Map<String, dynamic> editFields(TaskItem base, TaskItem draft) {
  final oldIds = base.assignees.map((a) => a.id).toSet();
  final ids = draft.assignees.map((a) => a.id).toSet();
  return {
    'expected_updated_at': base.updatedAt,
    if (draft.title != base.title) 'title': draft.title.trim(),
    if ((draft.description ?? '') != (base.description ?? ''))
      'description': draft.description ?? '',
    if (draft.priority != base.priority) 'priority': draft.priority,
    if (draft.statusId != base.statusId) 'status_id': draft.statusId,
    if (ids.length != oldIds.length || !oldIds.containsAll(ids))
      'assignee_ids': ids.toList(),
    if (DateTime.tryParse(draft.dueDate ?? '')?.toUtc() !=
        DateTime.tryParse(base.dueDate ?? '')?.toUtc())
      'due_date': draft.dueDate,
  };
}
