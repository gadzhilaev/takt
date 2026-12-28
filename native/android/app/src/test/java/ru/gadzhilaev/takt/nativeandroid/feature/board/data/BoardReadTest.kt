package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import org.junit.Test

class BoardReadTest {
    @Test fun neverReplaysWritesOrSignIn() {
        check(replayableBoardRead("GET", "/tasks?project_id=p&search=q", true))
        check(replayableBoardRead("GET", "/tasks", true))
        check(!replayableBoardRead("GET", "/tasks", false))
        check(!replayableBoardRead("GET", "/auth/oauth/login", true))
        check(!replayableBoardRead("GET", "/tasks/t/attachments", true))
        for (verb in listOf("POST", "DELETE", "PATCH", "PUT")) {
            check(!replayableBoardRead(verb, "/tasks?project_id=p", true))
        }
    }
}
