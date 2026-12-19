package com.apanizza.pushups_tracker.wear.core.session

import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.model.WorkoutStep
import kotlinx.serialization.Serializable

@Serializable
enum class SessionStatus { READY, RUNNING, PAUSED, COMPLETED }

/** Per-step bookkeeping. Times are milliseconds of real (wall-clock, un-paused) activity. */
@Serializable
data class StepRecord(
    val index: Int,
    /** Sum of every completed pass of this step (repeats included). */
    val elapsedMs: Long = 0,
    /** At least one pass was completed (timed end or Done). */
    val done: Boolean = false,
    /** Explicitly skipped and never completed. */
    val skipped: Boolean = false,
    /** Times the user went back to this step with Repeat previous. */
    val repeatCount: Int = 0,
    /** Prescribed amount credited on completion; null until done. */
    val performed: Int? = null,
)

/**
 * The whole state of one workout session (spec §6.1). Serialised as-is into the
 * `active_session` row so a killed/rebooted watch restores it with catch-up.
 *
 * Timing model: [segmentStartedAt] is the *effective* wall-clock start of the current
 * pass, shifted forward by every pause, so `elapsed = (pausedAt ?: now) - segmentStartedAt`.
 * Timed steps also carry [segmentEndsAt] (`segmentStartedAt + duration`).
 */
@Serializable
data class WorkoutSession(
    val schema: Int = 1,
    /** Empty while READY; assigned on Start / Start over. */
    val sessionId: String = "",
    val workout: WorkoutPayload,
    val status: SessionStatus = SessionStatus.READY,
    val currentIndex: Int = 0,
    val segmentStartedAt: Long? = null,
    val segmentEndsAt: Long? = null,
    val pausedAt: Long? = null,
    /** Frozen remaining seconds of a paused timed segment (for display/persistence). */
    val pausedRemainingSec: Int? = null,
    val startedAt: Long? = null,
    val finishedAt: Long? = null,
    val records: List<StepRecord> = emptyList(),
) {
    val steps: List<WorkoutStep> get() = workout.orderedSteps
    val stepCount: Int get() = steps.size
    val currentStep: WorkoutStep? get() = steps.getOrNull(currentIndex)
    val nextStep: WorkoutStep? get() = steps.getOrNull(currentIndex + 1)
    val isActive: Boolean get() = status == SessionStatus.RUNNING || status == SessionStatus.PAUSED
    val canRepeatPrevious: Boolean get() = status == SessionStatus.RUNNING && currentIndex > 0

    /** Real time spent in the current pass. */
    fun segmentElapsedMs(now: Long): Long {
        val start = segmentStartedAt ?: return 0
        val ref = if (status == SessionStatus.PAUSED) pausedAt ?: now else now
        return (ref - start).coerceAtLeast(0)
    }

    /** Remaining time of a timed segment; null for distance segments. */
    fun segmentRemainingMs(now: Long): Long? {
        val step = currentStep ?: return null
        if (!step.isTimed) return null
        return (step.durationMs - segmentElapsedMs(now)).coerceIn(0, step.durationMs)
    }

    /** 0..1 progress of the current timed segment; null for distance segments. */
    fun segmentProgress(now: Long): Float? {
        val step = currentStep ?: return null
        if (!step.isTimed || step.durationMs <= 0) return null
        return (segmentElapsedMs(now).toFloat() / step.durationMs).coerceIn(0f, 1f)
    }

    /** Sum of the completed passes (what the result reports as time). */
    val recordedActiveMs: Long get() = records.sumOf { it.elapsedMs }

    val completedSteps: Int get() = records.count { it.done }

    companion object {
        /** A fresh READY session for [workout]; no progress, no id. */
        fun ready(workout: WorkoutPayload): WorkoutSession = WorkoutSession(
            workout = workout,
            status = SessionStatus.READY,
            records = workout.orderedSteps.map { StepRecord(index = it.index) },
        )
    }
}
