package ru.gadzhilaev.takt.nativeandroid

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BoardRealtimeTest {
    @Test fun realtimeRequestUsesHttpTransportUrl() {
        val store = MemoryStore().apply { save(TokenPair("access", "refresh")) }
        val api = TaktApi("https://example.test/api?old=1#fragment", store)
        val request = requireNotNull(api.realtimeRequest()).first
        assertEquals("https", request.url.scheme)
        assertEquals("/ws", request.url.encodedPath)
        assertEquals(null, request.url.query)
        assertEquals(null, request.url.fragment)
    }

    @Test fun deletionTargetsOnlyAuthenticatedBoardAndValidTask() {
        val raw = """{"event":"task.deleted","data":{"project_id":"p","task_id":"t"}}"""
        check(deletedCard(raw, "p") == "t")
        check(deletedCard(raw, "other") == null)
        check(deletedCard(raw.replace("deleted","updated"), "p") == null)
        check(deletedCard(raw.replace("\"t\"", "null"), "p") == null)
        check(deletedCard("{", "p") == null)
    }

    @Test fun acceptsOnlyTaskAndColumnEventsForExactProject() {
        assertTrue(boardEventMatches("""{"event":"task.updated","data":{"task":{"project_id":"p1"}}}""", "p1"))
        assertTrue(boardEventMatches("""{"event":"task.columns_changed","data":{"project_id":"p1"}}""", "p1"))
        assertTrue(boardEventMatches("""{"event":"column.updated","data":{"project_id":"p1"}}""", "p1"))
        assertFalse(boardEventMatches("""{"event":"task.updated","data":{"project_id":"p1","task":{"project_id":"p2"}}}""", "p1"))
        assertFalse(boardEventMatches("""{"event":"task.updated","data":{"task":{"project_id":"p2"}}}""", "p1"))
        assertFalse(boardEventMatches("""{"event":"task.updated","data":{"task":{"id":"t1"}}}""", "p1"))
        assertFalse(boardEventMatches("""{"event":"notice.created","data":{"project_id":"p1"}}""", "p1"))
        assertFalse(boardEventMatches("not json", "p1"))
    }

    @Test fun reconnectBackoffCapsAndConnectionStopsForOldProject() {
        assertEquals(1_000L, realtimeReconnectDelay(0))
        assertEquals(2_000L, realtimeReconnectDelay(1))
        assertEquals(30_000L, realtimeReconnectDelay(20))
        assertTrue(realtimeMayConnect(false, "p1", "p1"))
        assertFalse(realtimeMayConnect(true, "p1", "p1"))
        assertFalse(realtimeMayConnect(false, "p2", "p1"))
        assertFalse(realtimeMayConnect(false, null, "p1"))
        assertTrue(realtimeMayDeliver(false, "p1", true))
        assertFalse(realtimeMayDeliver(false, "p1", false))
        assertFalse(realtimeMayDeliver(true, "p1", true))
        assertTrue(realtimeMayScheduleReconnect(false, "p1", "p1", true, false))
        assertFalse(realtimeMayScheduleReconnect(false, "p1", "p1", false, false))
        assertFalse(realtimeMayScheduleReconnect(false, "p1", "p1", true, true))
    }
}
