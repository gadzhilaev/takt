package ru.gadzhilaev.takt.nativeandroid

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
internal fun RhythmScreen(model: Workspace) {
    val daily = model.check ?: return
    val options = listOf("done" to "Сделал", "in_progress" to "В работе", "blocked" to "Застрял")
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Text("Чек-ин на сегодня", style = MaterialTheme.typography.titleLarge) }
        if (daily.startable) {
            item {
                Button(onClick = model::startCheck, enabled = !model.busy) { Text("Начать чек-ин") }
            }
        } else if (daily.items.isEmpty()) {
            item { Text("На сегодня нет вопросов. Назначенные вам задачи появятся здесь при включённом ритме.") }
        } else if (daily.items.all { it.answer.isNotBlank() }) {
            item { Text("Все ответы отправлены", color = Accent) }
        }
        items(daily.items, key = { it.taskId }) { question ->
            val selected = model.replies[question.taskId]
            Surface(shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(question.title, fontWeight = FontWeight.SemiBold)
                    if (question.answer.isNotBlank()) {
                        Text(options.firstOrNull { it.first == question.answer }?.second ?: "Ответ принят", color = Muted)
                    } else {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            options.forEach { (key, title) ->
                                FilterChip(selected = selected?.answer == key, enabled = !model.busy,
                                    onClick = { model.reply(question.taskId, Reply(key, selected?.reason.orEmpty())) },
                                    label = { Text(title) })
                            }
                        }
                        if (selected?.answer == "blocked") {
                            OutlinedTextField(selected.reason, {
                                model.reply(question.taskId, selected.copy(reason = it.take(280)))
                            }, Modifier.fillMaxWidth(), enabled = !model.busy, label = { Text("Что мешает?") }, maxLines = 5)
                        }
                    }
                }
            }
        }
        if (daily.items.any { it.answer.isBlank() }) item {
            Button(onClick = model::sendCheck, enabled = model.replies.isNotEmpty() && !model.busy,
                modifier = Modifier.fillMaxWidth()) { Text("Отправить ответы") }
        }
    }
}

@Composable
internal fun SummaryScreen(model: Workspace) {
    val report = model.digest ?: return
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("day" to "День", "week" to "Неделя", "month" to "Месяц").forEach { (key, label) ->
                    FilterChip(selected = model.period == key, enabled = !model.busy,
                        onClick = { model.changePeriod(key) }, label = { Text(label) })
                }
            }
            Text("${report.start} — ${report.end}", color = Muted)
            report.participation?.let { Text("Ответили на чек-ин · $it%") }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Получать сводку", Modifier.weight(1f))
                Switch(checked = report.subscribed, enabled = !model.busy, onCheckedChange = model::subscribe)
            }
        }
        report.groups.forEach { group ->
            item { Label("${group.title} · ${group.count}") }
            items(group.tasks) { task ->
                Surface(onClick = { model.openTask(task.id) }, enabled = !model.busy,
                    modifier = Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.medium) {
                    Column(Modifier.padding(14.dp)) {
                        Text(task.title)
                        if (task.reason.isNotBlank()) Text(task.reason, color = Muted)
                    }
                }
            }
        }
    }
}
