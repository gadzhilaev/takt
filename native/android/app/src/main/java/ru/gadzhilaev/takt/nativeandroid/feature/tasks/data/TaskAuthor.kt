package ru.gadzhilaev.takt.nativeandroid.feature.tasks.data

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

internal fun createdLabel(
    iso: String,
    now: Instant = Instant.now(),
    zone: ZoneId = ZoneId.systemDefault()
): String? {
    val local = runCatching { Instant.parse(iso).atZone(zone) }.getOrNull() ?: return null
    val date = when (ChronoUnit.DAYS.between(local.toLocalDate(), now.atZone(zone).toLocalDate())) {
        0L -> "сегодня"
        1L -> "вчера"
        else -> local.format(DateTimeFormatter.ofPattern("dd.MM.yyyy", Locale.ROOT))
    }
    return date + " в " + local.format(DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT))
}
