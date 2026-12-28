package ru.gadzhilaev.takt.nativeandroid.feature.board.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.Instant
import kotlinx.coroutines.delay
import ru.gadzhilaev.takt.nativeandroid.Muted
import ru.gadzhilaev.takt.nativeandroid.NativeTask
import ru.gadzhilaev.takt.nativeandroid.feature.board.data.CardTiming

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun TaskTiming(task: NativeTask, done: Boolean, priority: @Composable () -> Unit) {
    val clock = remember(task, done) { CardTiming(task, done) }
    // LazyColumn disposes the ticker when this row leaves the viewport.
    val now by produceState(Instant.now(), clock) {
        do {
            value = Instant.now()
            delay(if (done) 60_000L else 30_000L)
        } while (!done || task.due.isNotBlank())
    }
    val dark = isSystemInDarkTheme()
    val small = MaterialTheme.typography.labelSmall.copy(fontSize = 11.sp)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp)) {
        priority()
        clock.elapsed(now)?.let { time ->
            val title = if (done) "Время решения" else "С момента создания"
            Text(time, Modifier.align(Alignment.CenterVertically).semantics {
                contentDescription = "$title, $time"
            }, style = small, color = Muted)
        }
    }
    if (clock.blocked) {
        val color = if (dark) Color(0xFFE0A146) else Color(0xFFA54920)
        Surface(shape = RoundedCornerShape(16.dp), color = color.copy(alpha = .11f)) {
            Text("Застряла", Modifier.padding(horizontal = 7.dp, vertical = 2.dp),
                color = color, style = small, fontWeight = FontWeight.Medium)
        }
        clock.reason?.let { reason ->
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Surface(Modifier.width(2.dp).fillMaxHeight(), color = color) {}
                Text(reason, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodySmall, color = Muted)
            }
        }
    }
    clock.deadline(now)?.let { text ->
        val overdue = clock.overdue(now)
        Text(text, style = small, color = if (!overdue) Muted else if (dark) Color(0xFFFFAAAA) else Color(0xFFAA3333))
    }
}
