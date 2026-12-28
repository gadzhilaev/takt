package ru.gadzhilaev.takt.nativeandroid.feature.tasks.data

import java.time.Instant
import java.time.ZoneId
import org.junit.Test

class TaskAuthorTest {
    @Test fun respectsViewerTimeZoneAndMissingTimestamps() {
        val now = Instant.parse("2026-03-30T00:01:00Z")
        val created = "2026-03-29T23:59:00Z"
        check(createdLabel(created, now, ZoneId.of("UTC")) == "вчера в 23:59")
        check(createdLabel(created, now, ZoneId.of("Asia/Tokyo")) == "сегодня в 08:59")
        check(createdLabel("2025-03-28T09:30:01Z", now, ZoneId.of("UTC")) == "28.03.2025 в 09:30")
        check(createdLabel("invalid", now) == null)
        check(createdLabel("", now) == null)
    }
}
