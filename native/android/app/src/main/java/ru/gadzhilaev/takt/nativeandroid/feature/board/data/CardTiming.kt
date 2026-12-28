package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import ru.gadzhilaev.takt.nativeandroid.NativeTask

internal fun cardDuration(interval: Duration): String {
    val minutes = interval.toMinutes().coerceAtLeast(0)
    if (minutes == 0L) return "сейчас"
    if (minutes < 60) return "$minutes мин."
    fun label(value: Long, unit: String, rem: Long, next: String) =
        "$value $unit" + if (rem > 0) ", $rem $next" else ""
    val hours = minutes / 60
    val days = hours / 24
    return when {
        days >= 7 -> label(days / 7, "нед.", days % 7, "д.")
        days > 0 -> label(days, "д.", hours % 24, "ч.")
        else -> label(hours, "ч.", minutes % 60, "мин.")
    }
}

private fun String.timestamp() = takeIf { it.isNotBlank() }?.let {
    runCatching { Instant.parse(it) }.getOrNull()
}

internal class CardTiming(task: NativeTask, private val done: Boolean) {
    private val fallback = task.statusEnteredAt.ifBlank { task.updatedAt }
    private val start = task.createdAt.ifBlank { if (done) "" else fallback }.timestamp()
    private val end = task.closedAt.ifBlank { fallback }.timestamp()
    private val due = task.due.timestamp()
    val blocked = !done && task.blockedAt.isNotBlank()
    val reason = task.blocked.trim().takeIf { blocked && it.isNotEmpty() }

    fun elapsed(now: Instant): String? {
        val finish = if (done) end ?: return null else now
        return start?.let { cardDuration(Duration.between(it, finish)) }
    }

    fun overdue(now: Instant) = !done && due?.isBefore(now) == true

    fun deadline(now: Instant, zone: ZoneId = ZoneId.systemDefault()): String? {
        val date = due ?: return null
        if (!done) {
            val prefix = if (overdue(now)) "просрочено " else "до сдачи "
            return prefix + cardDuration(Duration.between(now, date).abs())
        }
        val today = now.atZone(zone).toLocalDate()
        val local = date.atZone(zone)
        val day = when (ChronoUnit.DAYS.between(today, local.toLocalDate())) {
            0L -> "сегодня"
            1L -> "завтра"
            -1L -> "вчера"
            else -> local.format(DateTimeFormatter.ofPattern(if (local.year == today.year) "dd.MM" else "dd.MM.yyyy", Locale.ROOT))
        }
        return day + " " + local.format(DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT))
    }
}
