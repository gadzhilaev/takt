package ru.gadzhilaev.takt.nativeandroid.core.db

import androidx.test.core.app.ApplicationProvider
import android.content.Context
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class OfflineCacheTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private lateinit var db: TaktCacheDatabase
    private lateinit var cache: OfflineCache
    private val alice = CacheSession("alice", 4)

    @Before fun open() {
        db = TaktCacheDatabase.open(context, "cache-test.db")
        cache = OfflineCache(db)
    }

    @After fun close() {
        db.close()
        context.deleteDatabase("cache-test.db")
    }

    @Test fun snapshotsAndLastProjectSurviveDatabaseReopen() = runBlocking {
        cache.activate(alice)
        assertTrue(cache.saveProjects(alice, "[{\"id\":\"p1\"}]", 123L))
        val ticket = cache.beginBoardRequest(alice, "p1")!!
        assertTrue(cache.saveBoard(ticket, "{\"tasks\":[]}", 456L))
        assertTrue(cache.setLastProject(alice, "p1"))
        db.close()
        db = TaktCacheDatabase.open(context, "cache-test.db")
        cache = OfflineCache(db)

        assertEquals(CachedJson("[{\"id\":\"p1\"}]", 123L), cache.projects(alice))
        assertEquals(CachedJson("{\"tasks\":[]}", 456L), cache.board(alice, "p1"))
        assertEquals("p1", cache.lastProject(alice))
    }

    @Test fun accountReplacementIsIsolatedAndOldResponsesAreRejected() = runBlocking {
        cache.activate(alice)
        assertTrue(cache.saveProjects(alice, "alice", 1L))
        val oldBoard = cache.beginBoardRequest(alice, "p1")!!
        val bob = CacheSession("bob", 1)
        cache.activate(bob)
        assertFalse(cache.saveBoard(oldBoard, "late", 2L))
        assertFalse(cache.saveProjects(alice, "late", 2L))
        assertNull(cache.projects(alice))
        assertTrue(cache.saveProjects(bob, "bob", 3L))
        assertEquals(CachedJson("bob", 3L), cache.projects(bob))
    }

    @Test fun revocationDeletesBoardAndInvalidatesInflightReply() = runBlocking {
        cache.activate(alice)
        val first = cache.beginBoardRequest(alice, "p1")!!
        assertTrue(cache.saveBoard(first, "cached", 1L))
        assertTrue(cache.setLastProject(alice, "p1"))
        val inFlight = cache.beginBoardRequest(alice, "p1")!!
        assertTrue(cache.revokeProjectAccess(alice, "p1"))

        assertNull(cache.board(alice, "p1"))
        assertNull(cache.lastProject(alice))
        assertNull(cache.beginBoardRequest(alice, "p1"))
        assertFalse(cache.saveBoard(inFlight, "late", 2L))
        assertTrue(cache.grantProjectAccess(alice, "p1"))
        assertNull(cache.board(alice, "p1"))
    }

    @Test fun logoutErasesEverySnapshot() = runBlocking {
        cache.activate(alice)
        cache.saveProjects(alice, "projects", 1L)
        cache.saveMyTasks(alice, "tasks", 2L)
        cache.saveNotifications(alice, "notifications", 3L)
        assertTrue(cache.logout(alice))
        assertNull(cache.projects(alice))
        assertNull(cache.myTasks(alice))
        assertNull(cache.notifications(alice))
        assertFalse(cache.saveProjects(alice, "after logout", 4L))
    }
}
