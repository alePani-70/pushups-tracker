package com.apanizza.pushups_tracker.wear.core.session

/** Inputs to [SessionReducer] (spec §6.1). */
sealed interface SessionEvent {
    data object Start : SessionEvent
    /** Screen refresh / alarm. Only advances what the wall clock says has elapsed. */
    data class Tick(val now: Long) : SessionEvent
    data object Pause : SessionEvent
    data object Resume : SessionEvent
    data object Skip : SessionEvent
    /** Closes a distance segment (D16 default: the right control becomes Done). */
    data object Done : SessionEvent
    data object RepeatPrevious : SessionEvent
    data class CancelConfirmed(val choice: CancelChoice) : SessionEvent
    /** Re-entry after kill/reboot/launch with wall-clock catch-up. */
    data class Restore(val now: Long) : SessionEvent
}

enum class CancelChoice { START_OVER, NOT_TODAY }
