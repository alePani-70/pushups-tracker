package com.apanizza.pushups_tracker.wear.core.model

import kotlinx.serialization.json.Json

/** Wire constants shared by the watch and (later, F3) the phone bridge. Spec §5. */
object KonatusProtocol {
    const val SCHEMA: Int = 1

    const val PATH_PREFIX = "/konatus/v1"
    const val PATH_WORKOUT = "$PATH_PREFIX/workout"
    const val PATH_ACK = "$PATH_PREFIX/ack"
    const val PATH_RESULT_PREFIX = "$PATH_PREFIX/result/"
    const val PATH_SYNC_REQUEST = "$PATH_PREFIX/sync-request"

    const val CAPABILITY_PHONE = "konatus_phone_v1"
    const val CAPABILITY_WATCH = "konatus_watch_v1"

    /** Voice key played when the whole workout is complete (spec §4). */
    const val VOICE_KEY_COMPLETE = "fixed|complete"

    fun resultPath(sessionId: String): String = PATH_RESULT_PREFIX + sessionId

    fun sessionIdFromResultPath(path: String): String? =
        if (path.startsWith(PATH_RESULT_PREFIX)) path.removePrefix(PATH_RESULT_PREFIX).ifEmpty { null } else null
}

/**
 * The one JSON configuration for every wire and storage document.
 * - ignoreUnknownKeys: newer phones may add fields (forward compatibility).
 * - encodeDefaults + explicitNulls: documents always carry `schema` and explicit nulls,
 *   matching the examples in spec §5.1/§5.2.
 */
val KonatusJson: Json = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = true
    isLenient = false
}
