package ru.gadzhilaev.takt.nativeandroid

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BoardWindowTest {
    private val task = parseTask(JSONObject("""{"id":"t","project_id":"p","status_id":"s",
        "title":"План","priority":"medium","position":1,"updated_at":"v1"}"""))
    private val project = NativeProject("p", "Проект", "", emptyList())
    private val a = NativeColumn("s", "В работе", "", false, 1.0)
    private val b = NativeColumn("d", "Готово", "", true, 2.0)
    private val other = task.copy(id = "b", position = 2.0)
    private val window = BoardWindow(project, listOf(a,b), mapOf(
        "s" to TaskPage(listOf(task, other), 4, 2), "d" to TaskPage(emptyList(), 0, 2)))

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
