package ru.gadzhilaev.takt.nativeandroid.feature.tasks.data

import org.json.JSONObject
import ru.gadzhilaev.takt.nativeandroid.text

internal data class TaskActivity(
    val id: String,
    val action: String,
    val field: String,
    val summary: String,
    val userName: String,
    val createdAt: String
)

internal fun JSONObject.toTaskActivity() = TaskActivity(
    id = text("id"),
    action = text("action"),
    field = text("field"),
    summary = text("summary"),
    userName = optJSONObject("user")?.text("name").orEmpty().ifBlank { "Участник" },
    createdAt = text("created_at")
)

internal fun isVisibleTaskActivity(item: TaskActivity): Boolean =
    item.action.lowercase() in setOf("moved", "status_changed", "checkin") || item.field == "status_id"
