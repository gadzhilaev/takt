package ru.gadzhilaev.takt.nativeandroid.feature.board.ui

import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.input.pointer.pointerInput

internal data class BoardDrop(val statusId: String, val insertion: Int)
internal data class DragPointer(val taskId: String, val sourceIndex: Int?, val point: Offset, val drop: BoardDrop?)
private data class CardBounds(val id: String, val statusId: String, val index: Int, val rect: Rect)

internal class BoardDragState {
    var active by mutableStateOf<DragPointer?>(null)
        private set
    var viewport by mutableStateOf<Rect?>(null)
        private set
    private val columns = mutableMapOf<String, Rect>()
    private val itemCounts = mutableMapOf<String, Int>()
    private val cards = mutableMapOf<String, CardBounds>()
    private val lists = mutableMapOf<String, LazyListState>()

    fun registerViewport(coordinates: LayoutCoordinates) { viewport = coordinates.boundsInRoot() }
    fun registerColumn(id: String, itemCount: Int, coordinates: LayoutCoordinates) {
        columns[id] = coordinates.boundsInRoot()
        itemCounts[id] = itemCount
        refreshDrop()
    }
    fun registerList(id: String, list: LazyListState) { lists[id] = list }
    suspend fun scrollListAtEdge(id: String, y: Float, edge: Float) {
        val bounds = columns[id] ?: return
        val list = lists[id] ?: return
        when {
            y < bounds.top + edge && y > bounds.top + edge / 2 -> list.scrollBy(-72f)
            y > bounds.bottom - edge -> list.scrollBy(72f)
        }
    }
    fun registerCard(id: String, statusId: String, index: Int, coordinates: LayoutCoordinates) {
        cards[id] = CardBounds(id, statusId, index, coordinates.boundsInRoot())
        refreshDrop()
    }
    fun unregisterCard(id: String) { cards.remove(id); refreshDrop() }

    fun start(taskId: String, point: Offset) {
        val source = cards[taskId]?.index
        active = DragPointer(taskId, source, point, resolve(taskId, source, point))
    }
    fun move(point: Offset) {
        active?.let { active = it.copy(point = point, drop = resolve(it.taskId, it.sourceIndex, point)) }
    }
    fun finish(): BoardDrop? = active?.drop.also { active = null }
    fun cancel() { active = null }

    private fun refreshDrop() {
        active?.let { current ->
            val updated = current.copy(drop = resolve(current.taskId, current.sourceIndex, current.point))
            if (updated != current) active = updated
        }
    }

    private fun resolve(taskId: String, sourceIndex: Int?, point: Offset): BoardDrop? {
        val column = columns.entries.firstOrNull { it.value.contains(point) } ?: return null
        val rows = cards.values.filter { it.statusId == column.key && it.id != taskId }.sortedBy { it.index }
        var index = rows.firstOrNull { point.y < it.rect.center.y }?.index
            ?: (rows.lastOrNull()?.index?.plus(1) ?: itemCounts[column.key] ?: 0)
        if (sourceIndex != null && column.key == cards[taskId]?.statusId && sourceIndex < index) index--
        return BoardDrop(column.key, index)
    }
}

internal fun Modifier.longPressBoardDrag(
    taskId: String,
    enabled: Boolean,
    state: BoardDragState,
    onDrop: (BoardDrop) -> Unit
): Modifier = composed {
    var coordinates by remember { mutableStateOf<LayoutCoordinates?>(null) }
    onGloballyPositioned { coordinates = it }.pointerInput(taskId, enabled, state) {
        if (!enabled) return@pointerInput
        detectDragGesturesAfterLongPress(
            onDragStart = { local -> coordinates?.let { state.start(taskId, it.localToRoot(local)) } },
            onDrag = { change, _ -> coordinates?.let { state.move(it.localToRoot(change.position)) }; change.consume() },
            onDragEnd = { state.finish()?.let(onDrop) },
            onDragCancel = state::cancel
        )
    }
}
