package ru.gadzhilaev.takt.nativeandroid

import android.graphics.Bitmap
import androidx.compose.runtime.CompositionLocalProvider
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.unit.Density
import androidx.test.core.app.ApplicationProvider
import java.io.File
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Rule
import org.junit.Test
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "ru-rRU-w320dp-h568dp-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NativeScreenTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private lateinit var modelSlot: MutableState<Workspace>

    private val member = """{"user_id":"me","name":"Анна","role":"admin"}"""
    private val project = """{"id":"p","name":"Подготовка семестра","members":[$member]}"""
    private val task = """{"id":"t","title":"Обновить расписание","description":"Уточнить аудитории",
        "project_id":"p","status_id":"s","updated_at":"v1","position":-1024,"priority":"high",
        "assignees":[{"id":"me"}],"result_text":null,
        "attachments":[{"id":"f","filename":"Ответ к семинару 12.12.pdf","size_bytes":23520}],"result_attachments":[]}"""

    private fun screen(partial: Boolean = false): Workspace {
        val more = task.replace("\"t\"", "\"b\"").replace("Обновить расписание", "Вторая карточка")
        val count = if (partial) 2 else 1
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val json = when (request.url.encodedPath.removePrefix("/api/v1")) {
                "/auth/logout" -> "{}"
                "/auth/me" -> """{"user":{"id":"me","name":"Анна","email":"qa@example.com"}}"""
                "/projects" -> if (request.method == "POST")
                    """{"project":{"id":"created","name":"Новый учебный год","members":[$member]}}"""
                    else """{"items":[$project]}"""
                "/projects/created/board" -> """{"detail":"Доска пока недоступна"}"""
                "/projects/p/board" -> """{"project":$project,
                    "statuses":[{"id":"s","name":"К выполнению","color":"#607fa4","position":0,"is_done":false},
                    {"id":"d","name":"Готово","color":"#398a62","position":1,"is_done":true}],
                    "pages":{"s":{"items":[$task],"total":$count,"page":1,"page_size":1},
                    "d":{"items":[],"total":0,"page":1,"page_size":1}}}"""
                "/settings/statuses" -> """{"items":[{"id":"s","name":"К выполнению","position":0,"is_done":false}]}"""
                "/tasks" -> when {
                    request.url.queryParameter("page") == "2" -> {
                        check(request.url.queryParameter("status_id") == "s")
                        """{"items":[$more],"total":2,"page":2,"page_size":1}"""
                    }
                    request.url.queryParameter("search") == "Вторая" || request.url.queryParameter("assignee_id") == "me" ->
                        """{"items":[$more],"total":1,"page":1,"page_size":100}"""
                    else -> error("Unexpected task query")
                }
                "/tasks/t" -> """{"task":$task}"""
                "/rhythm/checkins/current" -> """{"checkins":[{"id":"c","project":{"id":"p"},
                    "items":[{"task_id":"t","title":"Обновить расписание","answer":null}]}]}"""
                "/projects/p/digest" -> """{"digest":{"period":{"start":"2026-12-01","end":"2026-12-07"},
                    "summary":{"done":2,"stuck":0,"overdue":1,"due_soon":0,"participation":80},
                    "viewer":{"subscribed":true},"overdue":[{"task_id":"t","title":"Обновить расписание"}]}}"""
                else -> error("Unexpected API call")
            }
            val status = if (request.url.encodedPath.endsWith("/created/board")) 503 else 200
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status)
                .message("test").body(json.toResponseBody()).build()
        }.build()
        val api = TaktApi("http://127.0.0.1", MemoryStore(TokenPair("qa", "qa")), client)
        val model = ui.runOnIdle { Workspace(ApplicationProvider.getApplicationContext(), api) }
        if (!::modelSlot.isInitialized) {
            modelSlot = mutableStateOf(model)
            ui.setContent {
                val active = modelSlot.value
                CompositionLocalProvider(LocalDensity provides Density(1f, 1.35f)) { TaktNativeApp(active) }
            }
        } else ui.runOnIdle { modelSlot.value = model }
        await("Подготовка семестра")
        ui.waitUntil(10000) { !model.busy && model.projects.isNotEmpty() }
        return model
    }

    private fun await(text: String) {
        ui.waitUntil(10000) { ui.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
        ui.waitForIdle()
    }

    private fun awaitWorkspace(model: Workspace) {
        ui.waitUntil(10000) { ui.runOnIdle { !model.busy } }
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

    @Test fun partialBoardSearchMineAndNextPageReachUnloadedRows() {
        screen(partial = true)
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        ui.onNodeWithText("Мои задачи").performClick()
        await("Вторая карточка")
        ui.onNodeWithText("Доска").performClick()
        await("Поиск задач")
        ui.onNodeWithText("Поиск задач").performTextInput("Вторая")
        await("Вторая карточка")
        ui.onNodeWithText("Обновить расписание").assertDoesNotExist()
        ui.onNodeWithText("Сбросить").performClick()
        await("Ещё задачи")
        ui.onNodeWithText("Ещё задачи").performScrollTo().performClick()
        await("Вторая карточка")
        ui.onNodeWithText("Вторая карточка").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("Ещё задачи").assertDoesNotExist()
        shot("board-more")
    }

    @Test
    @Config(qualifiers = "ru-rRU-w320dp-h568dp-night-mdpi")
    fun nightBoardKeepsSelectedColumnWhenClosingNewTask() {
        val model = screen()
        shot("projects-night")
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        shot("board-night")
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("О проекте")
        ui.onNodeWithText("Анна · Администратор").assertExists()
        ui.onNodeWithText("Готово").performClick()
        ui.onNodeWithText("К выполнению").performTouchInput { swipeLeft() }
        ui.waitForIdle()
        ui.onNodeWithContentDescription("Добавить задачу в «Готово»").assertIsDisplayed().performClick()
        await("Новая задача")
        awaitWorkspace(model)
        ui.onNodeWithContentDescription("Назад").performClick()
        await("Готово")
        ui.onNodeWithContentDescription("Добавить задачу в «Готово»").assertIsDisplayed()
        shot("empty-column-night")
    }

    @Test
    @Config(qualifiers = "ru-rRU-w390dp-h844dp-night-mdpi")
    fun nightLoginUsesAllMethods() {
        val model = ui.runOnIdle {
            Workspace(ApplicationProvider.getApplicationContext(), loginClient())
        }
        ui.setContent { TaktNativeApp(model) }
        await("Продолжить с VK ID")
        ui.onNodeWithText("Пароль").assertIsDisplayed()
        ui.onNodeWithText("Продолжить с Яндекс ID").performScrollTo().assertIsDisplayed()
        shot("login-night")
    }

    @Test fun projectCreatedBeforeBoardFailureStaysInListWithoutSecondSubmit() {
        screen()
        ui.onNodeWithContentDescription("Создать проект").performClick()
        ui.onNodeWithText("Название проекта").performTextInput("Новый учебный год")
        ui.onNodeWithText("Создать").performClick()
        await("Доска пока недоступна")
        ui.onNodeWithText("Новый учебный год").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("Создать").assertDoesNotExist()
        ui.onNodeWithText("Название проекта").assertDoesNotExist()
        shot("created-offline")
    }

    @Test fun bottomTabsFollowProjectAndKeepTheSelectedWorkspace() {
        screen()
        ui.onNodeWithText("Профиль").assertIsDisplayed()
        ui.onNodeWithText("Доска").assertDoesNotExist()
        ui.onNodeWithContentDescription("Создать проект").performClick()
        ui.onNodeWithText("Создать").assertIsNotEnabled()
        ui.onNodeWithText("Название проекта").performTextInput("Новый учебный год")
        ui.onNodeWithText("Создать").assertIsEnabled()
        ui.onNodeWithText("Отмена").performClick()
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        ui.onNodeWithText("Профиль").performClick()
        await("qa@example.com")
        ui.onNodeWithText("Выйти из аккаунта").assertIsDisplayed()
        ui.onNodeWithText("Мои задачи").performClick()
        await("Обновить расписание")
        shot("mine")
        ui.onNodeWithText("Главная").performClick()
        await("Мои проекты")
        ui.onNodeWithText("Сводка").assertDoesNotExist()
        ui.onNodeWithText("Доска").assertDoesNotExist()
    }

    @Test fun smallScreenKeepsProjectAndTaskActionsReachable() {
        screen()
        shot("projects")
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        ui.onNodeWithContentDescription("Обновить").assertIsDisplayed()
        for (tab in listOf("Главная", "Доска", "Мои задачи", "Чек-ин", "Сводка", "Профиль")) {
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
        ui.onNodeWithText("Удалить черновик").performClick()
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

    @Test fun severalTaskDraftsSurviveWorkspaceRestartAndRestoreOnlyWhenSelected() {
        val first = screen()
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        fun saveDraft(column: String, title: String): String {
            ui.runOnIdle { first.newTask(column) }
            awaitWorkspace(first)
            ui.runOnIdle { first.edit(requireNotNull(first.editor).draft.copy(title = title)) }
            val requestId = requireNotNull(first.editor).requestId
            ui.runOnIdle { first.saveDraftAndClose() }
            awaitWorkspace(first)
            ui.runOnIdle { assertNull("Draft save failed: ${first.error}", first.editor) }
            return requestId
        }
        val todoRequest = saveDraft("s", "Локальный столбец A")
        val doneRequest = saveDraft("d", "Локальный столбец B")

        val restarted = screen()
        ui.runOnIdle { assertNull("A saved draft must not open over the board", restarted.editor) }
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        ui.runOnIdle { restarted.newTask("d") }
        ui.waitUntil(10000) { ui.runOnIdle { restarted.editor?.draft?.title == "Локальный столбец B" } }
        ui.waitForIdle()
        assertEquals(doneRequest, restarted.editor?.requestId)
        shot("draft-restored-column-d")
        ui.runOnIdle { restarted.discardAndClose() }
        awaitWorkspace(restarted)
        ui.runOnIdle { restarted.newTask("s") }
        ui.waitUntil(10000) { ui.runOnIdle { restarted.editor?.draft?.title == "Локальный столбец A" } }
        ui.waitForIdle()
        assertEquals(todoRequest, restarted.editor?.requestId)
        ui.onNodeWithText("Черновик восстановлен").assertIsDisplayed()
        ui.onNodeWithContentDescription("Создать задачу").assertIsEnabled()
        shot("draft-restored-column-s")
        ui.onNodeWithContentDescription("Назад").performClick()
        ui.onNodeWithText("Сохранить черновик").assertIsDisplayed()
        ui.onNodeWithText("Продолжить").assertIsDisplayed()
        ui.onNodeWithText("Удалить черновик").assertIsDisplayed().performClick()
        awaitWorkspace(restarted)
        ui.runOnIdle { restarted.newTask("s") }
        awaitWorkspace(restarted)
        assertEquals("", restarted.editor?.draft?.title)
    }

    @Test fun immediateBackgroundSaveAndLogoutDoNotResurrectText() {
        val model = screen()
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        ui.runOnIdle { model.newTask("s") }
        awaitWorkspace(model)
        val folder = model.getApplication<android.app.Application>().noBackupFilesDir
        val drafts = DraftStore(File(folder, "task-drafts"))
        ui.runOnIdle {
            model.edit(requireNotNull(model.editor).draft.copy(description = "Последняя строка"))
            model.flushDraft()
        }
        ui.waitUntil(10000) {
            ui.runOnIdle { drafts.read("me", "p", "new:s")?.optJSONObject("draft")?.optString("description") == "Последняя строка" }
        }
        ui.runOnIdle {
            model.edit(requireNotNull(model.editor).draft.copy(description = "Правка перед выходом"))
            model.logout()
        }
        awaitWorkspace(model)
        ui.mainClock.advanceTimeBy(500)
        ui.waitForIdle()
        assertNull(model.editor)
        assertNull(drafts.read("me", "p", "new:s"))
    }

    @Test fun restoredEditorComparesTitlesAndKeepsIndependentDescription() {
        val model = screen()
        ui.onNodeWithText("Подготовка семестра").performClick()
        await("Обновить расписание")
        val item = parseTask(org.json.JSONObject(task)).copy(title = "Первый вариант", updatedAt = "v0")
        val base = TaskDraft.from(item)
        val mine = base.copy(title = "Подготовить отчёт", description = "Нужны данные за март",
            people = listOf("me", "former"))
        val folder = model.getApplication<android.app.Application>().noBackupFilesDir
        val store = DraftStore(File(folder, "task-drafts"))
        val saved = Editor(requireNotNull(model.project), item, mine, base)
        store.write("me", "p", "t", SavedEditor("me", "p", saved).json())
        ui.onNodeWithText("Обновить расписание").performScrollTo().performClick()
        await("Мой вариант")
        ui.onNodeWithText("На доске").assertIsDisplayed()
        shot("draft-conflict")
        ui.onNodeWithText("На доске").performClick()
        ui.waitForIdle()
        assertEquals("Обновить расписание", model.editor?.draft?.title)
        assertEquals("Нужны данные за март", model.editor?.draft?.description)
        ui.onNodeWithContentDescription("Сохранить задачу").assertIsNotEnabled()
        val remove = ui.onNodeWithText("Убрать недоступных исполнителей")
        remove.performScrollTo().assertIsDisplayed()
        shot("draft-removed-member")
        remove.performClick()
        ui.onNodeWithContentDescription("Сохранить задачу").assertIsEnabled()
        ui.runOnIdle { model.discardAndClose() }
        awaitWorkspace(model)
        assertNull(store.read("me", "p", "t"))
    }

    private fun loginClient(failOnce: Boolean = false): TaktApi {
        val firstFailure = java.util.concurrent.atomic.AtomicBoolean(failOnce)
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            check(request.url.encodedPath.endsWith("/auth/oauth/providers"))
            if (firstFailure.getAndSet(false)) throw java.io.IOException("Test connection unavailable")
            val body = """{"native_oauth":true,"email_password":true,
                "providers":{"vk":{"enabled":true},"yandex":{"enabled":true}}}"""
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200)
                .message("test").body(body.toResponseBody()).build()
        }.build()
        return TaktApi("http://127.0.0.1", MemoryStore(), http)
    }

    @Test fun offlineLoginCanRetryProviderListWithoutClearingEmail() {
        val model = ui.runOnIdle {
            Workspace(ApplicationProvider.getApplicationContext(), loginClient(failOnce = true))
        }
        ui.setContent { TaktNativeApp(model) }
        await("Не удалось обновить способы входа.")
        ui.onNodeWithText("Email").performTextInput("team@example.com")
        ui.onNodeWithText("Повторить").performScrollTo().performClick()
        await("Продолжить с VK ID")
        ui.onNodeWithText("team@example.com").assertExists()
        ui.onNodeWithText("Повторить").assertDoesNotExist()
        ui.onNodeWithText("Продолжить с VK ID").assertIsDisplayed()
        ui.runOnIdle { model.receiveOAuth("taktnative://oauth/callback?state=lost&code=sample") }
        await("Вход нужно начать заново на этом устройстве.")
        ui.onNodeWithText("team@example.com").assertExists()
    }

    @Test fun allEnabledMethodsFitOrScrollOnSmallScreen() {
        val model = ui.runOnIdle {
            Workspace(ApplicationProvider.getApplicationContext(), loginClient())
        }
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.35f)) { TaktNativeApp(model) }
        }
        await("Продолжить с VK ID")
        ui.onNodeWithText("Войти").assertIsNotEnabled()
        shot("login-first")
        ui.onNodeWithText("Продолжить с VK ID").performScrollTo().assertIsEnabled()
        ui.onNodeWithText("Продолжить с Яндекс ID").performScrollTo().assertIsDisplayed()
        shot("oauth-compact")
        ui.onNodeWithText("Email").performScrollTo().assertIsDisplayed()
        shot("oauth-top")
    }

    @Test
    @Config(qualifiers = "ru-rRU-w667dp-h320dp-land-mdpi")
    fun landscapeLoginIsUsableWithLargerFont() {
        val model = ui.runOnIdle {
            Workspace(ApplicationProvider.getApplicationContext(), loginClient())
        }
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.35f)) { TaktNativeApp(model) }
        }
        await("Войти")
        ui.onNodeWithText("Email").assertIsDisplayed()
        ui.onNodeWithText("Пароль").assertIsDisplayed()
        ui.onNodeWithText("Войти").performScrollTo().assertIsDisplayed().assertIsNotEnabled()
        shot("login-wide")
        ui.onNodeWithText("Создать аккаунт").performScrollTo().performClick()
        ui.onNodeWithText("Имя").performTextInput("Новая команда")
        ui.onNodeWithText("Email").performTextInput("team@example.com")
        ui.onNodeWithText("Пароль").performTextInput("sample-password")
        ui.onNodeWithText("Повторите пароль").performTextInput("sample")
        ui.onNodeWithText("Получить код").performScrollTo().assertIsNotEnabled()
        ui.onNodeWithText("Пароли не совпадают").assertExists()
        ui.onNodeWithText("Вернуться ко входу").performScrollTo().performClick()
        ui.onNodeWithText("Забыли пароль?").performScrollTo().performClick()
        ui.onNodeWithText("Получить код").assertIsNotEnabled()
        ui.onNodeWithText("Вернуться ко входу").performScrollTo().performClick()
        ui.onNodeWithText("Email").performTextInput("test@example.com")
        ui.onNodeWithText("Пароль").performTextInput("sample")
        ui.onNodeWithText("Войти").performScrollTo().assertIsEnabled()
    }

    @Test fun loginPasswordCanBeShownAndInputsRemainAfterFailure() {
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val json = if (request.url.encodedPath.endsWith("/auth/oauth/providers")) {
                """{"native_oauth":false,"email_password":true,"providers":{}}"""
            } else """{"detail":{"error":{"code":"invalid_credentials","message":"Проверьте email и пароль"}}}"""
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(
                if (request.url.encodedPath.endsWith("/auth/oauth/providers")) 200 else 401
            ).message("test").body(json.toResponseBody()).build()
        }.build()
        val api = TaktApi("http://127.0.0.1", MemoryStore(), http)
        val model = ui.runOnIdle { Workspace(ApplicationProvider.getApplicationContext(), api) }
        ui.setContent { TaktNativeApp(model) }
        await("Войти")
        ui.onNodeWithText("Email").performTextInput("team@example.com")
        ui.onNodeWithText("Пароль").performTextInput("sample-password")
        ui.onNodeWithContentDescription("Показать пароль").performClick()
        ui.onNodeWithText("sample-password").assertExists()
        ui.onNodeWithText("Войти").performClick()
        await("Проверьте email и пароль")
        ui.onNodeWithText("team@example.com").assertExists()
        ui.onNodeWithText("sample-password").assertExists()
        shot("login-error-retained")
    }
}
