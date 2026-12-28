package ru.gadzhilaev.takt.nativeandroid

import org.json.JSONArray
import org.json.JSONObject

internal fun JSONObject.text(key: String) = if (isNull(key)) "" else getString(key)
internal fun JSONObject.rows(key: String): List<JSONObject> {
    val items = optJSONArray(key) ?: return emptyList()
    return List(items.length()) { items.getJSONObject(it) }
}

internal data class Member(val id: String, val name: String, val role: String)
internal data class NativeProject(
    val id: String, val name: String, val description: String, val members: List<Member>,
    val archived: Boolean = false, val isDefault: Boolean = false
) {
    fun canEdit(userId: String) = members.any { it.id == userId && it.role in setOf("admin", "member") }
    fun isAdmin(userId: String) = members.any { it.id == userId && it.role == "admin" }
    fun isViewer(userId: String) = members.any { it.id == userId && it.role == "viewer" }
}
internal data class NativeColumn(
    val id: String, val name: String, val color: String, val done: Boolean, val position: Double
)
internal data class Attachment(val id: String, val name: String, val bytes: Long)
internal data class NativeTask(
    val id: String, val projectId: String, val statusId: String, val title: String,
    val description: String, val priority: String, val updatedAt: String, val position: Double,
    val assignees: List<String>, val resultText: String, val completed: Boolean,
    val hasResultSupport: Boolean, val files: List<Attachment>, val resultFiles: List<Attachment>,
    val due: String, val blocked: String, val authorId: String = "",
    val createdAt: String = "", val closedAt: String = "",
    val statusEnteredAt: String = "", val blockedAt: String = "", val authorName: String = ""
)
internal data class TaskPage(val items: List<NativeTask>, val total: Int, val pageSize: Int)
internal data class CheckItem(val taskId: String, val title: String, val answer: String)
internal data class DailyCheck(val id: String, val items: List<CheckItem>, val startable: Boolean)
internal data class Reply(val answer: String, val reason: String = "") {
    fun json(taskId: String): JSONObject {
        require(answer in listOf("done", "blocked", "in_progress"))
        val data = JSONObject().put("task_id", taskId).put("answer", answer)
        if (answer == "blocked" && reason.isNotBlank()) data.put("reason", reason.trim().take(280))
        return data
    }
}
internal data class SummaryTask(val id: String, val title: String, val reason: String)
internal data class SummaryGroup(val title: String, val count: Int, val tasks: List<SummaryTask>)
internal data class Digest(
    val start: String, val end: String, val participation: Int?, val subscribed: Boolean,
    val groups: List<SummaryGroup>
)

internal fun parseProject(json: JSONObject) = NativeProject(
    json.getString("id"), json.getString("name"), json.text("description"),
    json.rows("members").map { Member(it.getString("user_id"), it.getString("name"), it.text("role")) },
    json.optBoolean("is_archived"), json.optBoolean("is_default")
)

internal fun parseTask(json: JSONObject): NativeTask {
    fun files(key: String) = json.rows(key).map {
        Attachment(it.getString("id"), it.getString("filename"), it.optLong("size_bytes"))
    }
    return NativeTask(
        json.getString("id"), json.getString("project_id"), json.getString("status_id"),
        json.getString("title"), json.text("description"), json.getString("priority"),
        json.getString("updated_at"), json.getDouble("position"),
        json.rows("assignees").map { it.getString("id") }, json.text("result_text"),
        !json.isNull("closed_at"), json.has("result_text"), files("attachments"),
        files("result_attachments"), json.text("due_date"), json.text("blocked_reason"), json.text("author_id"),
        json.text("created_at"), json.text("closed_at"), json.text("status_entered_at"), json.text("blocked_at"),
        json.optJSONObject("author")?.text("name").orEmpty()
    )
}

internal fun parseCheck(json: JSONObject) = DailyCheck(
    json.getString("id"),
    json.rows("items").map { CheckItem(it.getString("task_id"), it.getString("title"), it.text("answer")) },
    false
)

internal fun parseDigest(json: JSONObject): Digest {
    val period = json.getJSONObject("period")
    val counts = json.getJSONObject("summary")
    return Digest(
        period.getString("start"), period.getString("end"),
        if (counts.isNull("participation")) null else counts.getInt("participation"),
        json.getJSONObject("viewer").getBoolean("subscribed"),
        listOf("done" to "Сделано", "stuck" to "Застряли", "overdue" to "Просрочено",
            "due_soon" to "Скоро срок").map { (key, title) ->
            SummaryGroup(title, counts.getInt(key), json.rows(key).map {
                SummaryTask(it.getString("task_id"), it.getString("title"), it.text("reason"))
            })
        }
    )
}

internal data class TaskDraft(
    val title: String, val description: String, val statusId: String, val priority: String,
    val people: List<String>, val result: String, val due: String = ""
) {
    fun payload(project: String, requestId: String, original: NativeTask?, done: Boolean): JSONObject {
        require(title.isNotBlank() && title.trim().length <= 500 && people.isNotEmpty())
        return JSONObject().apply {
            if (original == null) {
                put("project_id", project)
                put("request_id", requestId)
            } else put("expected_updated_at", original.updatedAt)
            if (title.trim() != original?.title) put("title", title.trim())
            if (description != original?.description) put("description", description)
            if (due != original?.due.orEmpty()) put("due_date", if (due.isEmpty()) JSONObject.NULL else due)
            if (priority != original?.priority) put("priority", priority)
            if (statusId != original?.statusId) put("status_id", statusId)
            if (people.toSet() != original?.assignees?.toSet()) put("assignee_ids", JSONArray(people.distinct()))
            if (done && original?.hasResultSupport == true && result.trim() != original.resultText) {
                put("result_text", if (result.isBlank()) JSONObject.NULL else result.trim())
            }
        }
    }

    companion object {
        fun from(task: NativeTask) = TaskDraft(
            task.title, task.description, task.statusId, task.priority, task.assignees, task.resultText, task.due
        )
    }
}
