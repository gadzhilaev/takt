package ru.gadzhilaev.takt.nativeandroid.feature.projects.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import ru.gadzhilaev.takt.nativeandroid.Member
import ru.gadzhilaev.takt.nativeandroid.NativeProject
import ru.gadzhilaev.takt.nativeandroid.R
import ru.gadzhilaev.takt.nativeandroid.feature.projects.data.memberInitials

@Composable
internal fun ProjectListRow(
    item: NativeProject,
    userId: String,
    enabled: Boolean,
    onOpen: () -> Unit,
    onRename: (String) -> Unit,
    onDelete: () -> Unit,
    onLeave: () -> Unit
) {
    var menu by remember(item.id) { mutableStateOf(false) }
    var dialog by remember(item.id) { mutableStateOf<String?>(null) }
    var name by remember(item.id) { mutableStateOf(item.name) }
    val admin = item.isAdmin(userId)
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Surface(onClick = onOpen, enabled = enabled, color = Color.Transparent, modifier = Modifier.weight(1f)) {
                Column(Modifier.padding(start = 16.dp, end = 8.dp, top = 14.dp, bottom = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(item.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Medium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (item.description.isNotBlank()) Text(item.description, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
            if (item.members.isNotEmpty()) MemberStack(item.members)
            IconButton(onClick = { menu = true }, enabled = enabled,
                modifier = Modifier.semantics { contentDescription = "Действия проекта ${item.name}" }) {
                Text("⋮", style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (admin) {
                    DropdownMenuItem(text = { Text("Переименовать") }, onClick = {
                        name = item.name; dialog = "rename"; menu = false
                    })
                    if (!item.isDefault) DropdownMenuItem(text = { Text("Удалить проект") }, onClick = {
                        dialog = "delete"; menu = false
                    })
                } else DropdownMenuItem(text = { Text("Выйти из проекта") }, onClick = {
                    dialog = "leave"; menu = false
                })
            }
        }
        if (item.members.isNotEmpty()) Text(item.members.joinToString(" · ") { roleLabel(it) },
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 9.dp),
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    when (dialog) {
        "rename" -> AlertDialog(onDismissRequest = { if (enabled) dialog = null },
            title = { Text("Переименовать проект") },
            text = { OutlinedTextField(name, { name = it.take(800) }, label = { Text("Название") }, singleLine = true) },
            confirmButton = { TextButton(enabled = enabled && name.trim().isNotEmpty() && name.trim() != item.name,
                onClick = { dialog = null; onRename(name) }) { Text("Сохранить") } },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text("Отмена") } })
        "delete", "leave" -> {
            val deleting = dialog == "delete"
            AlertDialog(onDismissRequest = { if (enabled) dialog = null },
                title = { Text(if (deleting) "Удалить проект?" else "Выйти из проекта?") },
                text = { Text(if (deleting) "Проект «${item.name}» и его задачи будут удалены." else
                    "Вы потеряете доступ к проекту «${item.name}».") },
                confirmButton = { TextButton(enabled = enabled, onClick = {
                    dialog = null
                    if (deleting) onDelete() else onLeave()
                }) { Text(if (deleting) "Удалить" else "Выйти") } },
                dismissButton = { TextButton(onClick = { dialog = null }) { Text("Отмена") } })
        }
    }
}

@Composable
private fun MemberStack(members: List<Member>) {
    Row(horizontalArrangement = Arrangement.spacedBy((-5).dp), verticalAlignment = Alignment.CenterVertically) {
        members.take(4).forEach { member ->
            val initials = memberInitials(member.name)
            Box(Modifier.size(27.dp).clip(CircleShape).background(MaterialTheme.colorScheme.secondaryContainer)
                .semantics { contentDescription = "${member.name}, ${roleLabel(member)}" },
                contentAlignment = Alignment.Center) {
                Text(initials, color = MaterialTheme.colorScheme.onSecondaryContainer,
                    style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold)
            }
        }
        if (members.size > 4) Text("+${members.size - 4}", style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(start = 8.dp))
    }
}

private fun roleLabel(member: Member) = when (member.role) {
    "admin" -> "${member.name}: администратор"
    "member" -> "${member.name}: участник"
    "viewer" -> "${member.name}: наблюдатель"
    else -> "${member.name}: ${member.role}"
}
