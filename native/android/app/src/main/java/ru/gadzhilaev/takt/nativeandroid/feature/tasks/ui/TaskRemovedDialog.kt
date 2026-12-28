package ru.gadzhilaev.takt.nativeandroid.feature.tasks.ui

import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import ru.gadzhilaev.takt.nativeandroid.Editor
import ru.gadzhilaev.takt.nativeandroid.Workspace

@Composable
internal fun TaskRemovedDialog(model: Workspace, editor: Editor) {
    AlertDialog(
        containerColor = MaterialTheme.colorScheme.surface,
        onDismissRequest = { if (!editor.dirty && !model.busy) model.closeEditor() },
        title = { Text("Задача удалена") },
        text = {
            if (editor.dirty) {
                val parts = listOf("Перед выходом вы можете скопировать свои правки.",
                    editor.draft.title, editor.draft.description, editor.draft.result)
                SelectionContainer {
                    Text(parts.filter { it.isNotBlank() }.joinToString("\n\n"),
                        Modifier.heightIn(max = 280.dp).verticalScroll(rememberScrollState()))
                }
            } else Text("Этой задачи больше нет на доске.")
        },
        confirmButton = {
            TextButton(onClick = model::closeEditor, enabled = !model.busy) {
                Text("Вернуться на доску")
            }
        }
    )
}
