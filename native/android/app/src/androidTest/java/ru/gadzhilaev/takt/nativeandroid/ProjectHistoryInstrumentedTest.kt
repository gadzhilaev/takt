package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test

class ProjectHistoryInstrumentedTest {
    @get:Rule val compose = createAndroidComposeRule<androidx.activity.ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val target get() = instrumentation.targetContext
    private val app get() = target.applicationContext as Application
    private val endpoint: String get() {
        val port = requireNotNull(InstrumentationRegistry.getArguments().getString("port")?.toIntOrNull())
        require(port in 1..65535)
        return "http://127.0.0.1:$port"
    }

    private fun visible(text: String) {
        compose.waitUntil(20_000) {
            compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() &&
                compose.onNodeWithText(text).isDisplayed()
        }
        compose.onNodeWithText(text).assertIsDisplayed()
    }

    @Test fun remoteDeletion() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val password = File(target.filesDir, "qa-password").readText().trim()
        val user = runBlocking { api.login("qa-native@example.com", password) }
        val project = runBlocking { api.createProject("Практика") }
        val first = runBlocking { api.columns(project.id).first() }
        val draft = TaskDraft("Согласовать расписание", "", first.id, "medium", listOf(user), "")
        val task = runBlocking { api.saveTask(project.id, UUID.randomUUID().toString(), null, draft, false) }
        val model = compose.runOnIdle { Workspace(app, api) }
        compose.setContent { TaktNativeApp(model) }
        compose.waitUntil(20_000) { !model.busy && model.projects.any { it.id == project.id } }
        compose.runOnIdle { model.setRealtimeForeground(true) }
        try {
            compose.onNodeWithText(project.name).performClick()
            visible(task.title)
            compose.onNodeWithText(task.title).performClick()
            compose.waitUntil(15_000) { !model.busy && model.editor?.original?.id == task.id }
            val writer = TaktApi(endpoint, object : TokenStore {
                private var pair: TokenPair? = null
                override fun read() = pair
                override fun save(pair: TokenPair) { this.pair = pair }
                override fun clear() { pair = null }
            })
            runBlocking {
                writer.login("qa-native@example.com", password)
                writer.deleteTask(task.id)
            }
            visible("Задача удалена")
            captureDevice("task-deleted-elsewhere")
            compose.onNodeWithText("Вернуться на доску").performClick()
            visible(first.name)
            compose.waitUntil(7_000) { model.board?.pages?.get(first.id)?.total == 0 && model.editor == null }
            captureDevice("task-removed-from-board")
        } finally { compose.runOnIdle { model.setRealtimeForeground(false) } }
    }

    @Test fun historyAndAuthorDeletionRequireConfirmation() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val password = File(target.filesDir, "qa-password").readText().trim()
        val user = runBlocking { api.login("qa-native@example.com", password) }
        val project = runBlocking { api.createProject("Практика") }
        val columns = runBlocking { api.columns(project.id) }
        check(columns.size >= 3)
        val draft = TaskDraft("Согласовать расписание", "", columns.first().id, "medium", listOf(user), "")
        var task = runBlocking { api.saveTask(project.id, UUID.randomUUID().toString(), null, draft, false) }
        task = runBlocking { api.moveTask(task, columns[1].id, -1024.0) }
        task = runBlocking { api.moveTask(task, columns[2].id, -1024.0) }
        val model = compose.runOnIdle { Workspace(app, api) }
        compose.setContent { TaktNativeApp(model) }
        compose.waitUntil(20_000) { !model.busy && model.projects.any { it.id == project.id } }
        compose.onNodeWithText(project.name).performClick()
        visible(columns.first().name)
        compose.onRoot().performTouchInput { swipeLeft() }
        visible(columns[1].name)
        compose.onRoot().performTouchInput { swipeLeft() }
        visible(columns[2].name)
        visible(task.title)
        compose.onNodeWithText(task.title).performClick()
        compose.waitUntil(20_000) {
            compose.onAllNodesWithText("История").fetchSemanticsNodes().isNotEmpty()
        }
        visible("Автор: QA Native")
        run {
            check(compose.onAllNodesWithText("сегодня в", substring = true).fetchSemanticsNodes().isNotEmpty()
                || compose.onAllNodesWithText("вчера в", substring = true).fetchSemanticsNodes().isNotEmpty())
        }
        captureDevice("task-author")
        compose.onNodeWithText("История").performScrollTo()
        visible("История")
        compose.onNodeWithText("История").performClick()
        compose.waitUntil(20_000) {
            compose.onAllNodesWithText("перенёс(ла)", substring = true).fetchSemanticsNodes().size >= 2
        }
        val entries = compose.onAllNodesWithText("перенёс(ла)", substring = true)
        entries[1].performScrollTo().assertIsDisplayed()
        entries[0].assertIsDisplayed()
        compose.onNodeWithText("Удалить задачу").performScrollTo()
        compose.waitForIdle()
        captureDevice("task-history")

        compose.onNodeWithText("Удалить задачу").performClick()
        visible("Удалить")
        captureDevice("task-confirm")
        compose.onNodeWithText("Отмена").performClick()
        check(runBlocking { api.task(task.id) }.id == task.id)
        compose.onNodeWithText("Удалить задачу").performClick()
        compose.onNodeWithText("Удалить").performClick()
        compose.waitUntil(20_000) { model.editor == null && model.deletingTaskId == null }
        compose.waitUntil(20_000) {
            model.board?.pages?.values?.none { page -> page.items.any { it.id == task.id } } == true
        }
        val missing = runCatching { runBlocking { api.task(task.id) } }.exceptionOrNull()
        check(missing is ApiFailure && missing.code == 404)
        visible(columns[2].name)
        captureDevice("task-deleted")
    }
}
