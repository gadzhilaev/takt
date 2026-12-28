package ru.gadzhilaev.takt.nativeandroid.feature.tasks.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import ru.gadzhilaev.takt.nativeandroid.Accent
import ru.gadzhilaev.takt.nativeandroid.Muted
import ru.gadzhilaev.takt.nativeandroid.NativeTask
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.createdLabel

@Composable
internal fun TaskAuthorRow(task: NativeTask, memberName: String?) {
    val author = task.authorName.trim().ifBlank { memberName.orEmpty().trim() }
    val time = createdLabel(task.createdAt)
    if (author.isEmpty() && time == null) return
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (author.isNotEmpty()) {
            Surface(color = Accent.copy(alpha = .14f), shape = CircleShape) {
                Box(Modifier.defaultMinSize(minWidth = 28.dp, minHeight = 28.dp), contentAlignment = Alignment.Center) {
                    Text(author.substring(0, author.offsetByCodePoints(0, 1)).uppercase(),
                        color = Accent, style = MaterialTheme.typography.labelMedium)
                }
            }
        }
        Column(Modifier.weight(1f)) {
            if (author.isNotEmpty()) Text("Автор: $author", fontWeight = FontWeight.Medium,
                style = MaterialTheme.typography.bodyMedium)
            if (time != null) Text(time, color = Muted, style = MaterialTheme.typography.bodySmall)
        }
    }
}
