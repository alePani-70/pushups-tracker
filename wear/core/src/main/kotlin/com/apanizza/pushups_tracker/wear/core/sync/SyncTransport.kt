package com.apanizza.pushups_tracker.wear.core.sync

import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload

/**
 * Watch <-> phone transport. On the watch it is the Wearable Data Layer
 * (`DataLayerTransport`); tests and phone-less runs use fakes.
 */
interface SyncTransport {
    /** Urgent DataItem at `/konatus/v1/result/<sessionId>` (UTF-8 JSON body). */
    suspend fun putResult(sessionId: String, resultJson: String)

    suspend fun deleteResult(sessionId: String)

    /** Message `/konatus/v1/sync-request` to reachable phones; false when none is reachable. */
    suspend fun requestSync(): Boolean

    /** Latest `/konatus/v1/workout` DataItem already synced to this watch, if any. */
    suspend fun fetchWorkout(): WorkoutPayload?

    /** Latest `/konatus/v1/ack` DataItem already synced to this watch, if any. */
    suspend fun fetchAck(): AckPayload?
}

/** Transport that never reaches a phone (previews, phone-less runs). */
object NoPhoneTransport : SyncTransport {
    override suspend fun putResult(sessionId: String, resultJson: String) = throw IllegalStateException("no phone")
    override suspend fun deleteResult(sessionId: String) = Unit
    override suspend fun requestSync(): Boolean = false
    override suspend fun fetchWorkout(): WorkoutPayload? = null
    override suspend fun fetchAck(): AckPayload? = null
}
