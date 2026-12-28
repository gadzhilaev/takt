package ru.gadzhilaev.takt.nativeandroid.feature.tasks.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import ru.gadzhilaev.takt.nativeandroid.Member
import ru.gadzhilaev.takt.nativeandroid.NativeProject
import ru.gadzhilaev.takt.nativeandroid.NativeTask
import ru.gadzhilaev.takt.nativeandroid.NativeColumn
import ru.gadzhilaev.takt.nativeandroid.BoardWindow
import ru.gadzhilaev.takt.nativeandroid.TaskPage

class TaskActivityTest {
    @Test fun deletionRequiresEditableMembershipAndTaskAuthorship() {
        val project = NativeProject("p", "P", "", listOf(
            Member("u", "User", "member"), Member("v", "Viewer", "viewer")
        ))
        val task = NativeTask("t", "p", "s", "T", "", "medium", "v1", 0.0,
            listOf("u"), "", false, false, emptyList(), emptyList(), "", "", "u")
        assertTrue(canDeleteTask(project, "u", task))
        assertFalse(canDeleteTask(project, "v", task))
        assertFalse(canDeleteTask(project, "v", task.copy(authorId = "v")))
        assertFalse(canDeleteTask(project, "u", task.copy(projectId = "other")))
        assertFalse(canDeleteTask(project, "u", task.copy(authorId = "other")))
    }

    @Test fun confirmedDeletionKeepsOtherCardsAndDoesNotCountTwice() {
        val project = NativeProject("p", "P", "", emptyList())
        val task = NativeTask("t", "p", "s", "T", "", "medium", "v1", 0.0,
            listOf("u"), "", false, false, emptyList(), emptyList(), "", "", "u")
        val initial = BoardWindow(project, listOf(NativeColumn("s", "Первый", "", false, 1.0)),
            mapOf("s" to TaskPage(listOf(task, task.copy(id = "sibling")), 59, 2)))
        val updated = initial.withoutDeletedTask("t").withoutDeletedTask("t")
        assertEquals(58, updated.pages.getValue("s").total)
        assertEquals("sibling", updated.pages.getValue("s").items.single().id)
        assertEquals(59, initial.pages.getValue("s").total)
    }

    @Test fun onlyStatusMovesAndCheckinsAreVisible() {
        val moved = JSONObject("""{"id":"1","action":"moved","summary":"Перенёс задачу"}""").toTaskActivity()
        val checkin = JSONObject("""{"id":"2","action":"checkin","summary":"Ответил на чек-ин"}""").toTaskActivity()
        val changed = JSONObject("""{"id":"3","action":"updated","field":"status_id"}""").toTaskActivity()
        val title = JSONObject("""{"id":"4","action":"updated","field":"title"}""").toTaskActivity()
        assertTrue(isVisibleTaskActivity(moved))
        assertTrue(isVisibleTaskActivity(checkin))
        assertTrue(isVisibleTaskActivity(changed))
        assertFalse(isVisibleTaskActivity(title))
        assertEquals("Участник", title.userName)
    }
}
