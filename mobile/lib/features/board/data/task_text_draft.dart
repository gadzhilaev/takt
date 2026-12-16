import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TaskDraftData {
  const TaskDraftData({
    required this.title,
    required this.description,
    required this.requestId,
    this.statusId,
    this.dueAt,
    this.priority,
    this.version,
    this.assignees = const [],
    this.fileCount = 0,
  });

  final String title, description, requestId;
  final String? statusId, priority, version;
  final DateTime? dueAt;
  final List<String> assignees;
  final int fileCount;

  factory TaskDraftData.fromJson(Map<String, dynamic> obj) => TaskDraftData(
    title: obj['title'] as String,
    description: obj['description'] as String,
    requestId: obj['requestId'] as String,
    statusId: obj['statusId'] as String?,
    priority: obj['priority'] as String?,
    dueAt: DateTime.tryParse(obj['dueAt'] as String? ?? '')?.toLocal(),
    assignees: (obj['assignees'] as List? ?? []).whereType<String>().toList(),
    version: obj['version'] as String?,
    fileCount: obj['fileCount'] as int? ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'description': description,
    'requestId': requestId,
    'statusId': statusId,
    'priority': priority,
    'version': version,
    'dueAt': dueAt?.toUtc().toIso8601String(),
    'assignees': assignees,
    'fileCount': fileCount,
  };
}

class TaskTextDraft {
  TaskTextDraft(String user, String project, {String? taskId})
    : key = taskId == null
          ? 'takt.new.$user.$project'
          : 'takt.edit.$user.$project.$taskId';

  final String key;
  static const _storage = FlutterSecureStorage();
  static Future<void> _tail = Future.value();

  Future<TaskDraftData?> read() async {
    await _tail;
    final raw = await _storage.read(key: key);
    if (raw == null) return null;
    return TaskDraftData.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> save(TaskDraftData? value) {
    final encoded = value == null ? null : jsonEncode(value.toJson());
    final op = _tail.then(
      (_) => encoded == null
          ? _storage.delete(key: key)
          : _storage.write(key: key, value: encoded),
    );
    _tail = op.catchError((Object _) {});
    return op;
  }
}
