package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileOutputStream
import org.junit.Rule
import org.junit.Test

class NativeLoginInstrumentedTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun loginReachesEmptyProjectsScreenAgainstLocalApi() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val target = instrumentation.targetContext
        val port = requireNotNull(InstrumentationRegistry.getArguments().getString("port")) {
            "Missing instrumentation port"
        }
        val portNumber = port.toIntOrNull()
        require(portNumber != null && portNumber in 1..65535) { "Invalid local API port" }
        val password = File(target.filesDir, "qa-password").readText().trim()
        require(password.isNotEmpty()) { "Missing one-time QA password" }
        val tokens = object : TokenStore {
            private var pair: TokenPair? = null
            override fun read() = pair
            override fun save(pair: TokenPair) { this.pair = pair }
            override fun clear() { pair = null }
        }
        val api = TaktApi("http://127.0.0.1:$port", tokens)
        val workspace = Workspace(target.applicationContext as Application, api)
        compose.setContent { TaktNativeApp(workspace) }

        compose.waitUntil(20_000) { compose.onAllNodesWithText("Продолжить с VK ID").fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        captureDevice("login")
        compose.onNodeWithText("Email").performTextInput("qa-native@example.com")
        compose.onNodeWithText("Пароль").performScrollTo().performTextInput(password)
        compose.onNodeWithText("Войти").performScrollTo().performClick()
        compose.waitUntil(30_000) {
            compose.onAllNodesWithText("Начните с проекта").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithText("Мои проекты").assertIsDisplayed()
        compose.onNodeWithText("Начните с проекта").assertIsDisplayed()
        compose.waitForIdle()
        captureDevice("projects-empty")
    }
}

internal fun captureDevice(name: String) {
    val file = File(InstrumentationRegistry.getInstrumentation().targetContext.filesDir, "$name.png")
    val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
    // Semantics may be updated before the corresponding frame reaches SurfaceFlinger.
    automation.waitForIdle(300L, 10_000L)
    val bitmap: Bitmap = automation.takeScreenshot()
    FileOutputStream(file).use { output -> check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) }
    bitmap.recycle()
}
