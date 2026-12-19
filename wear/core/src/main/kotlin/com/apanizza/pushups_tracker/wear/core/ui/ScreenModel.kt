package com.apanizza.pushups_tracker.wear.core.ui

import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.model.WorkoutKind
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import com.apanizza.pushups_tracker.wear.core.sync.OutboxState
import com.apanizza.pushups_tracker.wear.core.sync.WatchSnapshot

/** What the single watch screen shows (the 8 Astra states collapse into these). */
sealed interface WatchScreen {
    data object Loading : WatchScreen
    data class Empty(val kind: EmptyKind) : WatchScreen
    data class Ready(val workout: WorkoutPayload) : WatchScreen
    /** Running (timed/distance) and Paused; [confirmingCancel] overlays the cancel dialog. */
    data class Active(val session: WorkoutSession, val confirmingCancel: Boolean) : WatchScreen
    data class Complete(val summary: CompletionSummary, val sync: SyncStatus, val hasNextWorkout: Boolean) : WatchScreen
}

enum class EmptyKind { NO_WORKOUT, GATE }

enum class SyncStatus { SYNCING, DELIVERED, APPLIED, RECORDED_ONLY, REJECTED }

data class CompletionSummary(
    val sessionId: String,
    val completedIntervals: Int,
    val totalIntervals: Int,
    val totalSeconds: Int,
) {
    companion object {
        fun of(result: SessionResult) = CompletionSummary(
            sessionId = result.sessionId,
            completedIntervals = result.steps.count { !it.skipped },
            totalIntervals = result.steps.size,
            totalSeconds = result.steps.sumOf { it.elapsedSec ?: 0 },
        )
    }
}

object ScreenModel {

    fun syncStatusOf(state: OutboxState?): SyncStatus = when (state) {
        OutboxState.PENDING, OutboxState.SENT -> SyncStatus.SYNCING
        OutboxState.RECEIVED -> SyncStatus.DELIVERED
        OutboxState.APPLIED, OutboxState.DUPLICATE -> SyncStatus.APPLIED
        OutboxState.RECORDED_ONLY -> SyncStatus.RECORDED_ONLY
        OutboxState.REJECTED -> SyncStatus.REJECTED
        // Settled entries are pruned once their workout is replaced.
        null -> SyncStatus.APPLIED
    }

    /**
     * @param justFinished result finished in this process and not yet dismissed; it keeps the
     *   Complete screen visible even if a deferred workout was promoted at the same time.
     */
    fun derive(
        loaded: Boolean,
        snapshot: WatchSnapshot,
        session: WorkoutSession?,
        justFinished: SessionResult?,
        confirmingCancel: Boolean,
    ): WatchScreen {
        if (!loaded) return WatchScreen.Loading
        if (session != null && session.isActive) return WatchScreen.Active(session, confirmingCancel)

        val current = snapshot.current
        val nextRunnable = current != null && current.completedSessionId == null && current.payload.isRunnable

        if (justFinished != null) {
            val entry = snapshot.outboxFor(justFinished.sessionId)
            return WatchScreen.Complete(CompletionSummary.of(justFinished), syncStatusOf(entry?.state), nextRunnable)
        }
        if (current != null && current.completedSessionId != null) {
            val entry = snapshot.outboxFor(current.completedSessionId)
            val result = entry?.let { runCatching { KonatusJson.decodeFromString(SessionResult.serializer(), it.resultJson) }.getOrNull() }
            val summary = result?.let(CompletionSummary::of)
                ?: CompletionSummary(current.completedSessionId, current.payload.steps.size, current.payload.steps.size, 0)
            return WatchScreen.Complete(summary, syncStatusOf(entry?.state), hasNextWorkout = false)
        }
        if (current != null && nextRunnable) return WatchScreen.Ready(current.payload)
        if (current != null && current.payload.workoutKind == WorkoutKind.GATE) return WatchScreen.Empty(EmptyKind.GATE)
        return WatchScreen.Empty(EmptyKind.NO_WORKOUT)
    }
}
