package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.performTextReplacement

/** Two independent sessions on the disposable API. No manual refresh after the mutation. */
class NativeBoardInstrumentedTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val args get() = InstrumentationRegistry.getArguments()
    private val target get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val application get() = target.applicationContext as Application
    private val task = "Подготовить отчёт за семестр"
    private val base: String get() {
        val port = requireNotNull(args.getString("port")?.toIntOrNull())
        require(port in 1..65535)
        return "http://127.0.0.1:$port"
    }

    private fun start(api: TaktApi): Workspace {
        val model = compose.runOnIdle { Workspace(application, api) }
        compose.setContent { TaktNativeApp(model) }
        compose.runOnIdle { model.setRealtimeForeground(true) }
        return model
    }

    private fun await(text: String, timeout: Long = 20_000, partial: Boolean = false) {
        compose.waitUntil(timeout) {
            compose.onAllNodesWithText(text, substring = partial).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithText(text, substring = partial).assertIsDisplayed()
    }

    @Test fun fullBoardSearch() {
        val reader = TaktApi(base, SecureTokens(application))
        val password = File(target.filesDir, "qa-password").readText().trim()
        val project = runBlocking {
            reader.login("qa-native@example.com", password)
            reader.projects().single { it.name == "00 · Весенний семестр" }
        }
        val model = start(reader)
        try {
            compose.waitUntil(20_000) { !model.busy && model.projects.any { it.id == project.id } }
            compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(project.name))
            compose.onNodeWithText(project.name).performClick()
            await("Поиск задач")
            compose.runOnIdle {
                val board = requireNotNull(model.board)
                check(board.partial && board.pages.values.sumOf { it.total } == 1000)
                check(board.pages.values.none { page -> page.items.any { it.title == "Задача 999" } })
            }
            fun verifyResult(image: String) {
                await("Задача 999")
                await("Смета 7351")
                compose.waitForIdle()
                InstrumentationRegistry.getInstrumentation().waitForIdleSync()
                captureDevice(image)
                compose.onNodeWithText("Задача 999").assertIsDisplayed()
            }
            val field = compose.onNode(hasSetTextAction())
            field.performTextReplacement("999")
            verifyResult("search-title")
            compose.onNodeWithText("Сбросить").performClick()
            await("Чек-ин")
            field.performTextReplacement("7351")
            verifyResult("search-description")
            field.performTextReplacement("1000")
            await("Задача 1000")
            await("5 ч., 47 мин.")
            compose.onNodeWithText("до сдачи", substring = true).assertDoesNotExist()
            compose.onNodeWithText("просрочено", substring = true).assertDoesNotExist()
            compose.waitForIdle()
            captureDevice("search-completed")
            field.performTextReplacement("404404")
            await("Задачи не найдены")
            compose.onNodeWithText("Задача 999").assertDoesNotExist()
            captureDevice("search-empty")
            compose.onNodeWithText("Сбросить").performClick()
            await("Чек-ин")
            await("К выполнению")
            val longTitle = "Проверить программу 📌 ".repeat(10).let { it.substring(0, it.offsetByCodePoints(0, 200)) }
            val first = compose.onNodeWithText(longTitle).assertIsDisplayed()
            val next = compose.onNodeWithText("Задача 5").assertIsDisplayed()
            check(first.fetchSemanticsNode().boundsInRoot.bottom <= next.fetchSemanticsNode().boundsInRoot.top)
            captureDevice("search-closed")
        } finally { compose.runOnIdle { model.setRealtimeForeground(false) } }
    }

    @Test fun sync() {
        val large = args.getString("dataset") == "large"
        val writer = TaktApi(base, object : TokenStore {
            private var pair: TokenPair? = null
            override fun read() = pair
            override fun save(pair: TokenPair) { this.pair = pair }
            override fun clear() { pair = null }
        })
        val reader = TaktApi(base, SecureTokens(application))
        val password = File(target.filesDir, "qa-password").readText().trim()
        val account = "qa-native@example.com"
        val owner = runBlocking { writer.login(account, password) }
        val project = runBlocking {
            check(reader.login(account, password) == owner)
            if (large) writer.projects().also { check(it.size == 30) }.single { it.name == "00 · Весенний семестр" }
            else writer.createProject("Весенний семестр")
        }
        val snapshot = runBlocking { writer.board(project.id) }
        check(snapshot.pages.values.sumOf { it.total } == if (large) 1000 else 0)
        val column = snapshot.columns.first { !it.done }
        val model = start(reader)
        try {
            compose.waitUntil(20_000) { !model.busy && model.projects.any { it.id == project.id } }
            if (!large) {
                val newProject = runBlocking { writer.createProject("Обновлённый список") }
                check(model.projects.none { it.id == newProject.id })
                compose.onNode(hasScrollToIndexAction()).performTouchInput { swipeDown() }
                await(newProject.name)
                captureDevice("projects-pulled")
            }
            if (large) compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(project.name))
            compose.onNodeWithText(project.name).performClick()
            await(column.name)
            captureDevice(if (large) "board-large" else "board-empty")
            val draft = TaskDraft(task, "", column.id, "high", listOf(owner), "")
            val start = SystemClock.elapsedRealtime()
            runBlocking { writer.saveTask(project.id, UUID.randomUUID().toString(), null, draft, false) }
            await(task, 2_000)
            check(SystemClock.elapsedRealtime() - start < 2_000) { "Live update exceeded two seconds" }
            captureDevice("board-updated")
            if (!large) {
                // With the socket stopped, observing this change requires an actual pull.
                compose.runOnIdle { model.setRealtimeForeground(false) }
                val next = draft.copy(title = "После обновления")
                runBlocking { writer.saveTask(project.id, UUID.randomUUID().toString(), null, next, false) }
                check(compose.onAllNodesWithText(next.title).fetchSemanticsNodes().isEmpty())
                compose.onNodeWithText(task).performTouchInput {
                    swipe(center, center + Offset(0f, 160f * target.resources.displayMetrics.density), 360)
                }
                await(next.title)
                captureDevice("board-pulled")
            }
        } finally {
            compose.runOnIdle { model.setRealtimeForeground(false) }
        }
    }
}
