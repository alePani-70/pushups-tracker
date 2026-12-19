package com.apanizza.pushups_tracker.wear.sync

import com.apanizza.pushups_tracker.wear.core.model.KonatusProtocol
import com.apanizza.pushups_tracker.wear.graph
import com.google.android.gms.wearable.CapabilityInfo
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.WearableListenerService
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking

/**
 * Receives `/konatus/v1/workout` and `/konatus/v1/ack` even with the UI closed (plan F2.6).
 * Persistence goes through the repository: stale revs are ignored and an active session is
 * never interrupted (a newer workout is deferred until it ends).
 */
class KonatusWatchListenerService : WearableListenerService() {

    override fun onDataChanged(dataEvents: DataEventBuffer) {
        // Copy out of the buffer before it is released when this callback returns.
        val changes = dataEvents
            .filter { it.type == DataEvent.TYPE_CHANGED }
            .map { it.dataItem.uri.path to it.dataItem.data }
        if (changes.isEmpty()) return
        val g = applicationContext.graph
        // Already on a background thread; block so the work finishes before the service may stop.
        runBlocking {
            for ((path, bytes) in changes) {
                when (path) {
                    KonatusProtocol.PATH_WORKOUT -> WireCodec.decodeWorkout(bytes)?.let { g.repository.onWorkoutReceived(it) }
                    KonatusProtocol.PATH_ACK -> WireCodec.decodeAck(bytes)?.let { g.repository.onAck(it) }
                }
            }
        }
    }

    override fun onCapabilityChanged(capabilityInfo: CapabilityInfo) {
        if (capabilityInfo.name != KonatusProtocol.CAPABILITY_PHONE || capabilityInfo.nodes.isEmpty()) return
        val g = applicationContext.graph
        // Phone reachable again: pull workout/ack, re-put pending results, ask for a republish.
        g.scope.launch { runCatching { g.repository.syncNow() } }
    }
}
