package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test

class ProjectDragInstrumentedTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val target get() = instrumentation.targetContext
    private val app get() = target.applicationContext as Application
    private val title = "Согласовать программу"
    private val project = "Практика"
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

    private fun start(api: TaktApi): Workspace {
        val model = compose.runOnIdle { Workspace(app, api) }
        compose.setContent { TaktNativeApp(model) }
        compose.waitUntil(20_000) { !model.busy && model.projects.any { it.name == project } }
        compose.onNodeWithText(project).performClick()
        visible("К выполнению")
        return model
    }

    /** Keep the same pointer down while Compose runs the edge delay and pager animation. */
    private fun drag(right: Boolean) {
        val root = compose.onRoot()
        val origin = compose.onNodeWithText(title).fetchSemanticsNode().boundsInRoot.center
        root.performTouchInput {
            down(origin)
            advanceEventTime(720)
            moveTo(Offset(width * (if (right) .95f else .05f), origin.y + 45f), delayMillis = 80)
        }
        compose.mainClock.advanceTimeBy(960)
        compose.waitForIdle()
        root.performTouchInput {
            moveTo(origin, delayMillis = 80)
            up()
        }
    }

    @Test fun reorder() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val testKey = File(target.filesDir, "qa-password").readText().trim()
        val user = runBlocking { api.login("qa-native@example.com", testKey) }
        val created = runBlocking { api.createProject(project) }
        val columns = runBlocking { api.columns(created.id) }
        val draft = TaskDraft(title, "", columns.first().id, "medium", listOf(user), "")
        val card = runBlocking { api.saveTask(created.id, UUID.randomUUID().toString(), null, draft, false) }
        val otherTitle = "Собрать заявки"
        val other = runBlocking {
            api.saveTask(created.id, UUID.randomUUID().toString(), null, draft.copy(title = otherTitle), false)
        }
        val model = start(api)
        visible(title)
        visible(otherTitle)
        val column = columns.first().id
        fun verifyOrder(wanted: List<String>) {
            val saved = runBlocking { api.board(created.id) }
            check(saved.pages.getValue(column).items.map { it.id } == wanted)
            check(model.board?.pages?.get(column)?.items?.map { it.id } == wanted)
        }
        fun center(text: String) = compose.onNodeWithText(text).fetchSemanticsNode().boundsInRoot.center
        fun moveToPeer(above: Boolean) {
            val origin = center(title)
            val neighbor = center(otherTitle)
            check((origin.y > neighbor.y) == above)
            val distance = kotlin.math.abs(origin.y - neighbor.y)
            val target = Offset(origin.x, neighbor.y + distance * (if (above) -.20f else .20f))
            val original = requireNotNull(model.board).pages.getValue(column).items.single { it.id == card.id }
            compose.onRoot().performTouchInput {
                down(origin)
                advanceEventTime(720)
                moveTo(target, delayMillis = 80)
                up()
            }
            compose.waitUntil(12_000) {
                model.board?.pages?.get(column)?.items?.any {
                    it.id == card.id && it.updatedAt != original.updatedAt
                } == true
            }
            compose.waitForIdle()
            check((center(title).y < center(otherTitle).y) == above)
        }
        verifyOrder(listOf(other.id, card.id))
        captureDevice("reorder-before")
        moveToPeer(true)
        verifyOrder(listOf(card.id, other.id))
        captureDevice("reorder-after")
        moveToPeer(false)
        verifyOrder(listOf(other.id, card.id))
        captureDevice("reorder-back")
    }

    @Test fun move() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val testKey = File(target.filesDir, "qa-password").readText().trim()
        val user = runBlocking { api.login("qa-native@example.com", testKey) }
        val created = runBlocking { api.createProject(project) }
        val columns = runBlocking { api.columns(created.id) }
        val draft = TaskDraft(title, "", columns.first().id, "medium", listOf(user), "")
        val card = runBlocking { api.saveTask(created.id, UUID.randomUUID().toString(), null, draft, false) }
        val model = start(api)
        visible(title)
        captureDevice("move-before")
        drag(true)
        visible(columns[1].name)
        visible(title)
        compose.waitUntil(10_000) { model.board?.pages?.get(columns[1].id)?.items?.any {
            it.id == card.id && it.updatedAt != card.updatedAt
        } == true }
        val saved = runBlocking { api.board(created.id) }
        check(saved.pages.getValue(columns[1].id).items.single().id == card.id)
        captureDevice("move-after")
    }

    @Test fun relaunchAndRollback() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val model = start(api)
        compose.onRoot().performTouchInput { swipeLeft() }
        visible("В работе")
        visible(title)
        captureDevice("move-relaunched")
        val stop = URL("$endpoint/qa-session/stop-server").openConnection() as HttpURLConnection
        try {
            stop.requestMethod = "POST"
            check(stop.responseCode == 204)
        } finally { stop.disconnect() }
        SystemClock.sleep(600)
        drag(false)
        compose.waitUntil(12_000) { model.error != null }
        check(model.error.orEmpty().contains("переместить"))
        visible(requireNotNull(model.error))
        visible("В работе")
        visible(title)
        captureDevice("move-error")
        compose.onNodeWithText("Закрыть").performClick()
        visible("В работе")
        visible(title)
        captureDevice("move-rollback")
    }
}
