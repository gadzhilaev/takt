package ru.gadzhilaev.takt.nativeandroid.core.db

import android.content.Context
import androidx.room.Database
import androidx.room.Dao
import androidx.room.Entity
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Upsert

@Entity(tableName = "snapshots", primaryKeys = ["userId", "generation", "kind", "itemKey"])
internal data class SnapshotRow(
    val userId: String,
    val generation: Long,
    val kind: String,
    val itemKey: String,
    val json: String,
    val savedAtMs: Long
)

@Entity(tableName = "cache_session")
internal data class SessionRow(
    @PrimaryKey val singleton: Int = 1,
    val userId: String,
    val generation: Long,
    val lastProjectId: String? = null
)

@Entity(tableName = "project_access", primaryKeys = ["userId", "generation", "projectId"])
internal data class ProjectAccessRow(
    val userId: String,
    val generation: Long,
    val projectId: String,
    val epoch: Long,
    val revoked: Boolean
)

@Dao
internal interface TaktCacheDao {
    @Query("SELECT * FROM cache_session WHERE singleton = 1") suspend fun session(): SessionRow?
    @Upsert suspend fun putSession(row: SessionRow)
    @Query("DELETE FROM cache_session") suspend fun clearSession()
    @Upsert suspend fun putSnapshot(row: SnapshotRow)
    @Query("SELECT * FROM snapshots WHERE userId = :user AND generation = :generation AND kind = :kind AND itemKey = :key")
    suspend fun snapshot(user: String, generation: Long, kind: String, key: String): SnapshotRow?
    @Query("DELETE FROM snapshots") suspend fun clearSnapshots()
    @Query("DELETE FROM snapshots WHERE userId = :user AND generation = :generation AND kind = 'board' AND itemKey = :project")
    suspend fun clearBoard(user: String, generation: Long, project: String)
    @Query("DELETE FROM project_access") suspend fun clearAccess()
    @Query("SELECT * FROM project_access WHERE userId = :user AND generation = :generation AND projectId = :project")
    suspend fun access(user: String, generation: Long, project: String): ProjectAccessRow?
    @Upsert suspend fun putAccess(row: ProjectAccessRow)
}

@Database(entities = [SnapshotRow::class, SessionRow::class, ProjectAccessRow::class], version = 1, exportSchema = false)
internal abstract class TaktCacheDatabase : RoomDatabase() {
    abstract fun cacheDao(): TaktCacheDao

    companion object {
        fun open(context: Context, name: String = "takt-cache.db"): TaktCacheDatabase =
            Room.databaseBuilder(context.applicationContext, TaktCacheDatabase::class.java, name).build()
    }
}
