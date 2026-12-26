import 'package:dio/dio.dart';

import '../../../core/api_client.dart';
import '../../../shared/models/models.dart';
import 'attachment_merge.dart';

class BoardRepository {
  BoardRepository(this._api);

  final ApiClient _api;

  /// Tasks assigned to the current user across accessible projects (`mine=true`).
  Future<List<TaskItem>> listMyTasks({bool includeDone = true}) async {
    final tasks = await _tasks({'mine': true, 'include_archived': false});
    if (includeDone) return tasks;
    return tasks.where((t) => !t.isDone).toList();
  }

  Future<List<TaskItem>> _tasks(Map<String, dynamic> filters) async {
    final tasks = <String, TaskItem>{};
    for (var page = 1; ; page++) {
      final result = await _api.dio.get<Map<String, dynamic>>(
        '/api/v1/tasks',
        queryParameters: {...filters, 'page_size': 200, 'page': page},
      );
      final data = result.data!;
      final rows = data['items'] as List;
      for (final row in rows) {
        final task = TaskItem.fromJson(row as Map<String, dynamic>);
        tasks[task.id] = task;
      }
      if (rows.isEmpty || page * (data['page_size'] as int) >= (data['total'] as int)) break;
    }
    return tasks.values.toList();
  }

  Future<TaskItem> getTask(String taskId) async {
    final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/tasks/$taskId');
    final raw = res.data?['task'] as Map<String, dynamic>? ?? res.data!;
    return TaskItem.fromJson(raw);
  }

