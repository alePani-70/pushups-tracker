package com.apanizza.pushups_tracker.wear.ui

import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.model.WorkoutStep

/**
 * Debug-only payloads (Empty screen buttons in debug builds, DebugInjectReceiver) so the
 * watch can run a workout before the phone bridge (F3) exists. Content mirrors
 * couch_to_5k.json; voice keys follow `planId|week|dayIndex0|0|stepIndex` like the pack.
 */
object SampleWorkouts {
    private fun step(i: Int, pace: String, sec: Int? = null, m: Int? = null, week: Int, day0: Int) =
        WorkoutStep(index = i, pace = pace, durationSec = sec, distanceM = m, voiceKey = "couch_to_5k|$week|$day0|0|$i")

    /** Week 1 · Day 1: 5' walk, 8 × (1' jog + 2' walk), 5' walk = 18 intervals. */
    fun c25kW1D1(rev: Long): WorkoutPayload {
        val steps = buildList {
            add(step(0, "walk", sec = 300, week = 1, day0 = 0))
            for (k in 0 until 8) {
                add(step(1 + 2 * k, "jog", sec = 60, week = 1, day0 = 0))
                add(step(2 + 2 * k, "walk", sec = 120, week = 1, day0 = 0))
            }
            add(step(17, "walk", sec = 300, week = 1, day0 = 0))
        }
        return WorkoutPayload(
            rev = rev, workoutId = "debug-w1d1-$rev", kind = "interval_workout", planId = "couch_to_5k",
            week = 1, day = 1, column = 1, slotId = null, title = "Couch to 5K", subtitle = "Week 1 · Day 1",
            summary = null, steps = steps,
        )
    }

    /** Week 12 · Day 1: the distance day (4 km jog closed with Done). */
    fun c25kW12D1(rev: Long) = WorkoutPayload(
        rev = rev, workoutId = "debug-w12d1-$rev", kind = "interval_workout", planId = "couch_to_5k",
        week = 12, day = 1, column = 1, title = "Couch to 5K", subtitle = "Week 12 · Day 1",
        steps = listOf(
            step(0, "walk", sec = 300, week = 12, day0 = 0),
            step(1, "jog", m = 4000, week = 12, day0 = 0),
            step(2, "walk", sec = 300, week = 12, day0 = 0),
        ),
    )

    /** ~1 minute demo exercising walk/jog/run, a distance segment and completion. */
    fun quickDemo(rev: Long) = WorkoutPayload(
        rev = rev, workoutId = "debug-quick-$rev", kind = "interval_workout", planId = "couch_to_5k",
        week = 1, day = 1, column = 1, title = "Quick demo", subtitle = "Debug · 6 intervals",
        steps = listOf(
            step(0, "walk", sec = 10, week = 1, day0 = 0),
            step(1, "jog", sec = 10, week = 1, day0 = 0),
            step(2, "run", sec = 10, week = 1, day0 = 0),
            step(3, "walk", sec = 10, week = 1, day0 = 0),
            WorkoutStep(index = 4, pace = "jog", distanceM = 400, voiceKey = "couch_to_5k|12|0|0|1"),
            step(5, "walk", sec = 10, week = 1, day0 = 0).copy(voiceKey = "couch_to_5k|1|0|0|17"),
        ),
    )

    fun byName(name: String, rev: Long): WorkoutPayload? = when (name) {
        "w1d1" -> c25kW1D1(rev)
        "w12d1" -> c25kW12D1(rev)
        "quick" -> quickDemo(rev)
        else -> null
    }
}
