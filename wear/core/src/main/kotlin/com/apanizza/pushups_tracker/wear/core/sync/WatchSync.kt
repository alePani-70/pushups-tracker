package com.apanizza.pushups_tracker.wear.core.sync

import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession

/** Outcome of an incoming `/konatus/v1/workout`. */
sealed interface WorkoutDecision {
    /** Stored as the current workout. */
    data object Accepted : WorkoutDecision
    /** A session is active: kept aside and applied when the session ends. */
    data object Deferred : WorkoutDecision
    /** rev <= the stored rev. */
    data object IgnoredStale : WorkoutDecision
    data class Rejected(val errors: List<String>) : WorkoutDecision
}

data class AckOutcome(
    val snapshot: WatchSnapshot,
    /** Result DataItems that can be deleted from the Data Layer (terminal acks). */
    val deleteResultItems: List<String>,
)

/** Pure sync policies over [WatchSnapshot]; the repository adds I/O around them. */
object WatchSync {

    fun onWorkoutReceived(s: WatchSnapshot, payload: WorkoutPayload, now: Long): Pair<WatchSnapshot, WorkoutDecision> {
        val errors = payload.validate()
        if (errors.isNotEmpty()) return s to WorkoutDecision.Rejected(errors)
        if (payload.rev <= s.latestKnownRev) return s to WorkoutDecision.IgnoredStale
        val stored = StoredWorkout(payload, receivedAt = now)
        return if (s.active?.isActive == true) {
            s.copy(deferred = stored) to WorkoutDecision.Deferred
        } else {
            prune(s.copy(current = stored, deferred = null)) to WorkoutDecision.Accepted
        }
    }

    fun onAck(s: WatchSnapshot, ack: AckPayload, now: Long): AckOutcome {
        var outbox = s.outbox
        val terminal = mutableListOf<String>()
        for (r in ack.results) {
            outbox = outbox.map { e ->
                if (e.sessionId != r.sessionId) e
                else OutboxMachine.onAck(e, r.outcome, now).also { if (it.state.terminal) terminal += it.sessionId }
            }
        }
        var next = s.copy(outbox = outbox)
        // The finished workout is dropped only once its result is settled AND the phone has
        // moved past it (spec plan F2.10): a newer workout arrived (handled on receipt) or
        // the ack names a newer workoutRev.
        val cur = next.current
        val ackRev = ack.workoutRev
        if (cur?.completedSessionId != null && ackRev != null && ackRev > cur.rev) {
            val entry = next.outboxFor(cur.completedSessionId)
            if (entry == null || entry.state.terminal) next = next.copy(current = null)
        }
        return AckOutcome(prune(next), terminal.distinct())
    }

    /** Atomic finish: result into outbox, active cleared, workout marked done. */
    fun onFinished(s: WatchSnapshot, session: WorkoutSession, resultJson: String, now: Long): WatchSnapshot {
        val entry = OutboxMachine.create(session.sessionId, session.workout.workoutId, session.workout.rev, resultJson, now)
        val outbox = s.outbox.filterNot { it.sessionId == entry.sessionId } + entry
        val cur = s.current
        val markedCurrent = if (cur != null && cur.rev == session.workout.rev) cur.copy(completedSessionId = session.sessionId)
        else StoredWorkout(session.workout, receivedAt = now, completedSessionId = session.sessionId)
        val deferred = s.deferred
        return if (deferred != null && deferred.rev > markedCurrent.rev) {
            s.copy(current = deferred, deferred = null, active = null, outbox = outbox)
        } else {
            s.copy(current = markedCurrent, deferred = null, active = null, outbox = outbox)
        }
    }

    /** Not today: progress dropped, no result; a deferred newer workout replaces the current one. */
    fun onCancelledNotToday(s: WatchSnapshot): WatchSnapshot {
        val deferred = s.deferred
        return if (deferred != null && deferred.rev > (s.current?.rev ?: 0L)) s.copy(active = null, current = deferred, deferred = null)
        else s.copy(active = null)
    }

    fun onActiveSaved(s: WatchSnapshot, session: WorkoutSession): WatchSnapshot = s.copy(active = session)

    /** Terminal outbox entries whose workout is no longer shown are no longer needed. */
    fun prune(s: WatchSnapshot): WatchSnapshot {
        val shownSession = s.current?.completedSessionId
        return s.copy(outbox = s.outbox.filterNot { it.state.terminal && it.sessionId != shownSession })
    }
}
