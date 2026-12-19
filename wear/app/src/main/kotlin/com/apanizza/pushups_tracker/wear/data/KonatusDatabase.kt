package com.apanizza.pushups_tracker.wear.data

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Upsert

/** Slot 0 = current workout, slot 1 = workout deferred while a session was active. */
@Entity(tableName = "workout")
data class WorkoutEntity(
    @PrimaryKey val slot: Int,
    val rev: Long,
    val payloadJson: String,
    val receivedAt: Long,
    val completedSessionId: String?,
)

@Entity(tableName = "active_session")
data class ActiveSessionEntity(
    @PrimaryKey val id: Int = 0,
    val stateJson: String,
    val updatedAt: Long,
)

@Entity(tableName = "result_outbox")
data class OutboxEntity(
    @PrimaryKey val sessionId: String,
    val workoutId: String,
    val workoutRev: Long,
    val payloadJson: String,
    /** pending | sent | received | applied | duplicate | recorded_only | rejected */
    val state: String,
    val attempts: Int,
    val createdAt: Long,
    val updatedAt: Long,
    val lastError: String?,
)

@Dao
interface WatchDao {
    @Query("SELECT * FROM workout")
    suspend fun workouts(): List<WorkoutEntity>

    @Upsert
    suspend fun upsertWorkout(entity: WorkoutEntity)

    @Query("DELETE FROM workout WHERE slot = :slot")
    suspend fun deleteWorkout(slot: Int)

    @Query("SELECT * FROM active_session WHERE id = 0")
    suspend fun activeSession(): ActiveSessionEntity?

    @Upsert
    suspend fun upsertActiveSession(entity: ActiveSessionEntity)

    @Query("DELETE FROM active_session")
    suspend fun clearActiveSession()

    @Query("SELECT * FROM result_outbox ORDER BY createdAt")
    suspend fun outbox(): List<OutboxEntity>

    @Upsert
    suspend fun upsertOutbox(entity: OutboxEntity)

    @Query("DELETE FROM result_outbox WHERE sessionId = :sessionId")
    suspend fun deleteOutbox(sessionId: String)
}

@Database(
    entities = [WorkoutEntity::class, ActiveSessionEntity::class, OutboxEntity::class],
    version = 1,
    exportSchema = false,
)
abstract class KonatusDatabase : RoomDatabase() {
    abstract fun dao(): WatchDao

    companion object {
        fun build(context: Context): KonatusDatabase =
            Room.databaseBuilder(context, KonatusDatabase::class.java, "konatus_watch.db")
                // WAL is Room's default; every write below runs inside a transaction.
                .build()
    }
}
