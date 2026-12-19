package com.apanizza.pushups_tracker.wear.data

import androidx.room.withTransaction
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import com.apanizza.pushups_tracker.wear.core.sync.OutboxEntry
import com.apanizza.pushups_tracker.wear.core.sync.OutboxState
import com.apanizza.pushups_tracker.wear.core.sync.StoredWorkout
import com.apanizza.pushups_tracker.wear.core.sync.WatchSnapshot
import com.apanizza.pushups_tracker.wear.core.sync.WatchStore

/**
 * Room-backed [WatchStore]. Each `update` reads the three tables, applies the pure
 * transform and writes only the differences, all inside one SQLite transaction, so the
 * finish step (result -> outbox, active session cleared, workout marked done) is atomic.
 */
class RoomWatchStore(
    private val db: KonatusDatabase,
    private val log: (String) -> Unit = {},
) : WatchStore {
    private val dao = db.dao()

    override suspend fun read(): WatchSnapshot = db.withTransaction { readInternal() }

    override suspend fun update(transform: (WatchSnapshot) -> WatchSnapshot): WatchSnapshot = db.withTransaction {
        val old = readInternal()
        val new = transform(old)
        if (new != old) write(old, new)
        new
    }

    private suspend fun readInternal(): WatchSnapshot {
        val workouts = dao.workouts().associateBy { it.slot }
        val active = dao.activeSession()?.let { row ->
            runCatching { KonatusJson.decodeFromString(WorkoutSession.serializer(), row.stateJson) }
                .onFailure { log("dropping unreadable active session: $it") }
                .getOrNull()
        }
        val outbox = dao.outbox().mapNotNull { row ->
            val state = runCatching { OutboxState.valueOf(row.state.uppercase()) }.getOrNull() ?: return@mapNotNull null
            OutboxEntry(
                sessionId = row.sessionId,
                workoutId = row.workoutId,
                workoutRev = row.workoutRev,
                resultJson = row.payloadJson,
                state = state,
                attempts = row.attempts,
                createdAt = row.createdAt,
                updatedAt = row.updatedAt,
                lastError = row.lastError,
            )
        }
        return WatchSnapshot(
            current = workouts[SLOT_CURRENT]?.let(::toStored),
            deferred = workouts[SLOT_DEFERRED]?.let(::toStored),
            active = active,
            outbox = outbox,
        )
    }

    private fun toStored(row: WorkoutEntity): StoredWorkout? =
        runCatching { KonatusJson.decodeFromString(WorkoutPayload.serializer(), row.payloadJson) }
            .onFailure { log("dropping unreadable workout slot ${row.slot}: $it") }
            .getOrNull()
            ?.let { StoredWorkout(it, row.receivedAt, row.completedSessionId) }

    private suspend fun write(old: WatchSnapshot, new: WatchSnapshot) {
        writeWorkout(SLOT_CURRENT, old.current, new.current)
        writeWorkout(SLOT_DEFERRED, old.deferred, new.deferred)
        if (old.active != new.active) {
            val a = new.active
            if (a == null) dao.clearActiveSession()
            else dao.upsertActiveSession(
                ActiveSessionEntity(stateJson = KonatusJson.encodeToString(WorkoutSession.serializer(), a), updatedAt = System.currentTimeMillis()),
            )
        }
        val newIds = new.outbox.map { it.sessionId }.toSet()
        old.outbox.filter { it.sessionId !in newIds }.forEach { dao.deleteOutbox(it.sessionId) }
        val oldById = old.outbox.associateBy { it.sessionId }
        new.outbox.filter { oldById[it.sessionId] != it }.forEach { e ->
            dao.upsertOutbox(
                OutboxEntity(
                    sessionId = e.sessionId,
                    workoutId = e.workoutId,
                    workoutRev = e.workoutRev,
                    payloadJson = e.resultJson,
                    state = e.state.name.lowercase(),
                    attempts = e.attempts,
                    createdAt = e.createdAt,
                    updatedAt = e.updatedAt,
                    lastError = e.lastError,
                ),
            )
        }
    }

    private suspend fun writeWorkout(slot: Int, old: StoredWorkout?, new: StoredWorkout?) {
        if (old == new) return
        if (new == null) dao.deleteWorkout(slot)
        else dao.upsertWorkout(
            WorkoutEntity(
                slot = slot,
                rev = new.rev,
                payloadJson = KonatusJson.encodeToString(WorkoutPayload.serializer(), new.payload),
                receivedAt = new.receivedAt,
                completedSessionId = new.completedSessionId,
            ),
        )
    }

    companion object {
        const val SLOT_CURRENT = 0
        const val SLOT_DEFERRED = 1
    }
}
