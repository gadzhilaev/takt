package ru.gadzhilaev.takt.nativeandroid.core.db

import androidx.room.withTransaction

/** Generation comes from the auth/session owner; it changes on logout or account replacement. */
internal data class CacheSession(val userId: String, val generation: Long) {
    init { require(userId.isNotBlank() && generation >= 0) }
}

/** A board response may be stored only if it belongs to the access epoch that started its request. */
internal class BoardTicket(
    val session: CacheSession,
    val projectId: String,
    val accessEpoch: Long
)

internal data class CachedJson(val value: String, val timestampMs: Long)

/** Stores opaque server JSON only. Authentication tokens belong in SecureTokens, never here. */
internal class OfflineCache(private val database: TaktCacheDatabase) {
    private val dao = database.cacheDao()

    suspend fun activate(session: CacheSession) = database.withTransaction {
        val active = dao.session()
        if (active == null || active.userId != session.userId || active.generation != session.generation) {
            dao.clearSnapshots()
            dao.clearAccess()
            dao.clearSession()
            dao.putSession(SessionRow(userId = session.userId, generation = session.generation))
        }
    }

    suspend fun saveProjects(session: CacheSession, json: String, atMs: Long): Boolean =
        save(session, "projects", "all", json, atMs)

    suspend fun saveMyTasks(session: CacheSession, json: String, atMs: Long): Boolean =
        save(session, "my_tasks", "all", json, atMs)

    suspend fun saveNotifications(session: CacheSession, json: String, atMs: Long): Boolean =
        save(session, "notifications", "all", json, atMs)

    suspend fun projects(session: CacheSession) = read(session, "projects", "all")
    suspend fun myTasks(session: CacheSession) = read(session, "my_tasks", "all")
    suspend fun notifications(session: CacheSession) = read(session, "notifications", "all")
    suspend fun board(session: CacheSession, projectId: String): CachedJson? = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction null
        val access = dao.access(session.userId, session.generation, projectId)
        if (access?.revoked == true) return@withTransaction null
        dao.snapshot(session.userId, session.generation, "board", projectId)?.cached()
    }

    suspend fun beginBoardRequest(session: CacheSession, projectId: String): BoardTicket? = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction null
        val access = dao.access(session.userId, session.generation, projectId)
        if (access?.revoked == true) return@withTransaction null
        BoardTicket(session, projectId, access?.epoch ?: 0L)
    }

    suspend fun saveBoard(ticket: BoardTicket, json: String, atMs: Long): Boolean = database.withTransaction {
        if (!isCurrent(ticket.session)) return@withTransaction false
        val access = dao.access(ticket.session.userId, ticket.session.generation, ticket.projectId)
        if (access?.revoked == true || (access?.epoch ?: 0L) != ticket.accessEpoch) return@withTransaction false
        dao.putSnapshot(SnapshotRow(ticket.session.userId, ticket.session.generation,
            "board", ticket.projectId, json, atMs))
        true
    }

    /** Called only after the server confirms current membership. Old in-flight board replies stay invalid. */
    suspend fun grantProjectAccess(session: CacheSession, projectId: String): Boolean = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction false
        val old = dao.access(session.userId, session.generation, projectId)
        dao.putAccess(ProjectAccessRow(session.userId, session.generation, projectId,
            (old?.epoch ?: 0L) + if (old?.revoked == true) 1L else 0L, false))
        true
    }

    /** Revocation deletes stored data and invalidates every request ticket issued before this call. */
    suspend fun revokeProjectAccess(session: CacheSession, projectId: String): Boolean = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction false
        val old = dao.access(session.userId, session.generation, projectId)
        dao.clearBoard(session.userId, session.generation, projectId)
        dao.putAccess(ProjectAccessRow(session.userId, session.generation, projectId,
            (old?.epoch ?: 0L) + 1L, true))
        val active = dao.session()
        if (active?.lastProjectId == projectId) dao.putSession(active.copy(lastProjectId = null))
        true
    }

    suspend fun setLastProject(session: CacheSession, projectId: String?): Boolean = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction false
        if (projectId != null && dao.access(session.userId, session.generation, projectId)?.revoked == true) {
            return@withTransaction false
        }
        dao.session()?.let { dao.putSession(it.copy(lastProjectId = projectId)) }
        true
    }

    suspend fun lastProject(session: CacheSession): String? = database.withTransaction {
        if (isCurrent(session)) dao.session()?.lastProjectId else null
    }

    suspend fun logout(session: CacheSession): Boolean = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction false
        dao.clearSnapshots()
        dao.clearAccess()
        dao.clearSession()
        true
    }

    private suspend fun save(session: CacheSession, kind: String, key: String, json: String, atMs: Long) =
        database.withTransaction {
            if (!isCurrent(session)) return@withTransaction false
            dao.putSnapshot(SnapshotRow(session.userId, session.generation, kind, key, json, atMs))
            true
        }

    private suspend fun read(session: CacheSession, kind: String, key: String): CachedJson? = database.withTransaction {
        if (!isCurrent(session)) return@withTransaction null
        dao.snapshot(session.userId, session.generation, kind, key)?.cached()
    }

    private suspend fun isCurrent(session: CacheSession) = dao.session()?.let {
        it.userId == session.userId && it.generation == session.generation
    } == true

    private fun SnapshotRow.cached() = CachedJson(json, savedAtMs)
}
