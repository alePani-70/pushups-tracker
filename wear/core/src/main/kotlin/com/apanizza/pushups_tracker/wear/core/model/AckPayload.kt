package com.apanizza.pushups_tracker.wear.core.model

import kotlinx.serialization.Serializable

/**
 * Phone -> watch acknowledgement DataItem at `/konatus/v1/ack` (spec §5: "last
 * received/applied/rejected + current workoutRev").
 *
 * The exact field layout is not fixed by the spec; this shape is authored here and
 * must be mirrored by the phone bridge in F3.
 */
@Serializable
data class AckPayload(
    val schema: Int = KonatusProtocol.SCHEMA,
    /** rev of the workout the phone currently publishes (null when unknown). */
    val workoutRev: Long? = null,
    val results: List<AckResult> = emptyList(),
)

@Serializable
data class AckResult(
    val sessionId: String,
    /** `received` | `applied` | `duplicate` | `rejected` | `recorded_only`. */
    val outcome: String,
    val at: String? = null,
    val message: String? = null,
)
