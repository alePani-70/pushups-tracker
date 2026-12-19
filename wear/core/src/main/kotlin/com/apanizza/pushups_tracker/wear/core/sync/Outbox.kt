package com.apanizza.pushups_tracker.wear.core.sync

import kotlinx.serialization.Serializable

/**
 * Delivery state of one finished result. Spec §3.6/§5: the watch keeps the result
 * until the phone confirms it (`applied`/`duplicate`/`rejected`/`recorded_only`).
 */
@Serializable
enum class OutboxState(val rank: Int, val terminal: Boolean) {
    /** Saved locally, not yet handed to the Data Layer. */
    PENDING(0, false),
    /** Put as a DataItem; the Data Layer delivers it whenever the phone is reachable. */
    SENT(1, false),
    /** Phone inbox has it (ack `received`). */
    RECEIVED(2, false),
    APPLIED(3, true),
    DUPLICATE(3, true),
    RECORDED_ONLY(3, true),
    REJECTED(3, true);

    companion object {
        /** Maps an ack outcome string; unknown outcomes return null and are ignored. */
        fun fromAckOutcome(outcome: String): OutboxState? = when (outcome.lowercase()) {
            "received" -> RECEIVED
            "applied" -> APPLIED
            "duplicate" -> DUPLICATE
            "recorded_only" -> RECORDED_ONLY
            "rejected" -> REJECTED
            else -> null
        }
    }
}

@Serializable
data class OutboxEntry(
    val sessionId: String,
    val workoutId: String,
    val workoutRev: Long,
    /** The SessionResult JSON exactly as sent. */
    val resultJson: String,
    val state: OutboxState = OutboxState.PENDING,
    val attempts: Int = 0,
    val createdAt: Long,
    val updatedAt: Long,
    val lastError: String? = null,
)

/** Pure transitions of an [OutboxEntry]. States never move backwards. */
object OutboxMachine {
    fun create(sessionId: String, workoutId: String, workoutRev: Long, resultJson: String, now: Long) =
        OutboxEntry(sessionId, workoutId, workoutRev, resultJson, OutboxState.PENDING, 0, now, now)

    /** The entry must be (re)put on the Data Layer. */
    fun needsSend(e: OutboxEntry): Boolean = e.state == OutboxState.PENDING || e.state == OutboxState.SENT

    fun onSendAttempt(e: OutboxEntry, success: Boolean, now: Long, error: String? = null): OutboxEntry {
        if (e.state.terminal || e.state == OutboxState.RECEIVED) return e
        return e.copy(
            state = if (success) OutboxState.SENT else e.state,
            attempts = e.attempts + 1,
            updatedAt = now,
            lastError = if (success) null else (error ?: "send failed"),
        )
    }

    /** Applies an ack; ignores regressions (e.g. a late `received` after `applied`). */
    fun onAck(e: OutboxEntry, outcome: String, now: Long): OutboxEntry {
        val next = OutboxState.fromAckOutcome(outcome) ?: return e
        if (e.state.terminal) return e
        if (next.rank < e.state.rank) return e
        if (next == e.state) return e
        return e.copy(state = next, updatedAt = now, lastError = null)
    }
}
