package ru.gadzhilaev.takt.nativeandroid

import android.app.Application
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject
import kotlinx.coroutines.CancellationException
import ru.gadzhilaev.takt.nativeandroid.feature.board.data.BoardMove
import ru.gadzhilaev.takt.nativeandroid.feature.board.data.previewMove
import ru.gadzhilaev.takt.nativeandroid.feature.board.data.rollbackMove
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.TaskActivity
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.isVisibleTaskActivity
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.canDeleteTask
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.withoutDeletedTask
import ru.gadzhilaev.takt.nativeandroid.feature.projects.data.normalizedProjectName
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.withLock

internal enum class EmailAction(val path: String) { Register("register"), Reset("forgot-password") }
internal enum class Screen { Restoring, Login, Projects, Workspace, Notices, Profile }
internal enum class ProjectListState { Pending, Ready, Unavailable }
internal enum class Section(val title: String) {
    Board("Доска"), Mine("Мои задачи"), Rhythm("Чек-ин"), Summary("Сводка")
}

internal data class Editor(
    val project: NativeProject,
    val original: NativeTask?,
    val draft: TaskDraft,
    val initial: TaskDraft = draft,
    val requestId: String = UUID.randomUUID().toString(),
    val conflict: NativeTask? = null,
    val restored: Boolean = false
) {
    val dirty get() = draft != initial
    fun resolve(keep: Boolean): Editor {
        val latest = conflict ?: return this
        val server = TaskDraft.from(latest)
        var merged = server
        for (field in DraftField.entries) {
            if (!field.same(draft, initial) && (field.same(server, initial) || keep)) {
                merged = field.copyValue(merged, draft)
            }
        }
        return copy(original = latest, draft = merged, initial = server, conflict = null)
    }
}

/** Local editor state only. It never contains session tokens or other account secrets. */
internal data class SavedEditor(val userId: String, val projectId: String, val editor: Editor) {
    fun json() = JSONObject().put("user_id", userId).put("project_id", projectId)
        .put("task_id", editor.original?.id ?: "").put("request_id", editor.requestId)
        .put("draft", draftJson(editor.draft)).put("initial", draftJson(editor.initial))

    companion object {
        private fun draftJson(d: TaskDraft) = JSONObject().put("title", d.title).put("description", d.description)
            .put("status_id", d.statusId).put("priority", d.priority).put("people", JSONArray(d.people))
            .put("result", d.result).put("due", d.due)
        private fun parseDraft(j: JSONObject) = TaskDraft(j.getString("title"), j.getString("description"),
            j.getString("status_id"), j.getString("priority"), j.getJSONArray("people").let { a ->
                List(a.length()) { a.getString(it) }
            }, j.getString("result"), j.optString("due"))
        fun parse(j: JSONObject, project: NativeProject, original: NativeTask?): SavedEditor {
            val initial = parseDraft(j.getJSONObject("initial"))
            val draft = parseDraft(j.getJSONObject("draft"))
            return SavedEditor(j.getString("user_id"), project.id,
                Editor(project, original, draft, initial, j.getString("request_id")))
        }
    }
}

internal class DraftStore(private val directory: File) {
    private fun file(user: String, project: String, editor: String) =
        File(directory, "${UUID.nameUUIDFromBytes("$user:$project:$editor".toByteArray())}.json")
    fun read(user: String, project: String, editor: String): JSONObject? =
        file(user, project, editor).takeIf { it.isFile }?.let { JSONObject(it.readText()) }
    fun write(user: String, project: String, editor: String, value: JSONObject) {
        val target = file(user, project, editor)
        target.parentFile?.mkdirs()
        val temp = File(target.parentFile, "${target.name}.tmp")
        // Keep the last complete draft readable even if storage fills up during a write.
        try {
            temp.writeText(value.toString())
            Files.move(temp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE,
                StandardCopyOption.REPLACE_EXISTING)
        } finally { temp.delete() }
    }
    fun clear(user: String, project: String, editor: String) {
        val target = file(user, project, editor)
        target.delete(); File(target.parentFile, "${target.name}.tmp").delete()
    }
    fun clearProject(user: String, project: String) = removeMatching(user) { it == project }

