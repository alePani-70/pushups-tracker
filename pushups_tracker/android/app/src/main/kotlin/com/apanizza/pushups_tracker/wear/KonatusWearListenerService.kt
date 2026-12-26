package com.apanizza.pushups_tracker.wear

import android.content.Context
import android.util.Log
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * Wakes up for watch traffic even when Konatus (Flutter) is closed (spec §5.3):
 * - `/konatus/v1/result/<sessionId>` (DataItem): stored in [WearInbox] and acked
 *   `received`; Flutter applies it the next time the app starts or resumes;
 * - `/konatus/v1/sync-request` and `/konatus/v1/ping` (Messages): re-put the last
 *   published workout and the ack.
 *
 * It never touches Drift and never starts the Flutter engine.
 */
class KonatusWearListenerService : WearableListenerService() {

    override fun onDataChanged(dataEvents: DataEventBuffer) {
        // Copy out of the buffer: it is released when this callback returns.
        val results = dataEvents
            .filter { it.type == DataEvent.TYPE_CHANGED }
            .mapNotNull { event ->
                val id = WearProtocol.sessionIdFromResultPath(event.dataItem.uri.path) ?: return@mapNotNull null
                val bytes = event.dataItem.data ?: return@mapNotNull null
                id to bytes.toString(Charsets.UTF_8)
            }
        if (results.isEmpty()) return
        // Callbacks already run on a background thread; finish before returning.
        receiveResults(applicationContext, results)
    }

    override fun onMessageReceived(messageEvent: MessageEvent) {
        when (messageEvent.path) {
            WearProtocol.PATH_SYNC_REQUEST, WearProtocol.PATH_PING -> republish(applicationContext)
        }
    }

    companion object {
        /**
         * Stores new results in the inbox and acks them `received`. A result the
         * phone already settled (watch re-put before seeing the ack) is not
         * re-queued: the ack with its terminal outcome is simply sent again.
         */
        fun receiveResults(context: Context, results: List<Pair<String, String>>) {
            val store = WearStore.get(context)
            val inbox = WearInbox.get(context)
            store.touchWatch()
            for ((sessionId, json) in results) {
                if (store.outcomeFor(sessionId) in WearProtocol.TERMINAL_OUTCOMES) continue
                runCatching {
                    inbox.write(sessionId, json)
                    store.recordOutcome(sessionId, "received")
                }.onFailure { Log.e(WearDataLayer.TAG, "inbox write failed for $sessionId", it) }
            }
            putAck(context)
        }

        /** Re-puts the last published workout (if any) and the ack. */
        fun republish(context: Context) {
            val store = WearStore.get(context)
            store.touchWatch()
            val layer = WearDataLayer(context)
            store.published()?.let { p ->
                runCatching { layer.putWorkout(p.json) }.onFailure { Log.w(WearDataLayer.TAG, "re-put workout failed: $it") }
            }
            putAck(context)
        }

        fun putAck(context: Context) {
            runCatching { WearDataLayer(context).putAck(WearStore.get(context).ackJson()) }
                .onFailure { Log.w(WearDataLayer.TAG, "put ack failed: $it") }
        }
    }
}
