package ru.gadzhilaev.takt.nativeandroid

import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.ResponseBody
import org.json.JSONArray
import org.json.JSONObject
import ru.gadzhilaev.takt.nativeandroid.feature.tasks.data.toTaskActivity

internal class ApiFailure(val code: Int, message: String) : Exception(message)
internal data class Account(val id: String, val name: String, val email: String)
internal data class Notice(
    val id: String, val title: String, val body: String, val read: Boolean,
    val projectId: String, val taskId: String
)

internal class TaktApi(
    baseUrl: String, tokens: TokenStore, transport: OkHttpClient = OkHttpClient()
) {
    private val base = baseUrl.trimEnd('/').also {
        val url = it.toHttpUrl()
        require(url.isHttps || url.host in listOf("127.0.0.1", "localhost"))
    }
    private val session = SessionVersion(tokens)
    private val lock = Mutex()
    private val client = transport.newBuilder().followRedirects(false)
        .followSslRedirects(false).retryOnConnectionFailure(false)
        .connectTimeout(15, TimeUnit.SECONDS).readTimeout(45, TimeUnit.SECONDS).build()

    // OkHttp can recover a stale connection without replaying a mutation or an OAuth call.
    private val pageClient = client.newBuilder().retryOnConnectionFailure(true).build()

    internal fun realtimeRequest(): Pair<Request, Long>? = session.snapshot()?.let { stamp ->
        val url = base.toHttpUrl().newBuilder().apply {
            query(null)
            fragment(null)
            encodedPath("/ws")
        }.build()
        Request.Builder().url(url).header("Authorization", "Bearer ${stamp.pair.access}").build() to stamp.generation
    }

    internal fun sessionGeneration(): Long? = session.snapshot()?.generation

    internal fun websocketClient(): OkHttpClient = client.newBuilder().readTimeout(0, TimeUnit.MILLISECONDS).build()

    private fun JSONObject.pair() = TokenPair(getString("access_token"), getString("refresh_token"))

    private suspend fun publicOAuth(path: String) = withContext(Dispatchers.IO) {
        execute("GET", "/auth/oauth/" + path, null, null, ::decode)
    }

    suspend fun loginMethods() = LoginMethods.parse(publicOAuth("providers?client=android"))

    suspend fun startOAuth(provider: OAuthProvider) = OAuthAttempt.parse(
        base, provider, publicOAuth(provider.key + "/start?client=native")
    )

    suspend fun finishOAuth(attempt: OAuthAttempt, callback: String) =
        authenticate("/auth/oauth/mobile", attempt.completion(callback))

    suspend fun login(email: String, password: String): String =
        authenticate("/auth/login", JSONObject().put("email", email.trim()).put("password", password))

    private suspend fun authenticate(path: String, body: JSONObject): String = withContext(Dispatchers.IO) {
        lock.withLock {
            val result = raw("POST", path, body)
            val userId = result.getJSONObject("user").getString("id")
            session.replace(result.pair())
            userId
        }
    }

    suspend fun requestCode(action: EmailAction, email: String, name: String, password: String): String =
        withContext(Dispatchers.IO) {
            val body = JSONObject().put("email", email.trim())
            if (action == EmailAction.Register) {
                body.put("name", name.trim()).put("password", password).put("password_confirm", password)
            }
            val receipt = raw("POST", "/auth/" + action.path + "/send-code", body)
            if (!receipt.getBoolean("ok")) throw ApiFailure(400, "Не удалось запросить код")
            receipt.getString("email")
        }

    suspend fun verifyRegistration(email: String, code: String) =
        authenticate("/auth/register/confirm", JSONObject().put("email", email).put("code", code.trim()))

    suspend fun confirmReset(email: String, code: String, password: String) = withContext(Dispatchers.IO) {
        val body = JSONObject().put("email", email).put("code", code.trim())
            .put("new_password", password).put("new_password_confirm", password)
        if (!raw("POST", "/auth/forgot-password/confirm", body).getBoolean("ok")) {
            throw ApiFailure(400, "Не удалось сменить пароль")
        }
    }

    suspend fun account(): Account {
        val user = json("GET", "/auth/me").getJSONObject("user")
        return Account(user.getString("id"), user.getString("name"), user.getString("email"))
    }

    suspend fun restore(): String? = withContext(Dispatchers.IO) {
        if (session.snapshot() == null) return@withContext null
        try { json("GET", "/auth/me").getJSONObject("user").getString("id") }
        catch (e: ApiFailure) { if (e.code == 401) null else throw e }
    }

    suspend fun logout() = withContext(Dispatchers.IO) {
        val old = lock.withLock {
            val pair = session.snapshot()?.pair
            session.replace(null)
            pair
        } ?: return@withContext
        try {
            raw("POST", "/auth/logout", JSONObject().put("refresh_token", old.refresh), old.access)
        } catch (e: CancellationException) { throw e }
        catch (_: IOException) { /* Local credentials already removed. */ }
        catch (_: ApiFailure) { /* The session may have expired. */ }
    }

    suspend fun projects(includeArchived: Boolean = false) = json(
        "GET", "/projects" + if (includeArchived) "?include_archived=true" else ""
    ).getJSONArray("items").let { items ->
        List(items.length()) { parseProject(items.getJSONObject(it)) }
    }

    suspend fun createProject(name: String) = parseProject(
        json("POST", "/projects", JSONObject().put("name", name.trim())).getJSONObject("project")
    )

    suspend fun renameProject(projectId: String, name: String) = parseProject(
        json("PATCH", "/projects/$projectId", JSONObject().put("name", name)).getJSONObject("project")
    )

    suspend fun deleteProject(projectId: String) {
        check(json("DELETE", "/projects/$projectId").optBoolean("ok"))
    }

    suspend fun leaveProject(projectId: String) {
        check(json("POST", "/projects/$projectId/leave").optBoolean("ok"))
    }

    suspend fun columns(projectId: String) =
        json("GET", "/settings/statuses?project_id=$projectId").rows("items")
            .map(::parseColumn).sortedBy { it.position }

    suspend fun saveColumn(projectId: String, previous: NativeColumn?, name: String, color: String, done: Boolean): NativeColumn {
        require(projectId.isNotBlank() && name.trim().isNotEmpty() && name.trim().codePointCount(0, name.trim().length) <= 100)
        require(color.matches(Regex("^#[0-9a-fA-F]{6}$")))
        val body = JSONObject()
        if (previous == null || name.trim() != previous.name) body.put("name", name.trim())
        if (previous == null || !color.equals(previous.color, ignoreCase = true)) body.put("color", color.uppercase())
        if (previous == null || done != previous.done) body.put("is_done", done)
        if (previous == null) {
            body.put("project_id", projectId)
            body.put("position", (columns(projectId).maxOfOrNull { it.position } ?: 0.0) + 1.0)
        } else if (body.length() == 0) return previous
        val path = "/settings/statuses" + (previous?.let { "/${it.id}" } ?: "")
        val response = json(if (previous == null) "POST" else "PATCH", path, body).getJSONObject("status")
        val saved = parseColumn(response)
        check(saved.id.isNotBlank() && (previous == null || saved.id == previous.id))
        check(saved.name == name.trim() && saved.color.equals(color, true) && saved.done == done)
        return saved
    }

    suspend fun deleteColumn(id: String, target: String?): Int {
        require(id.isNotBlank() && (target == null || target != id))
        val path = "/settings/statuses/$id" + (target?.let { "?move_to_status_id=$it" } ?: "")
        val response = json("DELETE", path)
        check(response.optBoolean("ok") && response.optInt("moved", -1) >= 0)
        return response.getInt("moved")
    }

    suspend fun board(projectId: String): BoardWindow = withContext(Dispatchers.IO) {
        try {
            parseBoard(json("GET", "/projects/$projectId/board"), projectId)
        } catch (error: ApiFailure) {
            if (error.code != 404 && error.code != 405) throw error
            // The preceding server release has no board endpoint.
            val project = parseProject(json("GET", "/projects/$projectId").getJSONObject("project"))
            require(project.id == projectId)
            val columns = columns(projectId)
            val pages = columns.associate { it.id to taskPage(projectId, 1, 30, statusId = it.id) }
            BoardWindow(project, columns, pages)
        }
    }

    suspend fun taskPage(
        projectId: String, page: Int, pageSize: Int = 100, statusId: String? = null,
        search: String = "", assignee: String? = null
    ): TaskPage = withContext(Dispatchers.IO) {
        val query = "$base/tasks".toHttpUrl().newBuilder()
            .addQueryParameter("project_id", projectId)
            .addQueryParameter("page", page.toString())
            .addQueryParameter("page_size", pageSize.toString())
        if (statusId != null) query.addQueryParameter("status_id", statusId)
        if (assignee != null) query.addQueryParameter("assignee_id", assignee)
        if (search.isNotBlank()) {
            // The existing search endpoint interprets a SQL LIKE pattern.
            val literal = search.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
            query.addQueryParameter("search", literal)
        }
        val result = parsePage(json("GET", "/tasks?" + query.build().encodedQuery), page)
        require(result.items.all {
            it.projectId == projectId && (statusId == null || it.statusId == statusId) &&
                (assignee == null || assignee in it.assignees)
        })
        result
    }

    suspend fun task(taskId: String) = parseTask(json("GET", "/tasks/$taskId").getJSONObject("task"))

    suspend fun taskActivity(taskId: String) =
        json("GET", "/tasks/$taskId/activity").rows("items").map { it.toTaskActivity() }

    suspend fun deleteTask(taskId: String) {
        if (!json("DELETE", "/tasks/$taskId").optBoolean("ok")) {
            throw ApiFailure(409, "Не удалось подтвердить удаление задачи.")
        }
    }

    suspend fun saveTask(projectId: String, requestId: String, task: NativeTask?, draft: TaskDraft, done: Boolean): NativeTask {
        val body = draft.payload(projectId, requestId, task, done)
        val result = if (task == null) json("POST", "/tasks", body)
            else json("PATCH", "/tasks/${task.id}", body)
        val saved = parseTask(result.getJSONObject("task"))
        if (body.has("result_text") && saved.resultText != draft.result.trim()) {
            throw ApiFailure(409, "Сервер не подтвердил сохранение результата")
        }
        return saved
    }

    suspend fun moveTask(task: NativeTask, statusId: String, position: Double): NativeTask {
        val body = JSONObject().put("expected_updated_at", task.updatedAt)
            .put("status_id", statusId).put("position", position)
        return parseTask(json("POST", "/tasks/${task.id}/move", body).getJSONObject("task"))
    }

    suspend fun checkin(project: String): DailyCheck {
        val result = json("GET", "/rhythm/checkins/current?project_id=$project")
        val item = result.rows("checkins").firstOrNull { it.optJSONObject("project")?.text("id") == project }
        if (item != null) return parseCheck(item)
        val ids = result.optJSONArray("startable_project_ids") ?: JSONArray()
        return DailyCheck("", emptyList(), (0 until ids.length()).any { ids.getString(it) == project })
    }

    suspend fun startCheckin(project: String) =
        parseCheck(json("POST", "/rhythm/checkins/start?project_id=$project").getJSONObject("checkin"))

    suspend fun answer(id: String, replies: Map<String, Reply>): DailyCheck {
        require(replies.isNotEmpty() && replies.size <= 20)
        val answers = JSONArray()
        replies.forEach { (taskId, reply) -> answers.put(reply.json(taskId)) }
        val result = json("POST", "/rhythm/checkins/$id/answer", JSONObject().put("answers", answers))
        return parseCheck(result.getJSONObject("checkin"))
    }

    suspend fun digest(project: String, period: String): Digest {
        require(period in listOf("day", "week", "month"))
        return parseDigest(json("GET", "/projects/$project/digest?period=$period").getJSONObject("digest"))
    }

    suspend fun subscribe(project: String, enabled: Boolean) {
        json("PUT", "/projects/$project/digest-subscription", JSONObject().put("subscribed", enabled))
    }

    suspend fun notices() = json("GET", "/notifications?page_size=50").rows("items").map {
        Notice(it.getString("id"), it.text("title"), it.text("body"), it.getBoolean("is_read"),
            it.text("project_id"), it.text("task_id"))
    }

    suspend fun readNotice(id: String) {
        json("POST", "/notifications/$id/read")
    }

    suspend fun upload(id: String, file: File, name: String, result: Boolean): NativeTask = withContext(Dispatchers.IO) {
        require(file.length() in 1..MAX_FILE)
        val multipart = MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("file", name, file.asRequestBody("application/octet-stream".toMediaType()))
            .build()
        authorized("POST", "/tasks/$id/attachments?is_result=$result", multipart) {
            parseTask(JSONObject(it.string()).getJSONObject("task"))
        }
    }

    suspend fun removeFile(id: String, fileId: String): NativeTask =
        parseTask(json("DELETE", "/tasks/$id/attachments/$fileId").getJSONObject("task"))

    suspend fun download(id: String, file: Attachment?, result: Boolean, output: () -> OutputStream): Long =
        withContext(Dispatchers.IO) {
            val basePath = "/tasks/$id/attachments"
            val path = if (file == null) "$basePath.zip?is_result=$result" else "$basePath/${file.id}/download"
            authorized("GET", path, null) { data ->
                output().use { out -> data.byteStream().use { it.copyTo(out, 65536) } }
            }
        }

    private suspend fun json(method: String, path: String, body: JSONObject? = null): JSONObject =
        withContext(Dispatchers.IO) { authorized(method, path, body.jsonBody(method)) { decode(it) } }

    private fun JSONObject?.jsonBody(method: String) =
        if (method == "GET") null else (this ?: JSONObject()).toString()
            .toRequestBody("application/json".toMediaType())

    private fun decode(body: ResponseBody): JSONObject = body.string().let {
        if (it.isBlank()) JSONObject() else JSONObject(it)
    }

    private fun raw(method: String, path: String, body: JSONObject, access: String? = null) =
        execute(method, path, body.jsonBody(method), access) { decode(it) }

    private suspend fun <T> authorized(
        method: String, path: String, body: RequestBody?, read: (ResponseBody) -> T
    ): T {
        val first = session.snapshot() ?: throw ApiFailure(401, "Войдите в аккаунт")
        fun call(stamp: SessionStamp): T = execute(method, path, body, stamp.pair.access) {
            session.current(stamp)
            read(it).also { session.current(stamp) }
        }
        try { return call(first) } catch (e: ApiFailure) { if (e.code != 401) throw e }
        val next = lock.withLock {
            val current = session.current(first)
            if (current != first) return@withLock current
            try {
                val response = raw("POST", "/auth/refresh", JSONObject().put("refresh_token", first.pair.refresh))
                session.rotate(first, response.pair())
            } catch (e: ApiFailure) {
                if (e.code == 401) session.forget(first)
                throw e
            }
        }
        try { return call(next) } catch (e: ApiFailure) {
            if (e.code == 401) session.forget(next)
            throw e
        }
    }

    private fun <T> execute(
        method: String, path: String, body: RequestBody?, access: String?, read: (ResponseBody) -> T
    ): T {
        val request = Request.Builder().url("$base/api/v1$path")
            .header("Accept", "application/json").header("X-Client-Platform", "android")
            .apply { if (access != null) header("Authorization", "Bearer $access") }
            .method(method, body).build()
        val pageRead = ru.gadzhilaev.takt.nativeandroid.feature.board.data.replayableBoardRead(
            method, path, access != null
        )
        val call = (if (pageRead) pageClient else client).newCall(request)
        if (path == "/auth/logout") call.timeout().timeout(5, TimeUnit.SECONDS)
        return call.execute().use { response ->
            if (!response.isSuccessful) {
                val error = runCatching { JSONObject(response.peekBody(8192).string()).opt("detail") }.getOrNull()
                val reason = when (error) {
                    is JSONObject -> error.optJSONObject("error")?.text("message")
                    is String -> error
                    else -> null
                }
                throw ApiFailure(response.code, reason?.takeIf { it.isNotBlank() } ?: when (response.code) {
                    401 -> "Сессия истекла. Войдите снова"
                    403 -> "Недостаточно прав для этого действия"
                    422 -> "Проверьте заполненные поля"
                    else -> "Не удалось выполнить запрос. Попробуйте ещё раз"
                })
            }
            read(response.body ?: throw IOException("Пустой ответ сервера"))
        }
    }

    companion object { const val MAX_FILE = 20L * 1024 * 1024 }
}