    fun clearUnavailableProjects(user: String, projects: List<NativeProject>) {
        val byId = projects.associateBy { it.id }
        removeMatching(user) { id -> byId[id]?.isViewer(user) ?: true }
    }

    private fun removeMatching(user: String, matches: (String) -> Boolean) {
        directory.listFiles()?.forEach { file ->
            if (!file.name.endsWith(".json")) return@forEach
            val remove = runCatching {
                val value = JSONObject(file.readText())
                value.getString("user_id") == user && matches(value.getString("project_id"))
            }.getOrDefault(false)
            if (remove) {
                file.delete()
                File(file.parentFile, "${file.name}.tmp").delete()
            }
        }
    }
    fun clearAll() { directory.listFiles()?.forEach { it.delete() } }
}

internal data class Export(val taskId: String, val file: Attachment?, val result: Boolean)

internal class Workspace(app: Application, private val api: TaktApi) : AndroidViewModel(app) {
    constructor(app: Application) : this(app, TaktApi(BuildConfig.API_BASE, SecureTokens(app)))
    private val resolver = app.contentResolver
    private val draftStore = DraftStore(File(app.noBackupFilesDir, "task-drafts"))
    private val realtime = BoardRealtime(api,
        { id -> viewModelScope.launch { scheduleRealtimeRefresh(id) } },
        {},
        { project?.id?.let { id -> viewModelScope.launch { scheduleRealtimeRefresh(id) } } },
        onDeleted = { projectId, taskId ->
            viewModelScope.launch {
                if (foreground && screen == Screen.Workspace && project?.id == projectId) {
                    board = board?.withoutDeletedTask(taskId)
                    if (editor?.original?.id == taskId && deletingTaskId != taskId) missingTaskId = taskId
                }
            }
        })
    private val draftMutex = kotlinx.coroutines.sync.Mutex()
    private var foreground = false
    private var realtimeRefreshJob: kotlinx.coroutines.Job? = null
    private var realtimeGeneration = 0L
    private var draftWriteJob: kotlinx.coroutines.Job? = null
    private val pendingBoardMoves = mutableMapOf<String, Long>()
    private var boardMoveSequence = 0L
    var methods by mutableStateOf(LoginMethods())
        private set
    var methodsUnavailable by mutableStateOf(false)
        private set
    private var interruptedLogin = false
    var oauthLaunch by mutableStateOf<String?>(null)
        private set
    private var pendingOAuth: OAuthAttempt? = null
    var action by mutableStateOf<EmailAction?>(null)
        private set
    var recipient by mutableStateOf("")
        private set
    var resetCompleted by mutableStateOf(false)
        private set
    var screen by mutableStateOf(Screen.Restoring)
        private set
    var section by mutableStateOf(Section.Board)
        private set
    var userId by mutableStateOf("")
        private set
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
    var projects by mutableStateOf(emptyList<NativeProject>())
        private set
    var projectListState by mutableStateOf(ProjectListState.Pending)
        private set
    var board by mutableStateOf<BoardWindow?>(null)
        private set
    val project get() = board?.project
    val columns get() = board?.columns.orEmpty()
    var account by mutableStateOf<Account?>(null)
        private set
    var notices by mutableStateOf(emptyList<Notice>())
        private set
    var editor by mutableStateOf<Editor?>(null)
        private set
    var missingTaskId by mutableStateOf<String?>(null)
        private set
    var deletingTaskId by mutableStateOf<String?>(null)
        private set
    var check by mutableStateOf<DailyCheck?>(null)
        private set
    var replies by mutableStateOf(emptyMap<String, Reply>())
        private set
    var digest by mutableStateOf<Digest?>(null)
        private set
    var period by mutableStateOf("week")
        private set
    var pendingExport: Export? = null
    var pendingUpload: Pair<String, Boolean>? = null
    val canEdit get() = project?.canEdit(userId) == true

