package com.apanizza.pushups_tracker.wear.core.model

import kotlinx.serialization.Serializable

/** Watch -> phone: the outcome of one finished session (spec §5.2). */
@Serializable
data class SessionResult(
    val schema: Int = KonatusProtocol.SCHEMA,
    val sessionId: String,
    val workoutId: String,
    val planId: String? = null,
    val watchAppVersion: String,
    val base: ResultBase,
    val status: String = STATUS_COMPLETED,
    val startedAt: String,
    val finishedAt: String,
    val steps: List<StepResult>,
) {
    companion object {
        const val STATUS_COMPLETED = "completed"
    }
}

@Serializable
data class ResultBase(
    val rev: Long,
    val week: Int? = null,
    val day: Int? = null,
    val column: Int? = null,
    val slotId: Long? = null,
)

@Serializable
data class StepResult(
    val index: Int,
    /** `seconds` | `meters`. */
    val unit: String,
    val prescribed: Int,
    /** null when skipped. Distance: target metres at Done. Timed: prescribed seconds. */
    val performed: Int?,
    /** Real seconds across every pass (repeats included); null when skipped. */
    val elapsedSec: Int?,
    val skipped: Boolean,
    val repeatCount: Int = 0,
)
