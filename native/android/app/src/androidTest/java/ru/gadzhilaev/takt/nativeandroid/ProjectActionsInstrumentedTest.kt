package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test

class ProjectActionsInstrumentedTest {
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
            compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithText(text).assertIsDisplayed()
    }

    @Test fun adminProjectActionsAndMemberLeaveUseCorrectRoles() {
        val api = TaktApi(endpoint, SecureTokens(app))
        val password = File(target.filesDir, "qa-password").readText().trim()
        runBlocking { api.login("qa-native@example.com", password) }
        val owned = runBlocking { api.createProject("Весенний семестр") }
        val colleague = runBlocking { api.projects().single { it.name == "Практикум" } }
        check(owned.isAdmin(owned.members.first { it.name == "QA Native" }.id))
        check(!colleague.isAdmin(colleague.members.first { it.name == "QA Native" }.id))

        val model = compose.runOnIdle { Workspace(app, api) }
        compose.setContent { TaktNativeApp(model) }
        compose.waitUntil(20_000) {
            !model.busy && model.projects.any { it.id == owned.id } && model.projects.any { it.id == colleague.id }
        }
        compose.onNodeWithText(owned.name).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("QA Native: администратор").assertIsDisplayed()
        captureDevice("project-members")

        compose.onNodeWithContentDescription("Действия проекта ${owned.name}").performClick()
        visible("Переименовать")
        visible("Удалить проект")
        compose.onNodeWithText("Переименовать").performClick()
        compose.onNode(hasSetTextAction()).performTextReplacement("Подготовка семестра")
        compose.onNodeWithText("Сохранить").performClick()
        compose.waitUntil(20_000) { !model.busy && model.projects.any { it.id == owned.id && it.name == "Подготовка семестра" } }
        check(runBlocking { api.projects() }.any { it.id == owned.id && it.name == "Подготовка семестра" })
        compose.onNodeWithText("Подготовка семестра").assertIsDisplayed()
        captureDevice("project-renamed")

        compose.onNodeWithContentDescription("Действия проекта Подготовка семестра").performClick()
        compose.onNodeWithText("Удалить проект").performClick()
        visible("Удалить проект?")
        captureDevice("project-delete")
        compose.onNodeWithText("Отмена").performClick()
        check(runBlocking { api.projects() }.any { it.id == owned.id })
        compose.onNodeWithContentDescription("Действия проекта Подготовка семестра").performClick()
        compose.onNodeWithText("Удалить проект").performClick()
        compose.onNodeWithText("Удалить").performClick()
        compose.waitUntil(20_000) { !model.busy && model.projects.none { it.id == owned.id } }
        check(runBlocking { api.projects() }.none { it.id == owned.id })
        captureDevice("project-deleted")

        compose.onNodeWithText("Практикум").performScrollTo().assertIsDisplayed()
        compose.onNodeWithContentDescription("Действия проекта Практикум").performClick()
        visible("Выйти из проекта")
        compose.onNodeWithText("Переименовать").assertDoesNotExist()
        compose.onNodeWithText("Удалить проект").assertDoesNotExist()
        compose.onNodeWithText("Выйти из проекта").performClick()
        visible("Выйти из проекта?")
        compose.onNodeWithText("Отмена").performClick()
        check(runBlocking { api.projects() }.any { it.id == colleague.id })
        compose.onNodeWithContentDescription("Действия проекта Практикум").performClick()
        compose.onNodeWithText("Выйти из проекта").performClick()
        compose.onNodeWithText("Выйти").performClick()
        compose.waitUntil(20_000) { !model.busy && model.projects.none { it.id == colleague.id } }
        check(runBlocking { api.projects() }.none { it.id == colleague.id })
        captureDevice("project-left")
    }
}