    fun moveTask(taskId: String, statusId: String, insertion: Int, onRollback: () -> Unit) {
        val current = board ?: return
        if (!canEdit || project?.isViewer(userId) == true || pendingBoardMoves.containsKey(taskId)) return
        val source = current.pages.values.asSequence().flatMap { it.items.asSequence() }.firstOrNull { it.id == taskId } ?: return
        val destination = current.pages[statusId] ?: return
        val destinationCount = destination.items.count { it.id != taskId }
        val needsNextPosition = insertion >= destinationCount && destination.items.size < destination.total
        val token = ++boardMoveSequence
        pendingBoardMoves[taskId] = token
        viewModelScope.launch {
            var move: BoardMove? = null
            try {
                val nextPosition = if (needsNextPosition) {
                    val nextPage = destination.items.size / destination.pageSize + 1
                    api.taskPage(current.project.id, nextPage, destination.pageSize, statusId).items.firstOrNull()?.position
                        ?: throw ApiFailure(409, "Не удалось определить место после последней карточки. Обновите доску.")
                } else null
                val latest = board ?: return@launch
                val latestTask = latest.pages.values.asSequence().flatMap { it.items.asSequence() }
                    .firstOrNull { it.id == taskId }
                if (latest.project.id != current.project.id || latestTask?.updatedAt != source.updatedAt) {
                    throw ApiFailure(409, "Карточка изменилась. Обновите доску и повторите перенос.")
                }
                val appliedMove = latest.previewMove(taskId, statusId, insertion, nextPosition)
                    ?: throw ApiFailure(409, "Карточка больше не отображается на доске.")
                move = appliedMove
                if (appliedMove.previous.statusId == appliedMove.optimistic.statusId &&
                    appliedMove.previous.position == appliedMove.optimistic.position) return@launch
                board = latest.replace(appliedMove.optimistic, appliedMove.previous)
                val saved = api.moveTask(appliedMove.previous, appliedMove.optimistic.statusId, appliedMove.optimistic.position)
                if (pendingBoardMoves[taskId] == token) {
                    val latest = board
                    val visible = latest?.pages?.values?.asSequence()?.flatMap { it.items.asSequence() }
                        ?.firstOrNull { it.id == taskId }
                    if (latest != null && visible?.updatedAt == move.previous.updatedAt) board = latest.replace(saved, move.optimistic)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (pendingBoardMoves[taskId] == token) {
                    if (board?.project?.id != current.project.id) return@launch
                    val previousBoard = board
                    move?.let { board = previousBoard?.rollbackMove(it) }
                    if (move == null || board !== previousBoard) onRollback()
                    if (e is ApiFailure && e.code == 401 || e is SessionChanged) reset()
                    error = when (e) {
                        is ApiFailure, is SessionChanged -> e.message
                        is IOException -> "Не удалось переместить задачу. Проверьте соединение и повторите."
                        else -> "Не удалось переместить задачу. Повторите попытку."
                    }
                }
            } finally {
                if (pendingBoardMoves[taskId] == token) pendingBoardMoves.remove(taskId)
            }
        }
    }

    init { restore() }

    private fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        viewModelScope.launch {
            try {
                action()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e is ApiFailure && e.code == 401 || e is SessionChanged) reset()
                error = when (e) {
                    is ApiFailure, is SessionChanged -> e.message
                    is IOException -> "Не удалось передать данные. Проверьте соединение и повторите."
                    else -> "Не удалось выполнить действие. Повторите попытку."
                }
            } finally { busy = false }
        }
    }

    private fun clearOAuth() {
        pendingOAuth = null
        oauthLaunch = null
    }

    private suspend fun reset(clearDrafts: Boolean = true) {
        realtime.stop()
        realtimeRefreshJob?.cancel()
        draftWriteJob?.cancel()
        if (clearDrafts) draftMutex.withLock { withContext(Dispatchers.IO) { draftStore.clearAll() } }
        clearOAuth()
        userId = ""
        account = null
        board = null
        projects = emptyList()
        projectListState = ProjectListState.Pending
        editor = null
        notices = emptyList()
        check = null
        replies = emptyMap()
        digest = null
        pendingExport = null
        pendingUpload = null
        period = "week"
        action = null
        recipient = ""
        resetCompleted = false
        screen = Screen.Login
    }

    fun restore() = run {
        val restored = api.restore()
        if (restored == null) {
            reset(clearDrafts = false)
            if (interruptedLogin) error = "Вход прерван. Выберите способ входа заново."
        } else signedIn(restored)
        interruptedLogin = false
    }

    // Loading provider flags must never block password login on a slow connection.
    suspend fun refreshMethods() {
        methodsUnavailable = false
        try {
            val latest = api.loginMethods()
            if (screen == Screen.Login && action == null) methods = latest
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // Old or unreachable backend: preserve access to email and password.
            methodsUnavailable = true
        }
    }

    fun beginOAuth(provider: OAuthProvider) = run {
        if (screen != Screen.Login || action != null || provider !in methods.providers) return@run
        clearOAuth()
        val attempt = api.startOAuth(provider)
        pendingOAuth = attempt
        oauthLaunch = attempt.launch.toString()
    }

    fun browserOpened(opened: Boolean) {
        oauthLaunch = null
        if (!opened) {
            clearOAuth()
            error = "Не удалось открыть браузер. Проверьте, установлен ли он."
        }
    }

    fun receiveOAuth(callback: String) {
        if (screen == Screen.Restoring) {
            // A cold start has no verifier. Keep only the reason, never the callback URL.
            interruptedLogin = true
            return
        }
        if (screen != Screen.Login || action != null || busy) return
        val attempt = pendingOAuth
        clearOAuth()
        if (attempt == null) {
            error = "Вход нужно начать заново на этом устройстве."
            return
        }
        run { signedIn(api.finishOAuth(attempt, callback)) }
    }

    fun login(email: String, password: String) = run {
        clearOAuth()
        signedIn(api.login(email, password))
    }

    fun chooseAction(next: EmailAction?) {
        if (busy) return
        clearOAuth()
        action = next
        recipient = ""
        resetCompleted = false
        error = null
    }

    fun requestCode(email: String, name: String, password: String) = run {
        val step = action ?: return@run
        recipient = api.requestCode(step, email, name, password)
    }

    fun verifyCode(code: String, password: String) = run {
        if (recipient.isBlank()) return@run
        when (action) {
            EmailAction.Register -> signedIn(api.verifyRegistration(recipient, code))
            EmailAction.Reset -> {
                api.confirmReset(recipient, code, password)
                action = null
                resetCompleted = true
            }
            null -> return@run
        }
    }

    private suspend fun signedIn(id: String) {
        clearOAuth()
        action = null
        recipient = ""
        resetCompleted = false
        userId = id
        screen = Screen.Projects
        loadProjectList()
    }

    fun logout() = run { try { api.logout() } finally { reset() } }

    fun openProfile() = run {
        realtime.stop()
        screen = Screen.Profile
        val current = api.account()
        if (current.id != userId) throw SessionChanged()
        account = current
    }

    fun closeProfile() {
        if (busy) return
        error = null
        screen = if (project == null) Screen.Projects else Screen.Workspace
        if (screen == Screen.Workspace && foreground) {
            realtime.start(requireNotNull(project).id)
            scheduleRealtimeRefresh(requireNotNull(project).id)
        }
    }

    fun toProjects() {
        if (busy) return
        realtime.stop()
        error = null
        resetBoard()
    }

    fun reloadProjects() = run { loadProjectList() }

    private suspend fun loadProjectList() {
        val owner = userId
        try {
            refreshProjects(owner)
        } catch (e: Exception) {
            if (e is CancellationException || e is SessionChanged || e is ApiFailure && e.code == 401) throw e
            if (owner == userId) projectListState = ProjectListState.Unavailable
        }
    }

    private suspend fun refreshProjects(owner: String) {
        val complete = api.projects(includeArchived = true)
        if (owner != userId) return
        projects = complete.filterNot { it.archived }
        projectListState = ProjectListState.Ready
        board?.let { current ->
            val membership = projects.find { it.id == current.project.id }
            if (membership == null) {
                draftWriteJob?.cancel()
                resetBoard()
            } else if (membership.isViewer(owner)) {
                // Apply the downgrade even if the subsequent board fetch goes offline.
                draftWriteJob?.cancel()
                editor = null
                board = current.copy(project = membership)
            }
        }
        draftMutex.withLock {
            withContext(Dispatchers.IO) { draftStore.clearUnavailableProjects(owner, complete) }
        }
    }

    fun createProject(name: String, onCreated: () -> Unit) = run {
        val validName = normalizedProjectName(name)
            ?: throw IllegalArgumentException("Введите название от 1 до 200 символов.")
        val created = api.createProject(validName)
        projects = listOf(created) + projects.filterNot { it.id == created.id }
        // The create request has already succeeded. A failed board read must not offer a second POST.
        onCreated()
        openBoard(created)
    }

    fun renameProject(item: NativeProject, rawName: String) = run {
        val name = normalizedProjectName(rawName) ?: throw IllegalArgumentException("Введите название от 1 до 200 символов.")
        val owner = userId
        val latest = api.projects(includeArchived = true).find { it.id == item.id }
            ?: throw ApiFailure(404, "Проект больше недоступен.")
        if (owner != userId) return@run
        if (!latest.isAdmin(owner)) throw ApiFailure(403, "Нужны права администратора проекта.")
        val saved = api.renameProject(item.id, name)
        if (owner != userId) return@run
        projects = projects.map { if (it.id == saved.id) saved else it }
        board?.takeIf { it.project.id == saved.id }?.let { board = it.copy(project = saved) }
    }

    fun deleteProject(item: NativeProject) = run {
        val owner = userId
        val latest = api.projects(includeArchived = true).find { it.id == item.id }
            ?: throw ApiFailure(404, "Проект больше недоступен.")
        if (owner != userId) return@run
        if (!latest.isAdmin(owner)) throw ApiFailure(403, "Нужны права администратора проекта.")
        if (latest.isDefault) throw ApiFailure(400, "Нельзя удалить основной проект.")
        api.deleteProject(item.id)
        if (owner != userId) return@run
        projects = projects.filterNot { it.id == item.id }
        if (project?.id == item.id) {
            draftWriteJob?.cancel()
            draftMutex.withLock { withContext(Dispatchers.IO) { draftStore.clearProject(owner, item.id) } }
            realtime.stop()
            resetBoard()
        }
    }

    fun leaveProject(item: NativeProject) = run {
        val owner = userId
        val latest = api.projects(includeArchived = true).find { it.id == item.id }
            ?: throw ApiFailure(404, "Проект больше недоступен.")
        if (owner != userId) return@run
        if (latest.isAdmin(owner)) throw ApiFailure(403, "Администратор не может выйти из проекта.")
        api.leaveProject(item.id)
        if (owner != userId) return@run
        projects = projects.filterNot { it.id == item.id }
        if (project?.id == item.id) {
            draftWriteJob?.cancel()
            draftMutex.withLock { withContext(Dispatchers.IO) { draftStore.clearProject(owner, item.id) } }
            realtime.stop()
            resetBoard()
        }
    }

    fun openProject(item: NativeProject) = run { openBoard(item) }

    fun saveColumn(column: NativeColumn?, name: String, color: String, done: Boolean) = run {
        val current = board ?: return@run
        if (!canEdit || project?.id != current.project.id) return@run
        api.saveColumn(current.project.id, column, name, color, done)
        board = readBoard(current.project.id)
    }

    fun deleteColumn(id: String, target: String?) = run {
        val current = board ?: return@run
        if (!canEdit || current.columns.size <= 1 || current.columns.none { it.id == id }) return@run
        api.deleteColumn(id, target)
        board = readBoard(current.project.id)
    }

    private suspend fun readBoard(projectId: String): BoardWindow {
        try {
            return api.board(projectId)
        } catch (error: ApiFailure) {
            if (error.code in listOf(403, 404)) checkMembership(projectId)
            throw error
        }
    }

    private suspend fun checkMembership(id: String) {
        // A missing legacy board endpoint is not proof of losing membership.
        // Hide the inaccessible board now, but delete drafts only after a full list.
        projects = projects.filterNot { it.id == id }
        if (project?.id == id) {
            draftWriteJob?.cancel()
            resetBoard()
        }
        projectListState = ProjectListState.Unavailable
        loadProjectList()
    }

    private suspend fun openBoard(item: NativeProject) {
        val next = readBoard(item.id)
        if (next.project.isViewer(userId)) {
            draftWriteJob?.cancel()
            draftMutex.withLock { withContext(Dispatchers.IO) { draftStore.clearProject(userId, item.id) } }
            if (editor?.project?.id == item.id) editor = null
        }
        if (project?.id != item.id) {
            editor = null
            check = null
            replies = emptyMap()
            digest = null
        }
        board = next
        screen = Screen.Workspace
        section = Section.Board
        if (foreground) realtime.start(item.id)
    }

    fun setRealtimeForeground(active: Boolean) {
        foreground = active
        if (!active || screen != Screen.Workspace || project == null) {
            realtime.stop()
            realtimeRefreshJob?.cancel()
        } else {
            realtime.start(requireNotNull(project).id)
            scheduleRealtimeRefresh(requireNotNull(project).id)
        }
    }

    private fun scheduleRealtimeRefresh(projectId: String) {
        val owner = userId
        val version = ++realtimeGeneration
        realtimeRefreshJob?.cancel()
        realtimeRefreshJob = viewModelScope.launch {
            kotlinx.coroutines.delay(350)
            val current = board ?: return@launch
            if (!foreground || screen != Screen.Workspace || owner != userId || current.project.id != projectId) return@launch
            try {
                val latest = readBoard(projectId)
                if (version == realtimeGeneration && foreground && owner == userId && board === current && latest.project.id == projectId) {
                    board = latest
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Realtime refresh is silent; the next event or foreground transition retries it.
            }
        }
    }

    fun more(column: String) = run {
        val current = board ?: return@run
        val page = current.pages[column] ?: return@run
        if (page.items.size >= page.total) return@run
        val number = page.items.size / page.pageSize + 1
        try {
            val result = api.taskPage(current.project.id, number, page.pageSize, statusId = column)
            board = current.merge(column, result)
        } catch (e: ApiFailure) {
            if (e.code == 403) checkMembership(current.project.id)
            throw e
        } catch (_: IllegalArgumentException) {
            // Two people may have moved the same rows while this page was in flight.
            board = readBoard(current.project.id)
            error = "Порядок задач изменился. Доска обновлена."
        }
    }

    suspend fun matches(current: BoardWindow, search: String, mine: Boolean, page: Int): TaskPage {
        val id = current.project.id
        val owner = userId
        try {
            return api.taskPage(id, page, search = search, assignee = if (mine) owner else null)
        } catch (e: ApiFailure) {
            if (userId == owner && board === current) {
                if (e.code == 403) checkMembership(id)
                if (e.code == 401) reset()
            }
            throw e
        }
    }

    fun tab(next: Section, refresh: Boolean = false) = run {
        val current = project ?: return@run
        when (next) {
            Section.Board, Section.Mine -> if (refresh) {
                refreshProjects(userId)
                val item = projects.find { it.id == current.id } ?: return@run
                openBoard(item)
            }
            Section.Rhythm -> applyCheckin(api.checkin(current.id))
            Section.Summary -> digest = api.digest(current.id, period)
        }
        section = next
        screen = Screen.Workspace
    }

    private fun resetBoard() {
        editor = null
        board = null
        check = null
        replies = emptyMap()
        digest = null
        screen = Screen.Projects
    }

    fun startCheck() = run { applyCheckin(api.startCheckin(requireNotNull(project).id)) }
    private fun applyCheckin(item: DailyCheck) {
        val pending = item.items.filter { it.answer.isEmpty() }.map { it.taskId }.toSet()
        replies = if (check?.id == item.id) replies.filterKeys { it in pending } else emptyMap()
        check = item
    }

    fun reply(id: String, choice: Reply) {
        if (!busy) replies = replies + (id to choice)
    }

    fun sendCheck() = run {
        val id = check?.id ?: return@run
        if (replies.isEmpty()) return@run
        applyCheckin(api.answer(id, replies))
        board = readBoard(requireNotNull(project).id)
    }

    fun changePeriod(next: String) = run {
        digest = api.digest(requireNotNull(project).id, next)
        period = next
    }

    fun subscribe(enabled: Boolean) = run {
        api.subscribe(requireNotNull(project).id, enabled)
        digest = digest?.copy(subscribed = enabled)
    }

    fun notifications() = run {
        realtime.stop()
        notices = api.notices()
        screen = Screen.Notices
    }

    fun read(entry: Notice) = run {
        if (!entry.read) {
            api.readNotice(entry.id)
            notices = notices.map { if (it.id == entry.id) it.copy(read = true) else it }
        }
        if (entry.projectId.isEmpty()) return@run
        val target = projects.find { it.id == entry.projectId } ?: return@run
        openBoard(target)
        if (entry.taskId.isNotBlank()) {
            val fresh = api.task(entry.taskId)
            startEdit(fresh)
            val opened = editor ?: return@run
            restoreDraft(opened.project, opened, fresh)
        }
    }

    fun openTask(id: String) = run {
        val fresh = api.task(id)
        startEdit(fresh)
        val opened = editor ?: return@run
        restoreDraft(opened.project, opened, fresh)
    }

    suspend fun taskActivity(id: String): List<TaskActivity> = try {
        api.taskActivity(id).filter(::isVisibleTaskActivity)
    } catch (failure: ApiFailure) {
        if (failure.code == 404 && editor?.original?.id == id && deletingTaskId != id) {
            missingTaskId = id
            board = board?.withoutDeletedTask(id)
        }
        throw failure
    }

    fun deleteTask(id: String) {
        val current = editor ?: return
        val activeProject = project ?: return
        if (busy || deletingTaskId != null || current.original?.id != id ||
            !canDeleteTask(activeProject, userId, current.original)) return
        val key = draftKey(current)
        run {
            deletingTaskId = id
            try {
                var alreadyGone = false
                try { api.deleteTask(id) } catch (e: ApiFailure) {
                    if (e.code != 404) throw e
                    alreadyGone = true
                }
                if (editor?.original?.id != id || project?.id != activeProject.id || userId != key.first) return@run
                draftWriteJob?.cancel()
                editor = null
                board = board?.withoutDeletedTask(id)
                if (alreadyGone) error = "Эту задачу уже удалили."
                scheduleRealtimeRefresh(activeProject.id)
                try { clearDraftNow(key) } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    error = "Задача удалена. Не удалось очистить локальный черновик."
                }
            } finally { deletingTaskId = null }
        }
    }

    private fun startEdit(task: NativeTask) {
        missingTaskId = null
        val current = requireNotNull(project)
        if (task.projectId == current.id) editor = Editor(current, task, TaskDraft.from(task))
    }

    fun newTask(column: String) {
        val current = project ?: return
        if (!canEdit || busy || columns.none { it.id == column }) return
        val next = Editor(current, null, TaskDraft("", "", column, "medium", listOf(userId), ""))
        editor = next
        run {
            try { restoreDraft(current, next) }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { if (editor == next) error = "Не удалось прочитать черновик с устройства." }
        }
    }

    fun edit(draft: TaskDraft) {
        if (!busy && canEdit) {
            editor = editor?.copy(draft = draft)
            scheduleDraftWrite()
        }
    }

    fun resolve(keep: Boolean) {
        if (busy || !canEdit) return
        editor = editor?.chooseFirst(keep)
        scheduleDraftWrite()
        error = null
    }
    fun saveDraftAndClose() = run {
        val current = editor ?: return@run
        draftWriteJob?.cancel()
        if (!storeBeforeClosing(current)) return@run
        if (editor === current || editor == current) { editor = null; error = null }
    }
    fun discardAndClose() = run {
        val current = editor ?: return@run
        draftWriteJob?.cancel()
        clearDraftNow(draftKey(current))
        if (editor == current) { editor = null; error = null }
    }
    fun closeEditor() = discardAndClose()

    fun flushDraft() {
        if (!busy && canEdit && editor != null) scheduleDraftWrite(immediate = true)
    }

    private fun scheduleDraftWrite(immediate: Boolean = false) {
        val value = editor ?: return
        draftWriteJob?.cancel()
        draftWriteJob = viewModelScope.launch {
            if (!immediate) kotlinx.coroutines.delay(300)
            try { if (value.dirty) writeDraft(value) else clearDraftNow(draftKey(value)) }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) {
                if (editor == value) error = "Не удалось сохранить черновик на устройстве. Проверьте свободное место и повторите."
            }
        }
    }
    private suspend fun storeBeforeClosing(current: Editor): Boolean = try {
        writeDraft(current)
        true
    } catch (e: IOException) {
        error = "Не удалось записать черновик. Проверьте свободное место и повторите."
        false
    }

    private suspend fun writeDraft(value: Editor) {
        if (value.project.id.isBlank() || userId.isBlank()) return
        val saved = SavedEditor(userId, value.project.id, value)
        val (owner, projectId, target) = draftKey(value)
        draftMutex.withLock {
            if (editor !== value || userId != owner || board?.project?.id != projectId) return@withLock
            withContext(Dispatchers.IO) { draftStore.write(owner, projectId, target, saved.json()) }
        }
    }
    private fun draftKey(value: Editor): Triple<String, String, String> = Triple(
        userId, value.project.id, value.original?.id ?: "new:${value.initial.statusId}"
    )
    private suspend fun clearDraftNow(key: Triple<String, String, String>) {
        draftMutex.withLock { withContext(Dispatchers.IO) { draftStore.clear(key.first, key.second, key.third) } }
    }
    private suspend fun restoreDraft(current: NativeProject, activeEditor: Editor, fresh: NativeTask? = null) {
        if (activeEditor.project.id != current.id) return
        val owner = userId
        val key = draftKey(activeEditor)
        val stored = draftMutex.withLock { withContext(Dispatchers.IO) { draftStore.read(key.first, key.second, key.third) } } ?: return
        if (editor !== activeEditor || userId != owner || project?.id != current.id) return
        if (stored.optString("user_id") != owner || stored.optString("project_id") != current.id ||
            stored.optString("task_id") != fresh?.id.orEmpty() || !current.canEdit(owner)) {
            clearDraftNow(key)
            return
        }
        val saved = SavedEditor.parse(stored, current, fresh).editor.copy(restored = true)
        if (draftKey(saved) != key) return
        val result = if (fresh == null) saved else saved.compareWith(fresh)
        if (result.dirty || result.conflict != null) editor = result else clearDraftNow(key)
    }
    private fun replace(saved: NativeTask) {
        if (saved.projectId != project?.id) return
        board = board?.replace(saved, editor?.original)
    }

    fun save() = run {
        val current = editor ?: return@run
        if (!canEdit || !current.canSubmit(columns)) return@run
        val done = columns.first { it.id == current.draft.statusId }.done
        draftWriteJob?.cancel()
        if (!storeBeforeClosing(current)) return@run
        try {
            val saved = api.saveTask(current.project.id, current.requestId, current.original, current.draft, done)
            replace(saved)
            clearDraftNow(draftKey(current))
            editor = null
        } catch (e: ApiFailure) {
            if (e.code != 409 || current.original == null) throw e
            val latest = api.task(current.original.id)
            replace(latest)
            editor = current.compareWith(latest)
            scheduleDraftWrite()
        }
    }

    fun removeFile(taskId: String, fileId: String) = run {
        val current = editor ?: return@run
        val task = current.original ?: return@run
        if (!canEdit || current.dirty || current.conflict != null || task.id != taskId) return@run
        if (task.files.none { it.id == fileId } &&
            !(task.completed && task.resultFiles.any { it.id == fileId })) return@run
        val saved = api.removeFile(task.id, fileId)
        replace(saved)
        startEdit(saved)
    }

    fun download(target: Uri?) {
        val request = pendingExport ?: return
        pendingExport = null
        if (target == null || request.taskId != editor?.original?.id) return
        run {
            api.download(request.taskId, request.file, request.result) {
                resolver.openOutputStream(target, "wt") ?: throw IOException()
            }
        }
    }

    fun upload(source: Uri?) {
        val (taskId, result) = pendingUpload ?: return
        pendingUpload = null
        if (source == null || editor?.original?.id != taskId || !canEdit) return
        run {
            val saved = withContext(Dispatchers.IO) {
                val label = resolver.query(source, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                }?.substringAfterLast('/')?.substringAfterLast('\\')?.take(200)?.ifBlank { null } ?: "file"
                val cache = File.createTempFile("upload-", ".tmp", getApplication<Application>().cacheDir)
                try {
                    cache.outputStream().use { out ->
                        (resolver.openInputStream(source) ?: throw IOException()).use { input ->
                            val block = ByteArray(65536)
                            var size = 0L
                            while (true) {
                                val n = input.read(block)
                                if (n < 0) break
                                size += n
                                if (size > TaktApi.MAX_FILE) throw ApiFailure(413, "Файл больше 20 МБ")
                                out.write(block, 0, n)
                            }
                            if (size == 0L) throw ApiFailure(422, "Файл пуст")
                        }
                    }
                    api.upload(taskId, cache, label, result)
                } finally { cache.delete() }
            }
            replace(saved)
            startEdit(saved)
        }
    }
}
