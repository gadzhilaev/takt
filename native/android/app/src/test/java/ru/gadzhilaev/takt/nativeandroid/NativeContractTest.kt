package ru.gadzhilaev.takt.nativeandroid

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class NativeContractTest {
    private val current = parseTask(JSONObject("""{
        "id":"a","project_id":"p","status_id":"active","title":"План","description":null,
        "priority":"medium","position":-1024,"updated_at":"v1","closed_at":null,
        "assignees":[{"id":"u"}],"result_text":null,"attachments":[],"result_attachments":[]
    }"""))

    @Test fun nullFieldsStayEmptyAndViewerCannotChangeTasks() {
        assertEquals("", current.resultText)
        assertEquals("", current.description)
        val project = parseProject(JSONObject("""{"id":"p","name":"Board","description":null,"members":[
            {"user_id":"a","role":"admin","name":"Owner"},
            {"user_id":"v","role":"viewer","name":"Reader"}]}"""))
        assertTrue(project.canEdit("a"))
        assertFalse(project.canEdit("v"))
        assertFalse(project.canEdit("missing"))
    }

    @Test fun formReusesItsRequestIdAndOnlyEditsChangedFields() {
        val draft = TaskDraft.from(current)
        val editor = Editor(NativeProject("p","A","",emptyList()), null, draft)
        val changed = editor.copy(draft = draft.copy(title = "Other"))
        assertEquals(editor.requestId, changed.requestId)
        val request = draft.payload("p", editor.requestId, null, false)
        assertEquals(editor.requestId, request.getString("request_id"))
        val patch = draft.copy(description = "Новое").payload("p", "", current, false)
        assertEquals("v1", patch.getString("expected_updated_at"))
        assertFalse(patch.has("status_id"))
        assertFalse(patch.has("assignee_ids"))
        assertFalse(patch.has("result_text"))
    }

    @Test fun deadlinesPreserveOffsetsAndClearOnlyOnRequest() {
        val due = "2030-10-10T18:15:00+03:00"
        val draft = TaskDraft.from(current).copy(due = due)
        assertEquals(due, draft.payload("p", "key", null, false).getString("due_date"))
        val saved = current.copy(due = due)
        assertFalse(draft.payload("p", "", saved, false).has("due_date"))
        val cleared = draft.copy(due = "").payload("p", "", saved, false)
        assertTrue(cleared.has("due_date") && cleared.isNull("due_date"))
    }

    @Test fun mergeKeepsChangesFromBothPeopleAndRequiresNewVersion() {
        val draft = TaskDraft.from(current)
        val editor = Editor(NativeProject("p","A","",emptyList()), current, draft)
        val remote = current.copy(title = "Коллега", priority = "urgent", updatedAt = "v2")
        val merged = editor.copy(draft = draft.copy(description = "Моё"), conflict = remote).resolve(true)
        assertEquals("Коллега", merged.draft.title)
        assertEquals("urgent", merged.draft.priority)
        assertEquals("Моё", merged.draft.description)
        assertEquals("v2", merged.original?.updatedAt)
        assertTrue(merged.dirty)
        assertNull(merged.conflict)
    }

    @Test fun answersIncludeReasonOnlyWhenBlocked() {
        assertFalse(Reply("done", "stale").json("id").has("reason"))
        assertEquals(280, Reply("blocked", "a".repeat(300)).json("id").getString("reason").length)
    }

    @Test fun temporaryRefreshFailureKeepsTheSession() {
        val before = TokenPair("old", "refresh")
        val store = MemoryStore(before)
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val status = if (request.url.encodedPath.endsWith("/refresh")) 503 else 401
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status)
                .message("test").body("{}".toResponseBody()).build()
        }.build()
        val api = TaktApi("http://127.0.0.1", store, client)
        val failure = assertThrows(ApiFailure::class.java) { runBlocking { api.restore() } }
        assertEquals(503, failure.code)
        assertEquals(before, store.read())
    }
}
