package ru.gadzhilaev.takt.nativeandroid.feature.tasks.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.launch
import ru.gadzhilaev.takt.nativeandroid.Workspace
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.TaskActivity

@Composable
internal fun TaskHistorySection(model: Workspace, taskId: String) {
    var expanded by rememberSaveable(taskId) { mutableStateOf(false) }
    var loading by remember(taskId) { mutableStateOf(false) }
    var loaded by remember(taskId) { mutableStateOf(false) }
    var items by remember(taskId) { mutableStateOf(emptyList<TaskActivity>()) }
    var error by remember(taskId) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    suspend fun load() {
        loading = true
        error = null
        try {
            items = model.taskActivity(taskId)
            loaded = true
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            error = "Не удалось загрузить историю."
        } finally { loading = false }
    }

    LaunchedEffect(taskId) { load() }
    if (loaded && items.isEmpty() && error == null) return
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        OutlinedButton(onClick = { expanded = !expanded }, modifier = Modifier.fillMaxWidth()) {
            Text(if (expanded) "Скрыть историю" else "История")
        }
        if (expanded) {
            when {
                loading -> Text("Загрузка…", color = MaterialTheme.colorScheme.onSurfaceVariant)
                error != null -> Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(error!!, modifier = Modifier.weight(1f), color = MaterialTheme.colorScheme.error)
                    TextButton(onClick = { scope.launch { load() } }) { Text("Повторить") }
                }
                items.isEmpty() -> Text("История пока пуста.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                else -> items.forEach { item -> HistoryRow(item) }
            }
        }
    }
}

@Composable
private fun HistoryRow(item: TaskActivity) {
    val timestamp = remember(item.createdAt) {
        runCatching {
            Instant.parse(item.createdAt).atZone(ZoneId.systemDefault())
                .format(DateTimeFormatter.ofPattern("dd.MM.yyyy, HH:mm"))
        }.getOrNull()
    }
    Surface(color = MaterialTheme.colorScheme.surface, shape = MaterialTheme.shapes.small) {
        Column(Modifier.fillMaxWidth().padding(11.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(item.userName, fontWeight = FontWeight.SemiBold)
            Text(item.summary.ifBlank { "Изменил(а) задачу" })
            timestamp?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.labelSmall) }
        }
    }
}
