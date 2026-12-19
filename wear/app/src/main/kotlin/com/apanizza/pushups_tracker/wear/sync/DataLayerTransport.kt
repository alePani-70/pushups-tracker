package com.apanizza.pushups_tracker.wear.sync

import android.content.Context
import android.net.Uri
import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.KonatusProtocol
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.sync.SyncTransport
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.tasks.await

/** Body codec: every Konatus DataItem/Message body is UTF-8 JSON (authored here, mirrored in F3). */
object WireCodec {
    fun decodeWorkout(bytes: ByteArray?): WorkoutPayload? = bytes?.let {
        runCatching { KonatusJson.decodeFromString(WorkoutPayload.serializer(), it.toString(Charsets.UTF_8)) }.getOrNull()
    }

    fun decodeAck(bytes: ByteArray?): AckPayload? = bytes?.let {
        runCatching { KonatusJson.decodeFromString(AckPayload.serializer(), it.toString(Charsets.UTF_8)) }.getOrNull()
    }
}

/** [SyncTransport] over the Wearable Data Layer (same applicationId + signature as the phone). */
class DataLayerTransport(
    context: Context,
    private val log: (String) -> Unit = {},
) : SyncTransport {
    private val dataClient = Wearable.getDataClient(context)
    private val messageClient = Wearable.getMessageClient(context)
    private val capabilityClient = Wearable.getCapabilityClient(context)

    private fun wearUri(path: String): Uri = Uri.Builder().scheme(PutDataRequest.WEAR_URI_SCHEME).path(path).build()

    override suspend fun putResult(sessionId: String, resultJson: String) {
        val request = PutDataRequest.create(KonatusProtocol.resultPath(sessionId))
            .setData(resultJson.toByteArray(Charsets.UTF_8))
            .setUrgent()
        dataClient.putDataItem(request).await()
        log("put ${KonatusProtocol.resultPath(sessionId)} (${resultJson.length} chars)")
    }

    override suspend fun deleteResult(sessionId: String) {
        dataClient.deleteDataItems(wearUri(KonatusProtocol.resultPath(sessionId))).await()
    }

    override suspend fun requestSync(): Boolean {
        val nodes = capabilityClient
            .getCapability(KonatusProtocol.CAPABILITY_PHONE, CapabilityClient.FILTER_REACHABLE)
            .await().nodes
        var sent = false
        for (node in nodes) {
            runCatching { messageClient.sendMessage(node.id, KonatusProtocol.PATH_SYNC_REQUEST, ByteArray(0)).await() }
                .onSuccess { sent = true }
                .onFailure { log("sync-request to ${node.displayName}: $it") }
        }
        return sent
    }

    override suspend fun fetchWorkout(): WorkoutPayload? =
        items(KonatusProtocol.PATH_WORKOUT, WireCodec::decodeWorkout).maxByOrNull { it.rev }

    override suspend fun fetchAck(): AckPayload? =
        items(KonatusProtocol.PATH_ACK, WireCodec::decodeAck).maxByOrNull { it.workoutRev ?: 0L }

    private suspend fun <T : Any> items(path: String, decode: (ByteArray?) -> T?): List<T> {
        val buffer = dataClient.getDataItems(wearUri(path)).await()
        return try {
            buffer.mapNotNull { decode(it.data) }
        } finally {
            buffer.release()
        }
    }
}
