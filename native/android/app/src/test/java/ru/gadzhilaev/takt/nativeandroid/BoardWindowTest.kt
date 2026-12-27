package ru.gadzhilaev.takt.nativeandroid

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.UUID

class BoardWindowTest {
    private val task = parseTask(JSONObject("""{"id":"t","project_id":"p","status_id":"s",
        "title":"План","priority":"medium","position":1,"updated_at":"v1"}"""))
    private val project = NativeProject("p", "Проект", "", emptyList())
    private val a = NativeColumn("s", "В работе", "", false, 1.0)
    private val b = NativeColumn("d", "Готово", "", true, 2.0)
    private val other = task.copy(id = "b", position = 2.0)
    private val window = BoardWindow(project, listOf(a,b), mapOf(
        "s" to TaskPage(listOf(task, other), 4, 2), "d" to TaskPage(emptyList(), 0, 2)))

    @Test fun draftRoundTripKeepsRequestIdAndConflictMergeKeepsOnlyLocalEdits() {
        val initial = TaskDraft.from(task)
        val local = initial.copy(title = "Моя правка", due = "2026-12-30")
        val editor = Editor(project, task, local, initial, "stable-request")
        val saved = SavedEditor.parse(SavedEditor("u", "p", editor).json(), project, task)
        assertEquals("stable-request", saved.editor.requestId)
        val server = task.copy(description = "Изменил коллега", priority = "high", updatedAt = "v2")
        val merged = saved.editor.copy(conflict = server).resolve(keep = true)
        assertEquals("Моя правка", merged.draft.title)
        assertEquals("Изменил коллега", merged.draft.description)
        assertEquals("high", merged.draft.priority)
        assertEquals("2026-12-30", merged.draft.due)
        assertEquals("v2", merged.original?.updatedAt)
        val latestChoice = saved.editor.copy(conflict = server).resolve(keep = false)
        assertEquals("Моя правка", latestChoice.draft.title)
        assertEquals("Изменил коллега", latestChoice.draft.description)
        assertEquals("2026-12-30", latestChoice.draft.due)
    }

    @Test fun draftStoreWritesAndClearsPrivateFile() {
        val file = java.io.File.createTempFile("takt-draft", ".json")
        try {
            val store = DraftStore(java.io.File(file.parentFile, "draft-test"))
            store.write("u", "p", "t", JSONObject().put("request_id", "r"))
            assertEquals("r", store.read("u", "p", "t")?.getString("request_id"))
            assertNull(store.read("u", "p", "other"))
            store.clear("u", "p", "t")
            assertNull(store.read("u", "p", "t"))
        } finally { file.delete() }
    }

    @Test fun draftStoreKeepsSeveralEditorsSeparateAcrossStoreInstances() {
        val directory = java.io.File(java.io.File(System.getProperty("java.io.tmpdir")), "draft-${UUID.randomUUID()}")
        try {
            val firstStore = DraftStore(directory)
            val secondStore = DraftStore(directory)
            val one = JSONObject().put("user_id", "u").put("project_id", "p")
                .put("request_id", "request-one").put("initial_status", "s")
            val two = JSONObject().put("user_id", "u").put("project_id", "p")
                .put("request_id", "request-two").put("initial_status", "d")
            firstStore.write("u", "p", "new:s", one)
            firstStore.write("u", "p", "new:d", two)
            assertEquals("request-one", secondStore.read("u", "p", "new:s")?.getString("request_id"))
            assertEquals("request-two", secondStore.read("u", "p", "new:d")?.getString("request_id"))
            assertNull(secondStore.read("other-user", "p", "new:s"))
            secondStore.clear("u", "p", "new:s")
            assertNull(firstStore.read("u", "p", "new:s"))
            assertEquals("request-two", firstStore.read("u", "p", "new:d")?.getString("request_id"))
        } finally { directory.deleteRecursively() }
    }

    @Test fun partialPageAfterMoveIsReadFromItsBeginning() {
        val moved = window.replace(task.copy(statusId = "d"), task)
        assertEquals(3, moved.pages.getValue("s").total)
        assertEquals(1, moved.pages.getValue("d").total)
        val next = moved.merge("s", TaskPage(listOf(other, task.copy(id = "c")), 3, 2))
        assertEquals(listOf("b", "c"), next.pages.getValue("s").items.map { it.id })
        assertEquals(3, next.replace(other.copy(title = "Правка"), other).pages.getValue("s").total)
        assertEquals(4, next.replace(task.copy(id = "new"), null).pages.getValue("s").total)
    }

    @Test fun repeatedAndForeignCardsAreRejected() {
        for (invalid in listOf(task, task.copy(id = "c", projectId = "other"), task.copy(id = "c", statusId = "d"))) {
            assertThrows(IllegalArgumentException::class.java) {
                window.merge("s", TaskPage(listOf(invalid), 3, 2))
            }
        }
        assertThrows(IllegalArgumentException::class.java) { window.copy(columns = listOf(a, a)) }
    }

    @Test fun previousServerUsesLegacyRoutesButPermissionFailureNeverFallsBack() {
        for (status in listOf(404, 405, 403, 503)) {
            val requests = mutableListOf<String>()
            val client = OkHttpClient.Builder().addInterceptor { chain ->
                val request = chain.request()
                val path = request.url.encodedPath.removePrefix("/api/v1")
                requests += path
                val value = when (path) {
                    "/projects/p/board" -> "{}"
                    "/projects/p" -> """{"project":{"id":"p","name":"QA","members":[]}}"""
                    "/settings/statuses" -> """{"items":[{"id":"s","name":"QA","position":0,"is_done":false}]}"""
                    "/tasks" -> """{"items":[],"total":0,"page":1,"page_size":30}"""
                    else -> error("Unexpected call")
                }
                Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
                    .code(if (path.endsWith("board")) status else 200).message("QA")
                    .body(value.toResponseBody()).build()
            }.build()
            val api = TaktApi("http://127.0.0.1", MemoryStore(TokenPair("qa","qa")), client)
            if (status == 403 || status == 503) {
                assertEquals(status, assertThrows(ApiFailure::class.java) { runBlocking { api.board("p") } }.code)
                assertEquals(1, requests.size)
            } else {
                val result = runBlocking { api.board("p") }
                assertEquals(0, result.pages.getValue("s").total)
                assertEquals(4, requests.size)
            }
        }
    }
}
