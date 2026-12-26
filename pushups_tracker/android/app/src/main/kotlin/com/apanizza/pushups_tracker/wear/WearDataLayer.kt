package com.apanizza.pushups_tracker.wear

import android.content.Context
import android.net.Uri
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.Node
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import java.util.concurrent.TimeUnit

/**
 * Blocking Data Layer helpers for the phone (call from a background thread:
 * the listener service callbacks and [WearBridge]'s executor). Bodies are UTF-8
 * JSON, like the watch's `WireCodec`.
 */
class WearDataLayer(context: Context) {
    private val app = context.applicationContext
    private val dataClient by lazy { Wearable.getDataClient(app) }
    private val capabilityClient by lazy { Wearable.getCapabilityClient(app) }

    /** `/konatus/v1/workout` (urgent): the single workout the watch may run. */
    fun putWorkout(json: String) = put(WearProtocol.PATH_WORKOUT, json)

    /** `/konatus/v1/ack` (urgent): recent outcomes + current workoutRev. */
    fun putAck(json: String) = put(WearProtocol.PATH_ACK, json)

    private fun put(path: String, json: String) {
        val request = PutDataRequest.create(path).setData(json.toByteArray(Charsets.UTF_8)).setUrgent()
        Tasks.await(dataClient.putDataItem(request), TIMEOUT_S, TimeUnit.SECONDS)
    }

    /**
     * Result DataItems still on the Data Layer (`/konatus/v1/result/…` from any
     * node): a safety net when the listener did not run (e.g. app data restored).
     */
    fun resultItems(): List<Pair<String, String>> {
        val uri = Uri.Builder().scheme(PutDataRequest.WEAR_URI_SCHEME).path(WearProtocol.PATH_RESULT_PREFIX).build()
        val buffer = Tasks.await(dataClient.getDataItems(uri, DataClient.FILTER_PREFIX), TIMEOUT_S, TimeUnit.SECONDS)
        return try {
            buffer.mapNotNull { item ->
                val id = WearProtocol.sessionIdFromResultPath(item.uri.path) ?: return@mapNotNull null
                val bytes = item.data ?: return@mapNotNull null
                id to bytes.toString(Charsets.UTF_8)
            }
        } finally {
            buffer.release()
        }
    }

    /** Reachable nodes advertising `konatus_watch_v1` (empty when none / Play services missing). */
    fun reachableWatches(): Set<Node> = runCatching {
        Tasks.await(
            capabilityClient.getCapability(WearProtocol.CAPABILITY_WATCH, CapabilityClient.FILTER_REACHABLE),
            TIMEOUT_S, TimeUnit.SECONDS,
        ).nodes
    }.onFailure { Log.w(TAG, "capability lookup failed: $it") }.getOrDefault(emptySet())

    companion object {
        const val TAG = "KonatusWear"
        private const val TIMEOUT_S = 15L
    }
}
