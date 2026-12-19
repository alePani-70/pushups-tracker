package com.apanizza.pushups_tracker.wear.core.model

import java.util.Locale
import kotlin.math.max

/** Display formatting kept pure so it is unit-testable (UI strings stay in the app). */
object Format {
    /** `m:ss` (or `h:mm:ss` from one hour), from whole seconds. */
    fun clock(totalSeconds: Long): String {
        val s = max(0L, totalSeconds)
        val h = s / 3600
        val m = (s % 3600) / 60
        val sec = s % 60
        return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, sec)
        else String.format(Locale.US, "%d:%02d", m, sec)
    }

    /** Countdown seconds shown for a remaining duration: rounds up so 0:00 means done. */
    fun remainingSeconds(remainingMs: Long): Long = if (remainingMs <= 0) 0 else (remainingMs + 999) / 1000

    /** Metric distance: `400 m` below 1 km, `4.00 km` from 1 km. */
    fun distance(meters: Int): String =
        if (meters < 1000) "$meters m" else String.format(Locale.US, "%.2f km", meters / 1000.0)

    /** Split distance into value + unit for the big distance readout. */
    fun distanceParts(meters: Int): Pair<String, String> =
        if (meters < 1000) "$meters" to "m" else String.format(Locale.US, "%.2f", meters / 1000.0) to "km"

    /** `1:00 jog`, `4.00 km jog`. */
    fun stepShort(step: WorkoutStep): String {
        val amount = if (step.isTimed) clock((step.durationSec ?: 0).toLong()) else distance(step.distanceM ?: 0)
        return "$amount ${step.pace.lowercase()}"
    }

    /** Fallback summary when the phone did not send one: `18 intervals · 34 min`. */
    fun summary(payload: WorkoutPayload): String {
        val n = payload.steps.size
        val timedSec = payload.steps.sumOf { it.durationSec ?: 0 }
        val distM = payload.steps.sumOf { it.distanceM ?: 0 }
        val parts = mutableListOf("$n ${if (n == 1) "interval" else "intervals"}")
        if (timedSec > 0) parts += "${(timedSec + 59) / 60} min"
        if (distM > 0) parts += distance(distM)
        return parts.joinToString(" · ")
    }

    /** `Week 3 · Day 1` from the payload subtitle, or built from week/day. */
    fun subtitle(payload: WorkoutPayload): String =
        payload.subtitle?.takeIf { it.isNotBlank() }
            ?: listOfNotNull(payload.week?.let { "Week $it" }, payload.day?.let { "Day $it" }).joinToString(" · ")
}
