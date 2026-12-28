package ru.gadzhilaev.takt.nativeandroid.feature.tasks.data

import ru.gadzhilaev.takt.nativeandroid.BoardWindow
import ru.gadzhilaev.takt.nativeandroid.NativeProject
import ru.gadzhilaev.takt.nativeandroid.NativeTask

internal fun canDeleteTask(project: NativeProject, userId: String, task: NativeTask): Boolean =
    userId.isNotBlank() && task.projectId == project.id && project.canEdit(userId) && task.authorId.isNotBlank() && task.authorId == userId

/** A confirmed delete must survive a failed reload without dropping other columns. */
internal fun BoardWindow.withoutDeletedTask(id: String): BoardWindow {
    val entry = pages.entries.firstOrNull { (_, page) -> page.items.any { it.id == id } } ?: return this
    val page = entry.value
    val next = page.copy(items = page.items.filterNot { it.id == id }, total = page.total - 1)
    return copy(pages = pages + (entry.key to next))
}
