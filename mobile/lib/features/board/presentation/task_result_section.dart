import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../shared/models/models.dart';
import '../../../shared/widgets/takt_ui.dart';
import '../../../shared/widgets/task_attachments_section.dart';

/// The editor retains the version the user actually saw, even when the board refreshes.
class TaskResultSection extends StatefulWidget {
  const TaskResultSection({
    super.key,
    required this.task,
    required this.editable,
    required this.save,
    required this.reload,
    required this.onChanged,
  });

  final TaskItem task;
  final bool editable;
  final Future<TaskItem> Function(String text, String version) save;
  final Future<TaskItem> Function() reload;
  final ValueChanged<TaskItem> onChanged;

  @override
  State<TaskResultSection> createState() => _TaskResultSectionState();
}

class _TaskResultSectionState extends State<TaskResultSection> {
  final _text = TextEditingController();
  String? _version;
  String? _error;
  TaskItem? _conflict;
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit() {
    _text.text = widget.task.resultText ?? '';
    setState(() => _version = widget.task.updatedAt);
  }

  void _close() {
    FocusScope.of(context).unfocus();
    _text.clear();
    setState(() {
      _error = null;
      _version = null;
      _conflict = null;
    });
  }

  Future<void> _submit() async {
    final version = _version;
    if (_saving || version == null || !widget.editable || _conflict != null) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.save(_text.text.trim(), version);
      if (!mounted) return;
      _close();
      widget.onChanged(saved);
    } catch (error) {
      if (!mounted) return;
      if (error is DioException && error.response?.statusCode == 409) {
        try {
          final current = await widget.reload();
          if (!mounted) return;
          setState(() => _conflict = current);
          return;
        } catch (_) {
          // Keep the draft and the original version until we can compare safely.
        }
      }
      if (mounted) {
        setState(
          () => _error = 'Не удалось сохранить. Текст остался в форме, попробуйте ещё раз.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final conflict = _conflict;
    final editing = _version != null;
    final saved = task.resultText ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TaktFieldLabel('Результат работы'),
        if (!editing) ...[
          if (saved.isNotEmpty) SelectableText(saved),
          if (widget.editable)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: _edit,
                child: Text(
                  saved.isEmpty ? 'Добавить текст' : 'Изменить текст',
                ),
              ),
            ),
        ] else ...[
          TextField(
            controller: _text,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: 10000,
            readOnly: _saving,
            decoration: const InputDecoration(hintText: 'Что сделано'),
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (conflict != null) ...[
            Text(
              conflict.isDone ? 'Задача изменилась. Актуальный результат' : 'Задачу открыли заново. Сохранение доступно после завершения.',
            ),
            SelectableText(conflict.resultText ?? 'Текст отсутствует'),
            if (conflict.isDone && conflict.updatedAt != null)
              TextButton(
                onPressed: _saving
                    ? null
                    : () {
                        setState(() {
                          _version = conflict.updatedAt;
                          _conflict = null;
                        });
                        widget.onChanged(conflict);
                      },
                child: const Text('Оставить мой текст'),
              ),
          ],
          Wrap(
            spacing: 8,
            children: [
              if (conflict == null)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _text,
                  builder: (context, value, _) => FilledButton(
                    onPressed:
                        _saving ||
                            !widget.editable ||
                            value.text.trim() == saved
                        ? null
                        : _submit,
                    child: Text(
                      _saving
                          ? 'Сохранение…'
                          : value.text.trim().isEmpty
                          ? 'Удалить текст'
                          : 'Сохранить текст',
                    ),
                  ),
                ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () {
                        _close();
                        if (conflict != null) widget.onChanged(conflict);
                      },
                child: Text(conflict == null ? 'Отмена' : 'Взять актуальный'),
              ),
            ],
          ),
        ],
        TaskAttachmentsSection(
          taskId: task.id,
          attachments: task.resultAttachments,
          editable: widget.editable && !editing,
          isResult: true,
          onChanged: widget.onChanged,
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}
