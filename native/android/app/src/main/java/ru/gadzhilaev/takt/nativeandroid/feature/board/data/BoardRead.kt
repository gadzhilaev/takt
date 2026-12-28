package ru.gadzhilaev.takt.nativeandroid.feature.board.data

/** Only a read of a task page can be replayed if a pooled socket has expired. */
internal fun replayableBoardRead(method: String, path: String, authenticated: Boolean): Boolean =
    authenticated && method == "GET" && (path == "/tasks" || path.startsWith("/tasks?"))
