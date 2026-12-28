package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import ru.gadzhilaev.takt.nativeandroid.BoardWindow
import ru.gadzhilaev.takt.nativeandroid.NativeTask
import ru.gadzhilaev.takt.nativeandroid.cardOrder

internal data class BoardMove(val previous: NativeTask, val optimistic: NativeTask)

/** Mirrors frontend/src/lib/board-position.ts and the backend's ascending order. */
internal fun midpoint(before: Double?, after: Double?): Double = when {
    before == null && after == null -> 0.0
    before == null -> after!! - 1024.0
    after == null -> before + 1024.0
    before == after -> before - 1024.0
    else -> before / 2.0 + after / 2.0
}

internal fun BoardWindow.previewMove(
    taskId: String,
    statusId: String,
    insertion: Int,
    nextPosition: Double? = null
): BoardMove? {
    val previous = pages.values.asSequence().flatMap { it.items.asSequence() }.firstOrNull { it.id == taskId }
        ?: return null
    require(statusId in pages)
    val destination = pages.getValue(statusId).items.filterNot { it.id == taskId }.sortedWith(cardOrder)
    val index = insertion.coerceIn(0, destination.size)
    val before = destination.getOrNull(index - 1)?.position
    val after = destination.getOrNull(index)?.position ?: nextPosition
    val position = midpoint(before, after)
    return BoardMove(previous, previous.copy(statusId = statusId, position = position))
}

/** Undo only while the same card still carries this operation's optimistic values. */
internal fun BoardWindow.rollbackMove(move: BoardMove): BoardWindow {
    val current = pages.values.asSequence().flatMap { it.items.asSequence() }
        .firstOrNull { it.id == move.optimistic.id } ?: return this
    if (current.updatedAt != move.previous.updatedAt || current.statusId != move.optimistic.statusId ||
        current.position != move.optimistic.position) return this
    return replace(move.previous, move.optimistic)
}
