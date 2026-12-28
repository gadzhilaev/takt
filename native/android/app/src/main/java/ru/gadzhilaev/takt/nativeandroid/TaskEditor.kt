package ru.gadzhilaev.takt.nativeandroid

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.text.format.Formatter
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import java.time.ZonedDateTime
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.ui.TaskHistorySection
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.canDeleteTask
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable
internal fun TaskEditor(model: Workspace, editor: Editor) {
    val context = LocalContext.current
    val task = editor.original
    var delete by remember(task?.id) { mutableStateOf<Attachment?>(null) }
    var confirmTaskDelete by remember(task?.id) { mutableStateOf(false) }
    if (task != null && model.missingTaskId == task.id) {
        ru.gadzhilaev.takt.nativeandroid.feature.tasks.ui.TaskRemovedDialog(model, editor)
        return
    }
    delete?.let { file ->
        AlertDialog(onDismissRequest = { delete = null }, title = { Text("Удалить файл?") },
            text = { Text(file.name) }, confirmButton = {
                TextButton(onClick = {
                    task?.let { model.removeFile(it.id, file.id) }
                    delete = null
                }) { Text("Удалить", color = MaterialTheme.colorScheme.error) }
            }, dismissButton = { TextButton(onClick = { delete = null }) { Text("Отмена") } })
    }
    if (confirmTaskDelete && task != null) {
        AlertDialog(containerColor = MaterialTheme.colorScheme.surface, onDismissRequest = { if (model.deletingTaskId == null) confirmTaskDelete = false },
            title = { Text("Удалить задачу?") },
            text = { Text("Задача будет удалена. Это действие нельзя отменить.") },
            confirmButton = {
                TextButton(enabled = model.deletingTaskId == null, onClick = {
                    model.deleteTask(task.id)
                    confirmTaskDelete = false
                }) { Text(if (model.deletingTaskId == task.id) "Удаление…" else "Удалить", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(enabled = model.deletingTaskId == null,
                onClick = { confirmTaskDelete = false }) { Text("Отмена") } })
    }
    val draft = editor.draft
    val writable = model.canEdit && !model.busy && editor.conflict == null
    val done = model.columns.firstOrNull { it.id == draft.statusId }?.done == true
    val memberNames = editor.project.members.associate { it.id to it.name }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("*/*"), model::download)
    val choose = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), model::upload)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (task != null) {
            ru.gadzhilaev.takt.nativeandroid.feature.tasks.ui.TaskAuthorRow(task, memberNames[task.authorId])
        }
        val conflict = editor.nextConflict()
        if (conflict != null && editor.conflict != null) {
            val server = TaskDraft.from(editor.conflict)
            Surface(color = MaterialTheme.colorScheme.surface, shape = MaterialTheme.shapes.medium) {
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("Выберите ${conflict.prompt}", fontWeight = FontWeight.SemiBold)
                    for (keep in listOf(true, false)) {
                        val value = conflict.display(if (keep) draft else server, model.columns, memberNames)
                        TextButton(onClick = { model.resolve(keep) }, enabled = !model.busy,
                            modifier = Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.small,
                            contentPadding = PaddingValues(vertical = 8.dp, horizontal = 4.dp)) {
                            Column(Modifier.fillMaxWidth()) {
                                Text(if (keep) "Мой вариант" else "На доске",
                                    style = MaterialTheme.typography.labelLarge)
                                Text(value, color = Ink, style = MaterialTheme.typography.bodyMedium)
                            }
                        }
                        if (keep) HorizontalDivider()
                    }
                    Text("Остальные правки сохранятся.", color = Muted, style = MaterialTheme.typography.bodySmall)
                }
            }
        } else if (editor.restored) {
            Text("Черновик восстановлен", color = Accent, style = MaterialTheme.typography.bodyMedium)
        }

        if (model.canEdit) {
            OutlinedTextField(draft.title, { if (it.length <= 500) model.edit(draft.copy(title = it)) },
                Modifier.fillMaxWidth(), readOnly = !writable, maxLines = 4, label = { Text("Название") })
            OutlinedTextField(draft.description, { model.edit(draft.copy(description = it)) },
                Modifier.fillMaxWidth(), readOnly = !writable, minLines = 3, maxLines = 8, label = { Text("Описание") })
        } else {
            SelectionContainer { Text(draft.title, style = MaterialTheme.typography.titleLarge) }
            if (draft.description.isNotBlank()) SelectionContainer { Text(draft.description) }
        }
        val deadline = remember(draft.due) {
            runCatching { OffsetDateTime.parse(draft.due).atZoneSameInstant(ZoneId.systemDefault()) }.getOrNull()
        }
        val display = deadline?.format(DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm"))
        if (model.canEdit) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                OutlinedButton(enabled = writable, onClick = {
                    val start = deadline ?: ZonedDateTime.now().plusDays(1).withHour(18).withMinute(0)
                    DatePickerDialog(context, { _, year, month, day ->
                        TimePickerDialog(context, { _, hour, minute ->
                            val local = ZonedDateTime.of(year, month + 1, day, hour, minute, 0, 0, start.zone)
                            model.edit(draft.copy(due = local.toInstant().toString()))
                        }, start.hour, start.minute, true).show()
                    }, start.year, start.monthValue - 1, start.dayOfMonth).show()
                }) { Text(if (display == null) "Назначить срок" else "Срок · $display") }
                if (draft.due.isNotEmpty()) TextButton(onClick = { model.edit(draft.copy(due = "")) },
                    enabled = writable) { Text("Убрать срок") }
            }
        } else if (display != null) Text("Срок · $display", color = Muted)
        if (model.canEdit) {
            Label("Столбец")
            if (model.columns.none { it.id == draft.statusId }) {
                Text("Столбец удалён. Выберите другой.", color = MaterialTheme.colorScheme.error)
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                model.columns.forEach { column ->
                    FilterChip(selected = column.id == draft.statusId, enabled = writable,
                        onClick = { model.edit(draft.copy(statusId = column.id)) }, label = { Text(column.name) })
                }
            }
            Label("Срочность")
            FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                listOf("low", "medium", "high", "urgent").forEach { level ->
                    FilterChip(selected = draft.priority == level, enabled = writable,
                        onClick = { model.edit(draft.copy(priority = level)) }, label = { Text(priorityLabel(level)) })
                }
            }
            Label("Исполнители")
            val missing = draft.people.filterNot(memberNames::containsKey)
            if (missing.isNotEmpty()) {
                Text("Некоторые исполнители больше не в проекте.", color = MaterialTheme.colorScheme.error)
                TextButton(enabled = writable, onClick = {
                    model.edit(draft.copy(people = draft.people - missing.toSet()))
                }) { Text("Убрать недоступных исполнителей") }
            }
            if (draft.people.isEmpty()) Text("Выберите исполнителя.", color = MaterialTheme.colorScheme.error)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                editor.project.members.forEach { person ->
                    val selected = person.id in draft.people
                    FilterChip(selected = selected, enabled = writable,
                        onClick = {
                            if (selected && draft.people.size == 1) {
                                model.error = "Оставьте хотя бы одного исполнителя."
                                return@FilterChip
                            }
                            val people = if (selected) draft.people - person.id else draft.people + person.id
                            model.edit(draft.copy(people = people))
                        }, label = { Text(person.name) })
                }
            }
        } else {
            Text(listOfNotNull(model.columns.firstOrNull { it.id == draft.statusId }?.name,
                priorityLabel(draft.priority)).joinToString(" · "), color = Muted)
            Text(draft.people.mapNotNull { memberNames[it] }.joinToString())
        }
        if (task != null) {
            if (task.hasResultSupport && model.canEdit && done) {
                OutlinedTextField(draft.result, { if (it.length <= 10000) model.edit(draft.copy(result = it)) },
                    Modifier.fillMaxWidth(), readOnly = !writable, minLines = 2, maxLines = 8,
                    label = { Text("Результат работы") })
            } else if (draft.result.isNotBlank()) {
                Label("Результат работы")
                SelectionContainer { Text(draft.result) }
            }
            if (model.canEdit && draft.result != editor.initial.result && (!done || !task.hasResultSupport)) {
                Text("Чтобы сохранить результат, выберите завершающий столбец.", color = MaterialTheme.colorScheme.error)
                TextButton(enabled = writable, onClick = { model.edit(draft.copy(result = editor.initial.result)) }) {
                    Text("Вернуть прежний результат")
                }
            }
            if (editor.dirty) Text("Сохраните изменения перед добавлением файлов.", color = Muted)
            listOf(false, true).forEach { result ->
                val files = if (result) task.resultFiles else task.files
                val allowUpload = writable && !editor.dirty && (!result || (task.completed && task.hasResultSupport))
                if (files.isNotEmpty() || allowUpload) {
                    HorizontalDivider()
                    Label(if (result) "Файлы результата" else "Файлы задания")
                    if (files.isNotEmpty()) Text(
                        "Всего · " + Formatter.formatShortFileSize(context, files.sumOf { it.bytes }),
                        style = MaterialTheme.typography.bodyMedium, color = Muted)
                    files.forEach { file ->
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Text(file.name, Modifier.weight(1f))
                            IconButton(onClick = {
                                model.pendingExport = Export(task.id, file, result)
                                export.launch(file.name.substringAfterLast('/').substringAfterLast('\\'))
                            }, enabled = !model.busy) {
                                Icon(painterResource(R.drawable.ic_download), "Скачать " + file.name)
                            }
                            if (allowUpload) IconButton(onClick = { delete = file }) {
                                Icon(painterResource(R.drawable.ic_delete), "Удалить " + file.name, tint = Muted)
                            }
                        }
                    }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (files.isNotEmpty()) OutlinedButton(onClick = {
                            model.pendingExport = Export(task.id, null, result)
                            export.launch(if (result) "Takt-result.zip" else "Takt-files.zip")
                        }, enabled = !model.busy) { Text("Скачать все (ZIP)") }
                        if (allowUpload) TextButton(onClick = {
                            model.pendingUpload = task.id to result
                            choose.launch(arrayOf("*/*"))
                        }) { Text("Прикрепить") }
                    }
                }
            }
            TaskHistorySection(model, task.id)
            if (canDeleteTask(editor.project, model.userId, task)) {
                HorizontalDivider()
                OutlinedButton(enabled = model.deletingTaskId == null,
                    onClick = { confirmTaskDelete = true }, modifier = Modifier.fillMaxWidth()) {
                    Text("Удалить задачу", color = MaterialTheme.colorScheme.error)
                }
            }
        }
    }
}

@Composable
internal fun Label(title: String) {
    Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
}
