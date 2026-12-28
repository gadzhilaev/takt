package ru.gadzhilaev.takt.nativeandroid

import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import java.util.zip.ZipInputStream
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import okhttp3.HttpUrl.Companion.toHttpUrl

/** Only runs with an explicitly configured disposable local backend. */
class LocalServerTest {
    @Test fun teamWorkflow() {
        val file = System.getenv("TAKT_LOCAL_QA_PASSWORD_FILE")
        assumeTrue(!file.isNullOrBlank())
        runBlocking {
            val store = MemoryStore()
            val port = requireNotNull(System.getenv("TAKT_LOCAL_QA_PORT")).toInt()
            val api = TaktApi("http://127.0.0.1:$port", store)
            val methods = api.loginMethods()
            assertTrue(methods.password)
            assertEquals(OAuthProvider.entries.toList(), methods.providers)
            for (provider in methods.providers) {
                val attempt = api.startOAuth(provider)
                val authorize = requireNotNull(attempt.launch.queryParameter("url")).toHttpUrl()
                val state = requireNotNull(authorize.queryParameter("state"))
                val callback = "taktnative://oauth/callback?state=$state&code=qa-android&device_id=qa-mobile"
                val user = api.finishOAuth(attempt, callback)
                assertEquals(user, api.restore())
                api.logout()
                assertNull(api.restore())
            }
            val mailbox = File(File(requireNotNull(file)).parentFile, "test-inbox")
            val email = "signup-kotlin@example.com"
            val password = UUID.randomUUID().toString()
            api.requestCode(EmailAction.Register, email, "Test", password)
            val registered = api.verifyRegistration(email, mailbox.readText())
            assertEquals(registered, api.restore())
            val first = api.createProject("[E2E] Первый проект")
            val activeStatus = api.columns(first.id).first { !it.done }
            val firstDraft = TaskDraft("Первая задача", "", activeStatus.id, "medium", listOf(registered), "")
            val firstTask = api.saveTask(first.id, UUID.randomUUID().toString(), null, firstDraft, false)
            assertEquals(first.id, firstTask.projectId)
            api.logout()
            api.requestCode(EmailAction.Reset, email, "", "")
            val newPassword = UUID.randomUUID().toString()
            api.confirmReset(email, mailbox.readText(), newPassword)
            assertEquals(registered, api.login(email, newPassword))
            assertTrue(api.projects().any { it.id == first.id })
            api.logout()
            val me = api.login("qa-native@example.com", File(requireNotNull(file)).readText().trim())
            store.save(TokenPair("expired", store.read()!!.refresh))
            assertEquals(me, api.restore())
            assertEquals(me, api.account().id)
            val project = api.createProject("[E2E] Kotlin ${UUID.randomUUID()}")
            assertTrue(project.canEdit(me))
            assertTrue(api.projects().any { it.id == project.id })
            val wsEvent = CompletableDeferred<String>()
            val wsConnected = CompletableDeferred<Unit>()
            val realtime = BoardRealtime(api, { if (!wsEvent.isCompleted) wsEvent.complete(it) }, { wsConnected.complete(Unit) })
            realtime.start(project.id)
            withTimeout(5_000) { wsConnected.await() }
            val columns = api.columns(project.id)
            val active = columns.first { !it.done }
            val done = columns.first { it.done }
            val draft = TaskDraft("План", "Текст", active.id, "medium", listOf(me), "")
            val id = UUID.randomUUID().toString()
            val blank = draft.copy(title = "", description = "")
            val editor = Editor(project, null, draft, blank, id)
            val directory = java.nio.file.Files.createTempDirectory("takt-retry-").toFile()
            val task = try {
                DraftStore(directory).write(me, project.id, active.id, SavedEditor(me, project.id, editor).json())
                val created = api.saveTask(project.id, id, null, draft, false)
                val json = requireNotNull(DraftStore(directory).read(me, project.id, active.id))
                val retry = SavedEditor.parse(json, project, null).editor
                assertEquals(created.id, api.saveTask(project.id, retry.requestId, null, retry.draft, false).id)
                created
            } finally { directory.deleteRecursively() }
            assertEquals(project.id, withTimeout(5_000) { wsEvent.await() })
            realtime.stop()
            assertEquals(1, api.taskPage(project.id, 1).total)
            val snapshot = api.board(project.id)
            assertEquals(columns, snapshot.columns)
            assertEquals(task.id, snapshot.pages.getValue(active.id).items.single().id)
            assertEquals(0, snapshot.pages.getValue(done.id).total)
            assertEquals(task.id, api.taskPage(project.id, 1, assignee = me, search = "План").items.single().id)
            assertEquals(0, api.taskPage(project.id, 1, search = "%").total)
            val edited = api.saveTask(project.id, id, task, draft.copy(title = "Актуальный", due = "2030-10-10T18:15:00+03:00"), false)
            assertEquals("2030-10-10T15:15:00Z", java.time.OffsetDateTime.parse(edited.due).toInstant().toString())
            try {
                api.saveTask(project.id, id, task, draft.copy(title = "Устаревший"), false)
                fail("A stale write was accepted")
            } catch (e: ApiFailure) { assertEquals(409, e.code) }
            val local = TaskDraft.from(task).copy(title = "Моё название", description = "Новые данные")
            val reviewed = Editor(project, task, local, TaskDraft.from(task)).compareWith(edited).chooseFirst(false)
            val resolved = api.saveTask(project.id, id, reviewed.original, reviewed.draft, false)
            assertEquals(edited.title, resolved.title)
            assertEquals(edited.due, resolved.due)
            assertEquals("Новые данные", resolved.description)
            val today = api.startCheckin(project.id)
            assertTrue(today.items.any { it.taskId == edited.id })
            val received = api.answer(today.id, mapOf(task.id to Reply("blocked", "Жду данные")))
            assertEquals("blocked", received.items.first { it.taskId == task.id }.answer)
            assertEquals(today.id, api.checkin(project.id).id)
            assertTrue(api.digest(project.id, "day").groups.any { group -> group.tasks.any { it.id == task.id } })
            api.subscribe(project.id, false)
            assertFalse(api.digest(project.id, "week").subscribed)
            val latest = api.task(task.id)
            val result = api.saveTask(project.id, id, latest,
                TaskDraft.from(latest).copy(statusId = done.id, result = "Готово", due = ""), true)
            assertEquals("Готово", result.resultText)
            assertTrue(result.completed)
            val afterMove = api.board(project.id)
            assertEquals(task.id, afterMove.pages.getValue(done.id).items.single().id)
            assertEquals(0, afterMove.pages.getValue(active.id).total)
            assertEquals("", result.due)
            val temp = File.createTempFile("example", ".txt")
            try {
                temp.writeText("Task files")
                api.upload(task.id, temp, "brief.txt", false)
                val uploaded = api.upload(task.id, temp, "answer.txt", true)
                for (group in listOf(false, true)) {
                    val bytes = ByteArrayOutputStream()
                    api.download(task.id, null, group) { bytes }
                    ZipInputStream(bytes.toByteArray().inputStream()).use {
                        assertEquals(if (group) "answer.txt" else "brief.txt", it.nextEntry.name)
                        assertNull(it.nextEntry)
                    }
                }
                val bytes = ByteArrayOutputStream()
                api.download(task.id, uploaded.resultFiles.single(), true) { bytes }
                assertEquals("Task files", bytes.toString("UTF-8"))
                val remaining = api.removeFile(task.id, uploaded.resultFiles.single().id)
                assertTrue(remaining.resultFiles.isEmpty())
                assertEquals("brief.txt", remaining.files.single().name)
                assertTrue(api.removeFile(task.id, remaining.files.single().id).files.isEmpty())
            } finally { temp.delete() }
            val notice = api.notices().single { it.title == "QA Kotlin" }
            assertFalse(notice.read)
            api.readNotice(notice.id)
            assertTrue(api.notices().single { it.id == notice.id }.read)
            api.logout()
            assertNull(api.restore())
        }
    }
}
