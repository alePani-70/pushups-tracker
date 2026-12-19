package com.apanizza.pushups_tracker.wear.core.model

import kotlinx.serialization.Serializable

/** Phone -> watch: the single workout the watch may run (spec §5.1). */
@Serializable
data class WorkoutPayload(
    val schema: Int = KonatusProtocol.SCHEMA,
    val rev: Long,
    val workoutId: String = "",
    /** `interval_workout` | `gate` | `none`. Unknown values are treated as `none`. */
    val kind: String = WorkoutKind.NONE.wire,
    val planId: String? = null,
    val week: Int? = null,
    val day: Int? = null,
    val column: Int? = null,
    val slotId: Long? = null,
    val title: String? = null,
    val subtitle: String? = null,
    val summary: String? = null,
    val steps: List<WorkoutStep> = emptyList(),
) {
    val workoutKind: WorkoutKind get() = WorkoutKind.fromWire(kind)

    val isRunnable: Boolean get() = workoutKind == WorkoutKind.INTERVAL_WORKOUT && validate().isEmpty()

    /** Steps ordered by index (the phone sends them ordered; this is defensive). */
    val orderedSteps: List<WorkoutStep> get() = steps.sortedBy { it.index }

    /** Validation errors; an empty list means the payload can be stored and run. */
    fun validate(): List<String> {
        val errors = mutableListOf<String>()
        if (schema < 1 || schema > KonatusProtocol.SCHEMA) errors += "unsupported schema $schema"
        if (rev <= 0) errors += "rev must be > 0"
        if (workoutKind != WorkoutKind.INTERVAL_WORKOUT) return errors
        if (workoutId.isBlank()) errors += "workoutId is blank"
        if (steps.isEmpty()) errors += "interval workout without steps"
        val sorted = orderedSteps
        sorted.forEachIndexed { i, step ->
            if (step.index != i) errors += "step indexes must be 0..n-1 (found ${step.index} at $i)"
            val timed = (step.durationSec ?: 0) > 0
            val distance = (step.distanceM ?: 0) > 0
            if (timed == distance) errors += "step ${step.index} needs exactly one of durationSec/distanceM"
        }
        return errors
    }
}

enum class WorkoutKind(val wire: String) {
    INTERVAL_WORKOUT("interval_workout"),
    GATE("gate"),
    NONE("none");

    companion object {
        fun fromWire(value: String?): WorkoutKind = entries.firstOrNull { it.wire == value } ?: NONE
    }
}

@Serializable
data class WorkoutStep(
    val index: Int,
    val type: String = "segment",
    val pace: String = Pace.WALK.wire,
    val durationSec: Int? = null,
    val distanceM: Int? = null,
    val voiceKey: String? = null,
    val notes: String? = null,
) {
    val isTimed: Boolean get() = (durationSec ?: 0) > 0
    val isDistance: Boolean get() = !isTimed && (distanceM ?: 0) > 0
    val paceKind: Pace get() = Pace.fromWire(pace)
    val durationMs: Long get() = (durationSec ?: 0) * 1000L

    /** `seconds` for timed steps, `meters` for distance steps (spec §5.2). */
    val unit: String get() = if (isTimed) UNIT_SECONDS else UNIT_METERS

    /** The prescribed amount in [unit]. */
    val prescribed: Int get() = if (isTimed) durationSec ?: 0 else distanceM ?: 0

    companion object {
        const val UNIT_SECONDS = "seconds"
        const val UNIT_METERS = "meters"
    }
}

/** Pace with its chevron count (1/2/3) so it is never conveyed by colour alone. */
enum class Pace(val wire: String, val chevrons: Int) {
    WALK("walk", 1),
    JOG("jog", 2),
    RUN("run", 3),
    OTHER("other", 1);

    companion object {
        fun fromWire(value: String?): Pace = entries.firstOrNull { it.wire == value?.lowercase() } ?: OTHER
    }
}
