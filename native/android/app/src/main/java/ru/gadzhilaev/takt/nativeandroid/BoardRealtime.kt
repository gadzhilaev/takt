package ru.gadzhilaev.takt.nativeandroid

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONObject
import java.util.concurrent.TimeUnit

internal fun boardEventMatches(raw: String, projectId: String): Boolean = runCatching {
    val message = JSONObject(raw)
    val event = message.optString("event")
    if (!(event.startsWith("task.") || event.startsWith("column."))) return false
    val data = message.optJSONObject("data") ?: return false
    val ids = listOfNotNull(
        data.optString("project_id").takeIf { it.isNotBlank() },
        data.optJSONObject("task")?.optString("project_id")?.takeIf { it.isNotBlank() }
    )
    ids.isNotEmpty() && ids.all { it == projectId }
}.getOrDefault(false)

internal fun deletedCard(raw: String, projectId: String): String? {
    if (!boardEventMatches(raw, projectId)) return null
    val message = JSONObject(raw)
    if (message.optString("event") != "task.deleted") return null
    return (message.optJSONObject("data")?.opt("task_id") as? String)?.takeIf { it.isNotBlank() }
}

internal fun realtimeReconnectDelay(attempt: Long): Long =
    (1_000L shl attempt.coerceIn(0, 5).toInt()).coerceAtMost(30_000L)

internal fun realtimeMayConnect(stopped: Boolean, currentProject: String?, requestedProject: String) =
    !stopped && currentProject == requestedProject

internal fun realtimeMayDeliver(stopped: Boolean, currentProject: String?, socketIsCurrent: Boolean) =
    !stopped && currentProject != null && socketIsCurrent

internal fun realtimeMayScheduleReconnect(
    stopped: Boolean, currentProject: String?, requestedProject: String, socketIsCurrent: Boolean, retryActive: Boolean
) = !stopped && currentProject == requestedProject && socketIsCurrent && !retryActive

/** A single project-scoped connection. It never sends project or task data to the server. */
internal class BoardRealtime(
    private val api: TaktApi,
    private val onEvent: (String) -> Unit,
    private val onOpened: () -> Unit = {},
    private val onReconnected: () -> Unit = {},
    private val client: OkHttpClient = api.websocketClient(),
    private val reconnectDelay: suspend (Long) -> Unit = { delay(it) },
    private val onDeleted: (String, String) -> Unit = { _, _ -> }
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()
    private var projectId: String? = null
    private var socket: WebSocket? = null
    private var reconnect: Job? = null
    private var attempt = 0L
    private var stopped = true
    private var connectedOnce = false
    private var socketEpoch = 0L

    fun start(project: String) = synchronized(lock) {
        if (!stopped && projectId == project) return
        closeLocked()
        stopped = false
        projectId = project
        attempt = 0
        connectedOnce = false
        connectLocked()
    }

    fun stop() = synchronized(lock) { closeLocked() }

    private fun closeLocked() {
        stopped = true
        projectId = null
        socketEpoch++
        reconnect?.cancel()
        reconnect = null
        socket?.close(1000, "board closed")
        socket = null
        attempt = 0
        connectedOnce = false
    }

    private fun connectLocked() {
        val project = projectId ?: return
        val auth = api.realtimeRequest() ?: return
        val generation = auth.second
        val request: Request = auth.first
        val epoch = ++socketEpoch
        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                var reconnected = false
                synchronized(lock) {
                    if (!realtimeMayConnect(stopped, projectId, project) ||
                        socketEpoch != epoch || api.sessionGeneration() != generation
                    ) {
                        webSocket.close(1000, "session changed")
                    } else {
                        reconnected = connectedOnce
                        connectedOnce = true
                        socket = webSocket
                        attempt = 0
                    }
                }
                if (isCurrent(webSocket, project, epoch)) {
                    onOpened()
                    if (reconnected) onReconnected()
                }
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                val current = synchronized(lock) {
                    realtimeMayDeliver(stopped, projectId, socketEpoch == epoch && socket === webSocket) &&
                        api.sessionGeneration() == generation
                }
                if (current && boardEventMatches(text, project)) {
                    if ("task.deleted" in text) deletedCard(text, project)?.let { onDeleted(project, it) }
                    onEvent(project)
                }
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) = Unit
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                if (isCurrent(webSocket, project, epoch)) webSocket.close(code, reason)
            }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = schedule(project, webSocket, epoch)
            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = schedule(project, webSocket, epoch)
        }
        val next = client.newWebSocket(request, listener)
        if (socketEpoch == epoch && socket == null) socket = next
    }

    private fun isCurrent(webSocket: WebSocket, project: String, epoch: Long) = synchronized(lock) {
        realtimeMayDeliver(stopped, projectId, socket === webSocket && socketEpoch == epoch) && projectId == project
    }

    private fun schedule(project: String, from: WebSocket, epoch: Long) = synchronized(lock) {
        val current = socket === from && socketEpoch == epoch
        if (!realtimeMayScheduleReconnect(stopped, projectId, project, current, reconnect?.isActive == true)) return
        socket = null
        val wait = realtimeReconnectDelay(attempt)
        attempt++
        reconnect = scope.launch {
            reconnectDelay(wait)
            synchronized(lock) {
                if (realtimeMayConnect(stopped, projectId, project)) {
                    reconnect = null
                    connectLocked()
                }
            }
        }
    }
}
