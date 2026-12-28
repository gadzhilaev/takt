package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import ru.gadzhilaev.takt.nativeandroid.NativeColumn

internal data class ColumnSettings(val name: String, val color: String, val done: Boolean) {
    val title get() = name.trim()
    val valid get() = title.isNotEmpty() && title.codePointCount(0, title.length) <= 100 && color.matches(Regex("^#[0-9a-fA-F]{6}$"))

    companion object {
        val accents = listOf("#607FA4", "#347FA4", "#9062B8", "#398A62", "#7B8794", "#A8895C", "#C45C4A", "#3D8B7A", "#B06A2B", "#5B6FCF")
        fun unused(columns: List<NativeColumn>): String {
            val used = columns.map { it.color.trim().uppercase() }.toSet()
            return accents.firstOrNull { it !in used } ?: "#607FA4"
        }
        fun canRemove(id: String, target: String?, total: Int, columns: List<NativeColumn>) =
            columns.size > 1 && columns.any { it.id == id } && total >= 0 &&
                if (total == 0) target == null || columns.any { it.id == target && target != id }
                else columns.any { it.id == target && target != id }
    }
}
