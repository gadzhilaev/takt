package ru.gadzhilaev.takt.nativeandroid

import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal enum class DraftField(val prompt: String) {
    Title("название"), Description("описание"), Status("столбец"), Priority("срочность"),
    People("исполнителей"), Result("результат"), Due("срок");

    fun copyValue(to: TaskDraft, from: TaskDraft): TaskDraft = when (this) {
        Title -> to.copy(title = from.title)
        Description -> to.copy(description = from.description)
        Status -> to.copy(statusId = from.statusId)
        Priority -> to.copy(priority = from.priority)
        People -> to.copy(people = from.people)
        Result -> to.copy(result = from.result)
        Due -> to.copy(due = from.due)
    }

    private fun instant(value: String) = runCatching { OffsetDateTime.parse(value).toInstant() }.getOrNull()

    fun same(a: TaskDraft, b: TaskDraft): Boolean = when (this) {
        People -> a.people.toSet() == b.people.toSet()
        Due -> a.due == b.due || (instant(a.due)?.let { it == instant(b.due) } == true)
        else -> copyValue(a, b) == a
    }

    fun display(value: TaskDraft, columns: List<NativeColumn>, names: Map<String, String>): String = when (this) {
        Title -> value.title
        Description -> value.description
        Status -> columns.firstOrNull { it.id == value.statusId }?.name ?: "Столбец удалён"
        Priority -> priorityLabel(value.priority)
        People -> value.people.joinToString { names[it] ?: "Бывший участник" }
        Result -> value.result
        Due -> instant(value.due)?.atZone(ZoneId.systemDefault())
            ?.format(DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm")) ?: "Без срока"
    }.ifBlank { "Пусто" }
}

internal fun Editor.nextConflict(): DraftField? {
    val server = TaskDraft.from(conflict ?: return null)
    return DraftField.entries.firstOrNull {
        !it.same(draft, initial) && !it.same(server, initial) && !it.same(draft, server)
    }
}

internal fun Editor.compareWith(latest: NativeTask): Editor {
    val compared = copy(conflict = latest)
    return if (compared.nextConflict() == null) compared.resolve(keep = true) else compared
}

// Apply a decision only to the selected field. Retain the original values for other conflicts.
internal fun Editor.chooseFirst(keep: Boolean): Editor {
    val latest = conflict ?: return this
    val field = nextConflict() ?: return resolve(true)
    val version = TaskDraft.from(latest)
    return copy(
        draft = if (keep) draft else field.copyValue(draft, version),
        initial = field.copyValue(initial, version)
    ).compareWith(latest)
}

internal fun Editor.canSubmit(columns: List<NativeColumn>): Boolean {
    val status = columns.find { it.id == draft.statusId } ?: return false
    return conflict == null && dirty && draft.title.isNotBlank() && draft.people.isNotEmpty() &&
        draft.people.all { id -> project.members.any { it.id == id } } &&
        (draft.result == initial.result || status.done && original?.hasResultSupport == true)
}
