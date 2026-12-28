package ru.gadzhilaev.takt.nativeandroid.feature.board.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import ru.gadzhilaev.takt.nativeandroid.NativeColumn
import ru.gadzhilaev.takt.nativeandroid.Workspace
import ru.gadzhilaev.takt.nativeandroid.feature.board.data.ColumnSettings

@Composable
internal fun ProjectColumnsDialog(model: Workspace, close: () -> Unit) {
    val columns = model.columns
    var editing by remember { mutableStateOf<NativeColumn?>(null) }
    var creating by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<NativeColumn?>(null) }
    var name by remember(editing, creating) { mutableStateOf(editing?.name.orEmpty()) }
    var color by remember(editing, creating) { mutableStateOf(editing?.color ?: ColumnSettings.unused(columns)) }
    var done by remember(editing, creating) { mutableStateOf(editing?.done ?: false) }
    var target by remember { mutableStateOf("") }
    val currentBoard = model.board
    val taskCount = deleting?.let { currentBoard?.pages?.get(it.id)?.total ?: 0 } ?: 0
    val saving = model.busy

    if (deleting != null) {
        val item = requireNotNull(deleting)
        val destinations = columns.filterNot { it.id == item.id }
        AlertDialog(onDismissRequest = { if (!saving) deleting = null },
            title = { Text("Удалить «${item.name}»?") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (taskCount > 0) {
                        Text("Задачи: $taskCount. Выберите столбец для переноса.")
                        destinations.forEach { option ->
                            Row(Modifier.fillMaxWidth().clickable { target = option.id }.padding(vertical = 3.dp), verticalAlignment = Alignment.CenterVertically) {
                                RadioButton(selected = target == option.id, onClick = { target = option.id }, enabled = !saving)
                                Text(option.name)
                            }
                        }
                    } else Text("Столбец будет удалён.")
                }
            },
            confirmButton = { TextButton(enabled = !saving && (taskCount == 0 || target in destinations.map { it.id }), onClick = {
                model.deleteColumn(item.id, target.takeIf { taskCount > 0 }); deleting = null
            }) { Text("Удалить") } },
            dismissButton = { TextButton(enabled = !saving, onClick = { deleting = null }) { Text("Отмена") } })
    } else {
        AlertDialog(onDismissRequest = { if (!saving) close() },
            title = { Text(if (creating || editing != null) if (creating) "Новый столбец" else "Столбец" else "Столбцы проекта") },
            text = {
                if (!creating && editing == null) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        LazyColumn(Modifier.heightIn(max = 300.dp)) {
                            items(columns, key = { it.id }) { item ->
                                Row(Modifier.fillMaxWidth().clickable { editing = item }.padding(vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Box(Modifier.size(13.dp).background(runCatching { Color(android.graphics.Color.parseColor(item.color)) }.getOrDefault(MaterialTheme.colorScheme.primary), CircleShape))
                                    Text(item.name, Modifier.weight(1f).padding(start = 10.dp))
                                    if (item.done) Text("Готово", style = MaterialTheme.typography.labelSmall)
                                    TextButton(onClick = { target = ""; deleting = item },
                                        modifier = Modifier.semantics { contentDescription = "Удалить ${item.name}" }) { Text("Удалить") }
                                }
                            }
                        }
                        TextButton(enabled = !saving, onClick = { creating = true }) { Text("Добавить столбец") }
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedTextField(name, { name = it }, label = { Text("Название") }, singleLine = true, enabled = !saving, modifier = Modifier.fillMaxWidth())
                        Text("Цвет", style = MaterialTheme.typography.labelLarge)
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            ColumnSettings.accents.chunked(5).forEach { row ->
                                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    row.forEach { shade ->
                                        val chosen = color.equals(shade, true)
                                        Box(Modifier.size(if (chosen) 34.dp else 30.dp).background(Color(android.graphics.Color.parseColor(shade)), CircleShape)
                                            .clickable(enabled = !saving) { color = shade }, contentAlignment = Alignment.Center) {
                                            if (chosen) Text("✓", color = Color.White)
                                        }
                                    }
                                }
                            }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("Завершающий столбец", Modifier.weight(1f))
                            Switch(done, { done = it }, enabled = !saving)
                        }
                    }
                }
            },
            confirmButton = {
                if (creating || editing != null) TextButton(enabled = !saving && ColumnSettings(name, color, done).valid, onClick = {
                    model.saveColumn(editing, name, color, done); creating = false; editing = null
                }) { Text("Сохранить") }
                else TextButton(enabled = !saving, onClick = close) { Text("Готово") }
            },
            dismissButton = { TextButton(enabled = !saving, onClick = {
                if (creating || editing != null) { creating = false; editing = null } else close()
            }) { Text(if (creating || editing != null) "Отмена" else "Закрыть") } })
    }
}
