package com.apanizza.pushups_tracker.wear.core.session

import com.apanizza.pushups_tracker.wear.core.model.SessionResult

/** Side effects requested by the reducer; executed in order by the app layer. */
sealed interface SessionEffect {
    /** Persist the new state as the active session (kill/reboot recovery). */
    data object PersistActive : SessionEffect

    /** Drop the active session without producing a result (Not today). */
    data object ClearActive : SessionEffect

    /** Wake the watch at [at] (epoch ms) so a timed segment can auto-advance. */
    data class ScheduleAlarm(val at: Long, val kind: AlarmKind = AlarmKind.SEGMENT_END) : SessionEffect

    data object CancelAlarms : SessionEffect

    /** Announce a voice clip; [key] may be missing from the bundle (player must not fail). */
    data class PlayVoice(val key: String?, val reason: VoiceReason) : SessionEffect

    /** Silence any clip in progress (pause/cancel never announce). */
    data object StopVoice : SessionEffect

    data class Haptic(val kind: HapticKind) : SessionEffect

    /**
     * The session completed: persist [result] in the outbox and clear the active session
     * in one atomic transaction, then try to send it.
     */
    data class Finish(val result: SessionResult) : SessionEffect
}

enum class AlarmKind { SEGMENT_END }

enum class VoiceReason { SEGMENT_START, REPEAT, COMPLETE }

enum class HapticKind { SEGMENT_CHANGE, COMPLETE }
