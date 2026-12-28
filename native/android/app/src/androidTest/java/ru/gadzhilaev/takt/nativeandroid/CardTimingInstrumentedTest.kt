package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test

class CardTimingInstrumentedTest {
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

    @Test fun activeDeadlineAndBlockedReason() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val password = File(target.filesDir, "qa-password").readText().trim()
        val user = runBlocking { api.login("qa-native@example.com", password) }
        val project = runBlocking { api.createProject("Практика") }
        val first = runBlocking { api.columns(project.id).first() }
        val before = java.time.Instant.now().minusSeconds(3960).toString()
        val draft = TaskDraft("Согласовать расписание", "", first.id, "medium", listOf(user), "", before)
        val task = runBlocking { api.saveTask(project.id, UUID.randomUUID().toString(), null, draft, false) }
        val model = compose.runOnIdle { Workspace(app, api) }
        compose.setContent { TaktNativeApp(model) }
        compose.waitUntil(20_000) { !model.busy && model.projects.any { it.id == project.id } }
        compose.runOnIdle { model.setRealtimeForeground(true) }
        try {
            compose.onNodeWithText(project.name).performClick()
            visible(task.title)
            runBlocking {
                val checkin = api.startCheckin(project.id)
                api.answer(checkin.id, mapOf(task.id to Reply("blocked", "Жду подтверждения от коллег")))
            }
            visible("Застряла")
            visible("Жду подтверждения от коллег")
            visible("сейчас")
            compose.onNodeWithText("просрочено", substring = true).assertIsDisplayed()
            captureDevice("card-blocked")
            runBlocking {
                val latest = api.task(task.id)
                val future = java.time.Instant.now().plusSeconds(7500).toString()
                api.saveTask(project.id, UUID.randomUUID().toString(), latest,
                    TaskDraft.from(latest).copy(due = future), false)
            }
            compose.waitUntil(20_000) {
                compose.onAllNodesWithText("до сдачи", substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText("до сдачи", substring = true).assertIsDisplayed()
            compose.onNodeWithText("просрочено", substring = true).assertDoesNotExist()
            captureDevice("card-deadline")
        } finally { compose.runOnIdle { model.setRealtimeForeground(false) } }
    }
}
