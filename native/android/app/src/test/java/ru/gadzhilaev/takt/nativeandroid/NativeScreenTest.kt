package ru.gadzhilaev.takt.nativeandroid

import android.graphics.Bitmap
import androidx.compose.runtime.CompositionLocalProvider
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.test.core.app.ApplicationProvider
import java.io.File
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "ru-rRU-w320dp-h568dp-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NativeScreenTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    private val member = """{"user_id":"me","name":"Анна","role":"admin"}"""
    private val project = """{"id":"p","name":"Подготовка семестра","members":[$member]}"""
    private val task = """{"id":"t","title":"Обновить расписание","description":"Уточнить аудитории",
        "project_id":"p","status_id":"s","updated_at":"v1","position":-1024,"priority":"high",
        "assignees":[{"id":"me"}],"result_text":null,
        "attachments":[{"id":"f","filename":"Ответ к семинару 12.12.pdf","size_bytes":23520}],"result_attachments":[]}"""

    private fun screen() {
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val json = when (request.url.encodedPath.removePrefix("/api/v1")) {
                "/auth/me" -> """{"user":{"id":"me"}}"""
                "/projects" -> """{"items":[$project]}"""
                "/settings/statuses" -> """{"items":[{"id":"s","name":"К выполнению","position":0,"is_done":false}]}"""
                "/tasks" -> """{"items":[$task],"total":1,"page_size":200}"""
                "/tasks/t" -> """{"task":$task}"""
                "/rhythm/checkins/current" -> """{"checkins":[{"id":"c","project":{"id":"p"},
                    "items":[{"task_id":"t","title":"Обновить расписание","answer":null}]}]}"""
                "/projects/p/digest" -> """{"digest":{"period":{"start":"2026-12-01","end":"2026-12-07"},
                    "summary":{"done":2,"stuck":0,"overdue":1,"due_soon":0,"participation":80},
                    "viewer":{"subscribed":true},"overdue":[{"task_id":"t","title":"Обновить расписание"}]}}"""
                else -> error("Unexpected API call")
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200)
                .message("test").body(json.toResponseBody()).build()
        }.build()
        val api = TaktApi("http://127.0.0.1", MemoryStore(TokenPair("qa", "qa")), client)
        val model = ui.runOnIdle { Workspace(ApplicationProvider.getApplicationContext(), api) }
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.35f)) { TaktNativeApp(model) }
        }
        await("Подготовка семестра")
    }

    private fun await(text: String) {
        ui.waitUntil(10000) { ui.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
        ui.waitForIdle()
    }

    private fun shot(name: String) {
        val dir = System.getenv("TAKT_SCREEN_DIR") ?: return
        val bitmap = ui.runOnIdle {
            val root = ui.activity.window.decorView
            Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
        }
        File(dir,"$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun smallScreenKeepsProjectAndTaskActionsReachable() {
        screen()
        shot("projects")
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        ui.onNodeWithContentDescription("Обновить").assertIsDisplayed()
        for (tab in listOf("Доска", "Мои", "Чек-ин", "Сводка")) {
            ui.onNodeWithText(tab).assertIsDisplayed()
        }
        shot("board")
        ui.onNodeWithText("Обновить расписание").performScrollTo().performClick()
        await("Название")
        shot("task")
        ui.onNodeWithText("Прикрепить").performScrollTo().assertIsDisplayed()
        ui.onNodeWithContentDescription("Скачать Ответ к семинару 12.12.pdf").assertIsDisplayed()
        ui.onNodeWithText("Скачать все (ZIP)").assertIsDisplayed()
        shot("files")
        ui.onNodeWithContentDescription("Удалить Ответ к семинару 12.12.pdf").performClick()
        ui.onNodeWithText("Отмена").performClick()
        ui.onNodeWithText("Название").performScrollTo().performTextReplacement("Моя правка")
        ui.onNodeWithContentDescription("Назад").performClick()
        ui.onNodeWithText("Продолжить").performClick()
        ui.onNodeWithText("Моя правка").assertExists()
        ui.onNodeWithContentDescription("Назад").performClick()
        ui.onNodeWithText("Закрыть").performClick()
        ui.onNodeWithText("Чек-ин").assertIsDisplayed().performClick()
        await("Застрял")
        ui.onNodeWithText("Застрял").performScrollTo().performClick()
        await("Что мешает?")
        ui.onNodeWithText("Отправить ответы").performScrollTo().assertIsEnabled()
        shot("rhythm")
        ui.onNodeWithText("Сводка").assertIsDisplayed().performClick()
        await("Получать сводку")
        shot("summary")
        ui.onNodeWithText("Обновить расписание").performScrollTo().performClick()
        await("Название")
    }

    @Test
    @Config(qualifiers = "ru-rRU-w667dp-h320dp-land-mdpi")
    fun landscapeLoginIsUsableWithLargerFont() {
        val model = ui.runOnIdle {
            Workspace(ApplicationProvider.getApplicationContext(), TaktApi("http://127.0.0.1", MemoryStore()))
        }
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.35f)) { TaktNativeApp(model) }
        }
        await("Войти")
        ui.onNodeWithText("Электронная почта").assertIsDisplayed()
        ui.onNodeWithText("Пароль").assertIsDisplayed()
        ui.onNodeWithText("Войти").assertIsDisplayed().assertIsNotEnabled()
        shot("login-wide")
        ui.onNodeWithText("Создать аккаунт").performScrollTo().performClick()
        ui.onNodeWithText("Имя").performTextInput("Новая команда")
        ui.onNodeWithText("Электронная почта").performTextInput("team@example.com")
        ui.onNodeWithText("Пароль").performTextInput("sample-password")
        ui.onNodeWithText("Повторите пароль").performTextInput("sample")
        ui.onNodeWithText("Получить код").performScrollTo().assertIsNotEnabled()
        ui.onNodeWithText("Пароли не совпадают").assertExists()
        ui.onNodeWithText("Вернуться ко входу").performScrollTo().performClick()
        ui.onNodeWithText("Забыли пароль?").performScrollTo().performClick()
        ui.onNodeWithText("Получить код").assertIsNotEnabled()
        ui.onNodeWithText("Вернуться ко входу").performScrollTo().performClick()
        ui.onNodeWithText("Электронная почта").performTextInput("test@example.com")
        ui.onNodeWithText("Пароль").performTextInput("sample")
        ui.onNodeWithText("Войти").performScrollTo().assertIsEnabled()
    }
}
