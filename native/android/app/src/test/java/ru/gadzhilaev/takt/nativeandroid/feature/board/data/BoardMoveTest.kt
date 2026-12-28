package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Test
import ru.gadzhilaev.takt.nativeandroid.BoardWindow
import ru.gadzhilaev.takt.nativeandroid.NativeColumn
import ru.gadzhilaev.takt.nativeandroid.NativeProject
import ru.gadzhilaev.takt.nativeandroid.TaskPage
import ru.gadzhilaev.takt.nativeandroid.parseTask

class BoardMoveTest {
    private fun task(id: String, status: String, position: Double, updated: String = "v1") = parseTask(
        JSONObject().put("id", id).put("project_id", "p").put("status_id", status)
            .put("title", id).put("priority", "medium").put("position", position).put("updated_at", updated)
    )
    private val source = NativeColumn("todo", "К выполнению", "", false, 1.0)
    private val target = NativeColumn("doing", "В работе", "", false, 2.0)
    private val board = BoardWindow(NativeProject("p", "Проект", "", emptyList()), listOf(source, target), mapOf(
        "todo" to TaskPage(listOf(task("a", "todo", 1024.0), task("b", "todo", 2048.0)), 2, 30),
        "doing" to TaskPage(listOf(task("c", "doing", 1024.0)), 1, 30)
    ))

    @Test fun midpointMatchesServerOrderingRules() {
        assertEquals(-1024.0, midpoint(null, 0.0), 0.0)
        assertEquals(2048.0, midpoint(1024.0, null), 0.0)
        assertEquals(0.0, midpoint(-1024.0, 1024.0), 0.0)
        assertEquals(-1024.0, midpoint(0.0, 0.0), 0.0)
    }

    @Test fun previewMovesAcrossColumnsAndRollbackRestoresOnlyThatCard() {
        val move = requireNotNull(board.previewMove("a", "doing", 0))
        assertEquals("doing", move.optimistic.statusId)
        assertEquals(0.0, move.optimistic.position, 0.0)
        val optimistic = board.replace(move.optimistic, move.previous)
        assertEquals(listOf("b"), optimistic.pages.getValue("todo").items.map { it.id })
        assertEquals(listOf("a", "c"), optimistic.pages.getValue("doing").items.map { it.id })
        val latest = optimistic.replace(task("c", "doing", 1024.0, "v2").copy(title = "Обновлено"), task("c", "doing", 1024.0))
        val rolledBack = latest.rollbackMove(move)
        assertEquals(listOf("a", "b"), rolledBack.pages.getValue("todo").items.map { it.id })
        assertEquals("Обновлено", rolledBack.pages.getValue("doing").items.single().title)
    }

    @Test fun rollbackDoesNotReplaceNewerUpdateForMovedCard() {
        val move = requireNotNull(board.previewMove("a", "doing", 0))
        val optimistic = board.replace(move.optimistic, move.previous)
        val newer = optimistic.replace(task("a", "doing", 0.0, "v2").copy(title = "Коллега"), move.optimistic)
        assertSame(newer, newer.rollbackMove(move))
    }

    @Test fun movingWithinColumnReordersUsingNeighborPositions() {
        val move = requireNotNull(board.previewMove("b", "todo", 0))
        assertEquals(0.0, move.optimistic.position, 0.0)
        val reordered = board.replace(move.optimistic, move.previous)
        assertEquals(listOf("b", "a"), reordered.pages.getValue("todo").items.map { it.id })
        assertNotSame(board, reordered)
    }

    @Test fun partialDestinationUsesTheFirstUnloadedNeighborAtItsEnd() {
        val partial = board.copy(pages = board.pages + ("doing" to
            TaskPage(listOf(task("c", "doing", 1024.0), task("d", "doing", 2048.0)), 4, 2)))
        val move = requireNotNull(partial.previewMove("a", "doing", 2, nextPosition = 3072.0))
        assertEquals(2560.0, move.optimistic.position, 0.0)
    }
}
