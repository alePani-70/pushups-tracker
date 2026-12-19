package com.apanizza.pushups_tracker.wear.core.sync

import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import kotlinx.serialization.Serializable

/** A workout copied from the phone, as stored on the watch. */
@Serializable
data class StoredWorkout(
    val payload: WorkoutPayload,
    val receivedAt: Long,
    /** Set when this workout was finished on the watch; START is no longer offered. */
    val completedSessionId: String? = null,
) {
    val rev: Long get() = payload.rev
}

/**
 * Everything the watch persists (spec §6.1 / plan F2.5), small enough to read and write
 * as one transaction:
 * - [current]: the one workout (Ready, or completed and waiting for the next);
 * - [deferred]: a newer workout that arrived during an active session (applied when it ends);
 * - [active]: the running/paused session for kill/reboot recovery;
 * - [outbox]: finished results kept until the phone acks them.
 */
@Serializable
data class WatchSnapshot(
    val current: StoredWorkout? = null,
    val deferred: StoredWorkout? = null,
    val active: WorkoutSession? = null,
    val outbox: List<OutboxEntry> = emptyList(),
) {
    val latestKnownRev: Long get() = maxOf(current?.rev ?: 0L, deferred?.rev ?: 0L)

    fun outboxFor(sessionId: String?): OutboxEntry? = outbox.firstOrNull { it.sessionId == sessionId }

    companion object {
        val EMPTY = WatchSnapshot()
    }
}
