package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import org.json.JSONObject
import org.junit.Test
import ru.gadzhilaev.takt.nativeandroid.parseTask

class CardTimingTest {
    private val task = parseTask(JSONObject("""{
        "id":"a","project_id":"p","status_id":"c","priority":"medium","position":0,"title":"Защита",
        "created_at":"2026-03-22T21:24:00Z","status_entered_at":"2026-03-23T00:01:00Z",
        "closed_at":"2026-03-23T00:24:01Z","updated_at":"2026-03-23T12:09:00Z",
        "blocked_at":"2026-03-23T02:05:00Z","blocked_reason":" Жду ответ ",
        "due_date":"2026-03-24T00:10:00+00:00"
    }"""))
    private val now = Instant.parse("2026-03-23T23:12:00Z")

    @Test fun keepsCreationAcrossMovesAndUsesRealClosingTime() {
        val open = CardTiming(task, false)
        val done = CardTiming(task, true)
        check(open.elapsed(now) == "1 д., 1 ч.")
        check(open.reason == "Жду ответ" && done.reason == null)
        check(done.elapsed(now) == "3 ч." && done.elapsed(now.plusSeconds(86400)) == "3 ч.")
        check(CardTiming(task.copy(createdAt = ""), true).elapsed(now) == null)
        check(CardTiming(task.copy(closedAt = ""), true).elapsed(now) == "2 ч., 37 мин.")
    }

    @Test fun handlesDeadlineBoundaryAndLocalCalendar() {
        val open = CardTiming(task, false)
        val done = CardTiming(task, true)
        check(open.deadline(now) == "до сдачи 58 мин.")
        check(!open.overdue(now.plusSeconds(3480)))
        check(open.overdue(now.plusSeconds(3481)))
        check(open.deadline(now.plusSeconds(3600)) == "просрочено 2 мин.")
        check(!done.overdue(now.plusSeconds(3600)))
        check(done.deadline(now, ZoneId.of("Asia/Tokyo")) == "сегодня 09:10")
        check(done.deadline(now, ZoneId.of("UTC")) == "завтра 00:10")
        check(CardTiming(task.copy(due = "bad"), false).deadline(now) == null)
    }

    @Test fun clampsClockSkewAndFormatsOnlyTwoLargestUnits() {
        check(cardDuration(Duration.ofSeconds(-300)) == "сейчас")
        check(cardDuration(Duration.ofSeconds(59)) == "сейчас")
        check(cardDuration(Duration.ofMinutes(62)) == "1 ч., 2 мин.")
        check(cardDuration(Duration.ofDays(15)) == "2 нед., 1 д.")
    }
}