  Future<List<TaskActivityItem>> listActivity(String taskId) async {
    final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/tasks/$taskId/activity');
    return (res.data?['items'] as List<dynamic>? ?? [])
        .map((e) => TaskActivityItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<({List<StatusColumn> columns, List<TaskItem> tasks})> loadBoard(String projectId) async {
    final projectRes = await _api.dio.get<Map<String, dynamic>>('/api/v1/projects/$projectId');
    final project = projectRes.data!['project'] as Map<String, dynamic>;
    final columnsRaw = project['statuses'] as List<dynamic>? ??
        project['columns'] as List<dynamic>? ??
        [];

    List<StatusColumn> columns;
    if (columnsRaw.isNotEmpty) {
      columns = columnsRaw.map((e) => StatusColumn.fromJson(e as Map<String, dynamic>)).toList();
    } else {
      final st = await _api.dio.get<Map<String, dynamic>>(
        '/api/v1/settings/statuses',
        queryParameters: {'project_id': projectId},
      );
      columns = (st.data?['items'] as List<dynamic>? ?? [])
          .map((e) => StatusColumn.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    columns.sort((a, b) => a.position.compareTo(b.position));

    final tasks = await _tasks({'project_id': projectId});
    tasks.sort((a, b) => a.position.compareTo(b.position));
    return (columns: columns, tasks: tasks);
  }

  Future<TaskItem> createTask({
    required String requestId,
    required String projectId,
    required String statusId,
    required String title,
    String? description,
    String priority = 'medium',
    String? dueDate,
    List<String> assigneeIds = const [],
  }) async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/api/v1/tasks',
      data: {
        'request_id': requestId,
        'title': title.trim(),
        'description': description,
        'status_id': statusId,
        'project_id': projectId,
        'priority': priority,
        'due_date': dueDate,
        'assignee_ids': assigneeIds,
        'label_names': <String>[],
      },
    );
    return TaskItem.fromJson(res.data!['task'] as Map<String, dynamic>);
  }

  Future<TaskItem> saveEdit(TaskItem base, TaskItem draft) async {
    final body = editFields(base, draft);
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/api/v1/tasks/${base.id}', data: body,
    );
    return TaskItem.fromJson(res.data!['task'] as Map<String, dynamic>);
  }

  static const Object _dueUnset = Object();

  Future<TaskItem> updateTask({
    String? expectedUpdatedAt,
    required String taskId,
    String? title,
    String? description,
    String? priority,
    String? statusId,
    List<String>? assigneeIds,
    Object? dueDate = _dueUnset,
  }) async {
    final body = <String, dynamic>{};
    if (title != null) body['title'] = title.trim();
    if (description != null) body['description'] = description;
    if (priority != null) body['priority'] = priority;
    if (expectedUpdatedAt != null) body['expected_updated_at'] = expectedUpdatedAt;
    if (statusId != null) body['status_id'] = statusId;
    if (assigneeIds != null) body['assignee_ids'] = assigneeIds;
    if (!identical(dueDate, _dueUnset)) body['due_date'] = dueDate;
    final res = await _api.dio.patch<Map<String, dynamic>>('/api/v1/tasks/$taskId', data: body);
    return TaskItem.fromJson(res.data!['task'] as Map<String, dynamic>);
  }

  Future<TaskItem> saveResult({
    required String taskId,
    required String text,
    required String expectedUpdatedAt,
  }) async {
    final trimmed = text.trim();
    final response = await _api.dio.patch<Map<String, dynamic>>(
      '/api/v1/tasks/$taskId',
      data: {
        'result_text': trimmed.isEmpty ? null : trimmed,
        'expected_updated_at': expectedUpdatedAt,
      },
    );
    final task = TaskItem.fromJson(response.data!['task'] as Map<String, dynamic>);
    if (!task.supportsResult || (task.resultText ?? '') != trimmed) {
      throw StateError('Сервер не подтвердил сохранение результата');
    }
    return task;
  }

  Future<TaskItem> moveTask({
    String? expectedUpdatedAt,
    required String taskId,
    required String statusId,
    required double position,
  }) async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/api/v1/tasks/$taskId/move',
      data: {
        'status_id': statusId,
        'position': position,
        'expected_updated_at': ?expectedUpdatedAt,
      },
    );
    return TaskItem.fromJson(res.data!['task'] as Map<String, dynamic>);
  }

  Future<void> deleteTask(String taskId) async {
    await _api.dio.delete('/api/v1/tasks/$taskId');
  }

  Future<({TaskAttachment attachment, TaskItem task})> uploadAttachment({
    required String taskId,
    required String path,
    required String filename,
    bool isResult = false,
  }) async {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(path, filename: filename),
    });
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/api/v1/tasks/$taskId/attachments',
      queryParameters: isResult ? {'is_result': true} : null,
      data: form,
    );
    final att = TaskAttachment.fromJson(res.data!['attachment'] as Map<String, dynamic>);
    final task = TaskItem.fromJson(res.data!['task'] as Map<String, dynamic>);
    return (attachment: att, task: task);
  }

  Future<TaskItem> deleteAttachment({
    required String taskId,
    required String attachmentId,
  }) async {
    final res = await _api.dio.delete<Map<String, dynamic>>(
      '/api/v1/tasks/$taskId/attachments/$attachmentId',
    );
    return TaskItem.fromJson(res.data!['task'] as Map<String, dynamic>);
  }

  Future<List<int>> downloadBytes(String relativeOrAbsoluteUrl) async {
    final path = relativeOrAbsoluteUrl.startsWith('http')
        ? relativeOrAbsoluteUrl
        : relativeOrAbsoluteUrl;
    final res = await _api.dio.get<List<int>>(
      path,
      options: Options(responseType: ResponseType.bytes),
    );
    return res.data ?? const [];
  }

  Future<StatusColumn> createColumn({
    required String projectId,
    required String name,
    String color = '#607FA4',
  }) async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/api/v1/settings/statuses',
      data: {
        'project_id': projectId,
        'name': name.trim(),
        'color': color,
        'is_done': false,
      },
    );
    return StatusColumn.fromJson(res.data!['status'] as Map<String, dynamic>? ?? res.data!);
  }

  Future<void> renameColumn({required String statusId, required String name}) async {
    await _api.dio.patch(
      '/api/v1/settings/statuses/$statusId',
      data: {'name': name.trim()},
    );
  }

  Future<StatusColumn> updateColumnColor({
    required String statusId,
    required String color,
  }) async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/api/v1/settings/statuses/$statusId',
      data: {'color': color},
    );
    return StatusColumn.fromJson(res.data?['status'] as Map<String, dynamic>? ?? res.data!);
  }

  Future<void> deleteColumn({
    required String statusId,
    required String moveToStatusId,
  }) async {
    await _api.dio.delete(
      '/api/v1/settings/statuses/$statusId',
      queryParameters: {'move_to_status_id': moveToStatusId},
    );
  }
}
