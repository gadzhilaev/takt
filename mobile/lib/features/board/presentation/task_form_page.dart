import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme.dart';
import '../../../shared/models/models.dart';
import '../../../shared/widgets/assignee_picker_dialog.dart';
import '../../../shared/widgets/takt_app_bar.dart';
import '../../../shared/widgets/takt_datetime_picker.dart';
import '../../../shared/widgets/takt_select.dart';
import '../../../shared/widgets/takt_ui.dart';
import '../../../shared/widgets/task_attachments_section.dart';
import '../cubit/board_cubit.dart';
import '../data/attachment_merge.dart';

class TaskFormPage extends StatefulWidget {
  const TaskFormPage({
    super.key,
    this.taskId,
    this.initialStatusId,
  });

  final String? taskId;
  final String? initialStatusId;

  bool get isCreate => taskId == null;

  @override
  State<TaskFormPage> createState() => _TaskFormPageState();
}

class _TaskFormPageState extends State<TaskFormPage> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  late String _priority;
  late String _statusId;
  late Set<String> _assigneeIds;
  DateTime? _dueAt;
  bool _saving = false;
  String? _createdId;
  final _requestId = List.generate(4, (_) => Random.secure().nextInt(1 << 30))
      .map((v) => v.toRadixString(16).padLeft(8, '0')).join();
  TaskItem? _existing;
  List<PendingLocalFile> _pendingFiles = [];

  @override
  void initState() {
    super.initState();
    final board = context.read<BoardCubit>().state;
    _priority = 'medium';
    _statusId = widget.initialStatusId ??
        board.currentColumn?.id ??
        (board.columns.isNotEmpty ? board.columns.first.id : '');
    _assigneeIds = {};
    _dueAt = null;

    if (widget.taskId != null) {
      for (final t in board.tasks) {
        if (t.id == widget.taskId) {
          _existing = t;
          _title.text = t.title;
          _description.text = t.description ?? '';
          _priority = t.priority == 'low' ? 'medium' : t.priority;
          _statusId = t.statusId;
          _assigneeIds = t.assignees.map((a) => a.id).toSet();
          _dueAt = t.dueDate != null ? DateTime.tryParse(t.dueDate!)?.toLocal() : null;
          break;
        }
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  bool get _canSave {
    if (_saving) return false;
    if (_title.text.trim().isEmpty || _statusId.isEmpty) return false;
    if (_assigneeIds.isEmpty) return false;
    return true;
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (!_canSave) return;
    setState(() => _saving = true);
    final cubit = context.read<BoardCubit>();
    final board = cubit.state;
    final members = board.project?.members ?? const <ProjectMember>[];

    try {
      final dueIso = _dueAt?.toUtc().toIso8601String();
      if (widget.isCreate) {
        _createdId ??= (await cubit.createTask(
          requestId: _requestId,
          title: title,
          description: _description.text.trim().isEmpty ? null : _description.text.trim(),
          priority: _priority,
          dueDate: dueIso,
          assigneeIds: _assigneeIds.toList(),
          statusId: _statusId,
        ))?.id;
        if (_createdId == null) {
          if (mounted) _showSaveError(cubit.state.error);
          return;
        }
        while (_pendingFiles.isNotEmpty) {
          final file = _pendingFiles.first;
          try {
            final result = await cubit.board.uploadAttachment(
              taskId: _createdId!, path: file.path, filename: file.name,
            );
            if (!cubit.isClosed) cubit.replaceTask(result.task);
            _pendingFiles = _pendingFiles.sublist(1);
          } catch (_) {
            if (mounted) _showSaveError('Задача создана. Не удалось загрузить «${file.name}».');
            return;
          }
        }
      } else if (_existing != null) {
        final saved = await cubit.updateTask(
          TaskItem(
            id: _existing!.id,
            title: title,
            description: _description.text.trim().isEmpty ? null : _description.text.trim(),
            statusId: _statusId,
            priority: _priority,
            position: _existing!.position,
            projectId: _existing!.projectId,
            assignees: members
                .where((m) => _assigneeIds.contains(m.userId))
                .map((m) => TaskAssignee(id: m.userId, name: m.name, avatarUrl: m.avatarUrl))
                .toList(),
            attachments: _existing!.attachments,
            dueDate: dueIso,
            closedAt: _existing!.closedAt,
            statusEnteredAt: _existing!.statusEnteredAt,
            updatedAt: _existing!.updatedAt,
            createdAt: _existing!.createdAt,
            authorId: _existing!.authorId,
            authorName: _existing!.authorName,
            authorAvatarUrl: _existing!.authorAvatarUrl,
            commentCount: _existing!.commentCount,
            statusName: _existing!.statusName,
          ),
          base: _existing!,
        );
        if (!saved) {
          if (mounted) _showSaveError(cubit.state.error);
          return;
        }
      } else {
        return;
      }
      if (mounted) _leave(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showSaveError(String? message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message ?? 'Не удалось сохранить задачу')),
    );
  }

  void _leave([Object? result]) {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop(result);
    } else {
      context.go(context.read<BoardCubit>().state.project != null ? '/board' : '/projects');
    }
  }

  Future<void> _pickAssignees(List<ProjectMember> members) async {
    final result = await showAssigneePickerDialog(
      context: context,
      members: members,
      initiallySelected: _assigneeIds,
    );
    if (result != null && mounted) setState(() => _assigneeIds = result);
  }

  Future<void> _pickDue() async {
    final picked = await showTaktDateTimePicker(
      context: context,
      initial: _dueAt,
    );
    if (picked == null || !mounted) return;
    setState(() => _dueAt = picked);
  }

  String? get _dueLabel {
    final d = _dueAt;
    if (d == null) return null;
    final dd = d.day.toString().padLeft(2, '0');
    final mo = d.month.toString().padLeft(2, '0');
    final hh = d.hour.toString().padLeft(2, '0');
    final mi = d.minute.toString().padLeft(2, '0');
    return '$dd.$mo.${d.year} $hh:$mi';
  }

  @override
  Widget build(BuildContext context) {
    final board = context.watch<BoardCubit>().state;
    final members = board.project?.members ?? const <ProjectMember>[];
    final dark = Theme.of(context).brightness == Brightness.dark;
    final muted = dark ? TaktColors.mutedDark : TaktColors.muted;
    final fg = dark ? TaktColors.foregroundDark : TaktColors.graphite;
    final selectedMembers = members.where((m) => _assigneeIds.contains(m.userId)).toList();
    final assigneeLabel = selectedMembers.isEmpty
        ? null
        : selectedMembers.map((m) => m.name).join(', ');

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Scaffold(
        appBar: TaktAppBar(
          title: widget.isCreate ? 'Новая задача' : 'Редактирование',
          onClose: () => _leave(false),
          actions: [
            TextButton(
              onPressed: _canSave ? _save : null,
              child: _saving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: dark ? TaktColors.accentDark : TaktColors.accent,
                      ),
                    )
                  : Text(_createdId != null ? 'Повторить' : widget.isCreate ? 'Создать' : 'Сохранить'),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: _createdId != null
            ? ListView(padding: const EdgeInsets.all(16), children: [
                const Text('Задача создана. Осталось загрузить файлы'),
                for (final file in _pendingFiles) ListTile(title: Text(file.name)),
              ])
            : ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            24 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          children: [
            TaktFormField(
              label: 'Название',
              child: TextField(
                controller: _title,
                autofocus: widget.isCreate,
                maxLines: null,
                minLines: 1,
                onChanged: (_) => setState(() {}),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  height: 1.35,
                  color: fg,
                ),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Что нужно сделать',
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
              ),
            ),
            TaktFormField(
              label: 'Описание',
              child: TextField(
                controller: _description,
                minLines: 3,
                maxLines: 6,
                style: TextStyle(fontSize: 14, height: 1.4, color: fg),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Необязательно',
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
              ),
            ),
            TaktFormField(
              label: 'Исполнители',
              child: members.isEmpty
                  ? Text(
                      'В проекте пока нет участников',
                      style: TextStyle(fontSize: 13, color: muted),
                    )
                  : TaktFieldTrigger(
                      valueText: assigneeLabel,
                      placeholder: 'Выберите исполнителей',
                      onTap: () => _pickAssignees(members),
                    ),
            ),
            if (!widget.isCreate || board.columns.length > 1)
              TaktFormField(
                label: 'Столбец',
                child: TaktSelectField<String>(
                  label: '',
                  value: board.columns.any((c) => c.id == _statusId) ? _statusId : null,
                  options: [
                    for (final c in board.columns) TaktSelectOption(value: c.id, label: c.name),
                  ],
                  onChanged: (v) => setState(() => _statusId = v),
                ),
              ),
            TaktFormField(
              label: 'Срочность',
              child: TaktSelectField<String>(
                label: '',
                value: _priority,
                options: const [
                  TaktSelectOption(value: 'urgent', label: 'Срочно'),
                  TaktSelectOption(value: 'high', label: 'Важно'),
                  TaktSelectOption(value: 'medium', label: 'Обычная'),
                ],
                onChanged: (v) => setState(() => _priority = v),
              ),
            ),
            TaktFormField(
              label: 'Срок',
              child: Row(
                children: [
                  Expanded(
                    child: TaktFieldTrigger(
                      valueText: _dueLabel,
                      placeholder: 'Дата и время',
                      onTap: _pickDue,
                    ),
                  ),
                  if (_dueAt != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => setState(() => _dueAt = null),
                      child: const Text('Убрать'),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.isCreate)
              PendingFilesSection(
                files: _pendingFiles,
                onChanged: (files) => setState(() => _pendingFiles = files),
              )
            else if (_existing != null)
              TaskAttachmentsSection(
                taskId: _existing!.id,
                attachments: _existing!.attachments,
                editable: true,
                onChanged: (task) {
                  setState(() => _existing = mergeAttachments(_existing!, task));
                  context.read<BoardCubit>().replaceTask(task);
                },
              ),
          ],
        ),
      ),
    );
  }
}
