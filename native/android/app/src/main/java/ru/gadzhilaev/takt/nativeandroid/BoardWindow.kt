package ru.gadzhilaev.takt.nativeandroid

import org.json.JSONObject

internal fun parseColumn(row: JSONObject) = NativeColumn(
    row.getString("id"), row.getString("name"), row.text("color"),
    row.getBoolean("is_done"), row.getDouble("position")
)

internal fun parsePage(data: JSONObject, expectedPage: Int): TaskPage {
    require(data.getInt("page") == expectedPage)
    val rows = data.getJSONArray("items")
    val page = TaskPage(List(rows.length()) { parseTask(rows.getJSONObject(it)) },
        data.getInt("total"), data.getInt("page_size"))
    require(page.pageSize in 1..1000 && page.total >= 0)
    val remaining = page.total - (expectedPage - 1) * page.pageSize
    require(page.items.size == remaining.coerceIn(0, page.pageSize))
    require(page.items.map { it.id }.distinct().size == page.items.size)
    return page
}

internal fun parseBoard(data: JSONObject, projectId: String): BoardWindow {
    val project = parseProject(data.getJSONObject("project"))
    require(project.id == projectId)
    val statuses = data.getJSONArray("statuses")
    val columns = List(statuses.length()) { parseColumn(statuses.getJSONObject(it)) }
    val raw = data.getJSONObject("pages")
    require(raw.length() == columns.size)
    val pages = columns.associate { it.id to parsePage(raw.getJSONObject(it.id), 1) }
    return BoardWindow(project, columns, pages)
}

internal val cardOrder = compareBy<NativeTask> { it.position }.thenBy { it.id }

// Keep the complete count separate from the loaded rows. A local move can leave
// the last page partly filled, so the next request must start at that page.
internal data class BoardWindow(
    val project: NativeProject,
    val columns: List<NativeColumn>,
    val pages: Map<String, TaskPage>
) {
    val partial = pages.values.any { it.items.size < it.total }
    init {
        require(columns.size == pages.size && columns.all { pages.containsKey(it.id) })
        require(columns.map { it.id }.distinct().size == columns.size)
        val seen = hashSetOf<String>()
        pages.forEach { (id, page) ->
            require(page.pageSize > 0 && page.total >= page.items.size)
            require(page.items.all { it.projectId == project.id && it.statusId == id && seen.add(it.id) })
        }
    }

    fun merge(column: String, next: TaskPage): BoardWindow {
        val current = pages.getValue(column)
        require(current.pageSize == next.pageSize)
        val offset = current.items.size / current.pageSize * current.pageSize
        val rows = current.items.take(minOf(offset, next.total)) + next.items
        return copy(pages = pages + (column to next.copy(items = rows)))
    }

    fun replace(saved: NativeTask, previous: NativeTask?): BoardWindow {
        require(saved.projectId == project.id && saved.statusId in pages)
        val source = pages.entries.firstOrNull { (_, page) -> page.items.any { it.id == saved.id } }?.key
        val old = source ?: previous?.statusId
        val updated = pages.mapValues { (id, page) ->
            when {
                id == saved.statusId -> {
                    // A notification can open an item below the loaded range.
                    if (source == null && old == id && page.items.size < page.total) return@mapValues page
                    val rows = (page.items.filterNot { it.id == saved.id } + saved).sortedWith(cardOrder)
                    val total = page.total + if (old == id) 0 else 1
                    page.copy(items = rows, total = maxOf(total, rows.size))
                }
                id == old -> {
                    val rows = page.items.filterNot { it.id == saved.id }
                    page.copy(items = rows, total = maxOf(rows.size, page.total - 1))
                }
                else -> page
            }
        }
        return copy(pages = updated)
    }
}
