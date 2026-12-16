import 'dart:async';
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
import '../data/task_text_draft.dart';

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
  TaskTextDraft? _store;
  Timer? _timer;
  bool _restored = false;
  bool _draftError = false;
  bool _typed = false;
  bool _finished = false;
  bool _reviewRequired = false;
  int _missingFiles = 0;
  bool _choicesChanged = false;
  String _requestId = _newRequestId();
  static String _newRequestId() => List.generate(4, (_) => Random.secure().nextInt(1 << 30))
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

    final user = context.read<BoardCubit>().currentUserId;
    final project = board.project?.id;
    if (user != null && project != null) {
      _store = TaskTextDraft(user, project, taskId: widget.taskId);
      unawaited(_restoreText());
    }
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

  Future<void> _restoreText() async {
    try {
      final draft = await _store?.read();
      if (!mounted || draft == null || _typed || _saving) return;
      final board = context.read<BoardCubit>().state;
      final members = board.project?.members.map((m) => m.userId).toSet() ?? <String>{};
      setState(() {
        _reviewRequired = !widget.isCreate && draft.version != _existing?.updatedAt;
        _missingFiles = draft.fileCount;
        if (!_reviewRequired && draft.statusId != null) {
          if (board.columns.any((c) => c.id == draft.statusId)) {
            _statusId = draft.statusId!;
          } else {
            _statusId = '';
            _choicesChanged = true;
          }
          _assigneeIds = draft.assignees.where(members.contains).toSet();
          _choicesChanged |= _assigneeIds.length != draft.assignees.length;
          _priority = draft.priority ?? _priority;
          _dueAt = draft.dueAt;
        }
        _title.text = draft.title;
        _description.text = draft.description;
        _requestId = draft.requestId;
        _restored = true;
      });
    } catch (_) {
      if (mounted) setState(() => _draftError = true);
    }
  }

  void _change(VoidCallback update) {
    setState(update);
    _changedText();
  }

  Future<void> _discard() async {
    _timer?.cancel();
    try {
      await _store?.save(null);
      if (!mounted) return;
      _finished = true;
      _leave(false);
    } catch (_) {
      if (mounted) _showSaveError('Не удалось удалить черновик');
    }
  }

  void _changedText() {
    if (_store == null || _createdId != null || _finished) return;
    _typed = true;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 300), _writeText);
  }

  Future<void> _writeText() async {
    try {
      await _store?.save(TaskDraftData(
        title: _title.text, description: _description.text, requestId: _requestId,
        priority: _priority, statusId: _statusId, dueAt: _dueAt,
        assignees: _assigneeIds.toList(), fileCount: _pendingFiles.length + _missingFiles,
        version: _reviewRequired ? null : _existing?.updatedAt,
      ));
    } catch (_) {
      if (mounted) setState(() => _draftError = true);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_typed && !_finished && _createdId == null) unawaited(_writeText());
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  bool get _canSave {
    if (_saving || _reviewRequired) return false;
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
      if (_createdId == null) {
        _timer?.cancel();
        await _writeText();
        if (!mounted) return;
      }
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
        _timer?.cancel();
        try {
          await _store?.save(null);
        } catch (_) {
          if (mounted) _showSaveError('Задача создана, но черновик не удалён.');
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
      _finished = true;
      _timer?.cancel();
      if (!widget.isCreate) {
        try {
          await _store?.save(null);
        } catch (_) {
          if (mounted) _showSaveError('Задача сохранена. Не удалось удалить черновик.');
        }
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
    if (result != null && mounted) _change(() => _assigneeIds = result);
  }

  Future<void> _pickDue() async {
    final picked = await showTaktDateTimePicker(
      context: context,
      initial: _dueAt,
    );
    if (picked == null || !mounted) return;
    _change(() => _dueAt = picked);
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
            if (_draftError) const Text('Не удалось сохранить или прочитать черновик'),
            if (_restored) ...[
              const Text('Черновик восстановлен'),
              if (_choicesChanged) const Text('Изменился состав проекта или список столбцов. Проверьте выбор.'),
              if (_missingFiles > 0) Text('Осталось прикрепить файлов: $_missingFiles.'),
              if (_reviewRequired) ...[
                const Text('Задача изменилась. Проверьте актуальные название и описание.'),
                Text(_existing?.title ?? ''),
                Text(_existing?.description ?? ''),
                TextButton(
                  onPressed: () => _change(() => _reviewRequired = false),
                  child: const Text('Использовать мой текст с текущими настройками'),
                ),
              ],
            ],
            TaktFormField(
              label: 'Название',
              child: TextField(
                controller: _title,
                autofocus: widget.isCreate,
                maxLines: null,
                minLines: 1,
                onChanged: (_) => _change(() {}),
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
                onChanged: (_) => _change(() {}),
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
                  onChanged: (v) => _change(() => _statusId = v),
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
                onChanged: (v) => _change(() => _priority = v),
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
                      onPressed: () => _change(() => _dueAt = null),
                      child: const Text('Убрать'),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.isCreate)
              PendingFilesSection(
                files: _pendingFiles,
                onChanged: (files) => _change(() {
                  final added = files.length - _pendingFiles.length;
                  if (added > 0) _missingFiles = max(0, _missingFiles - added);
                  _pendingFiles = files;
                }),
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
            if (_restored || _typed)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _saving ? null : _discard,
                  child: const Text('Удалить черновик и закрыть'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
