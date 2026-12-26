package ru.gadzhilaev.takt.nativeandroid

import org.junit.Assert.*
import org.junit.Test

internal class MemoryStore(var current: TokenPair? = null) : TokenStore {
    override fun read() = current
    override fun save(pair: TokenPair) { current = pair }
    override fun clear() { current = null }
}

class SessionVersionTest {
    @Test fun expiredResponseCannotReplaceNewSession() {
        val auth = SessionVersion(MemoryStore())
        auth.replace(TokenPair("a1", "r1"))
        val before = auth.snapshot()!!
        auth.replace(null)
        auth.replace(TokenPair("a2", "r2"))
        assertThrows(SessionChanged::class.java) { auth.rotate(before, TokenPair("late", "late")) }
        auth.forget(before)
        assertEquals("a2", auth.snapshot()?.pair?.access)
    }

    @Test fun parallel401sUseFirstRefresh() {
        val auth = SessionVersion(MemoryStore(TokenPair("a1", "r1")))
        val before = auth.snapshot()!!
        val saved = auth.rotate(before, TokenPair("a2", "r2"))
        assertEquals(saved, auth.rotate(before, TokenPair("late", "late")))
    }
}
