package com.apanizza.pushups_tracker.wear

/**
 * Phone side of the Konatus Watch wire protocol (spec §5). Must match
 * `wear/core/.../model/Protocol.kt` exactly; the phone does not depend on the
 * watch's `:core` module (separate Gradle project), so the constants are mirrored.
 */
object WearProtocol {
    const val SCHEMA = 1

    const val PATH_PREFIX = "/konatus/v1"
    const val PATH_WORKOUT = "$PATH_PREFIX/workout"
    const val PATH_ACK = "$PATH_PREFIX/ack"
    const val PATH_RESULT_PREFIX = "$PATH_PREFIX/result/"
    const val PATH_SYNC_REQUEST = "$PATH_PREFIX/sync-request"

    /** Liveness probe (Message, watch -> phone). Not used by watch v0.1; answered with the ack. */
    const val PATH_PING = "$PATH_PREFIX/ping"

    const val CAPABILITY_PHONE = "konatus_phone_v1"
    const val CAPABILITY_WATCH = "konatus_watch_v1"

    /** Outcomes after which the watch may forget a result (OutboxState.terminal). */
    val TERMINAL_OUTCOMES = setOf("applied", "duplicate", "recorded_only", "rejected")

    fun sessionIdFromResultPath(path: String?): String? =
        if (path != null && path.startsWith(PATH_RESULT_PREFIX)) path.removePrefix(PATH_RESULT_PREFIX).ifEmpty { null } else null
}
