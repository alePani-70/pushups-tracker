package com.apanizza.pushups_tracker.wear

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * `MethodChannel com.apanizza.konatus/wear` used by Dart's `WearSyncService`:
 * - `getPendingResults` → `[{sessionId, json}]` from the inbox (plus result
 *   DataItems the listener may have missed);
 * - `markApplied(sessionId, outcome, message?)` → drops the inbox file (rejected:
 *   moved to `wear/rejected/`), records the outcome and re-puts the ack;
 * - `publishWorkout(json, rev, contentKey, kind, subtitle?)` → stores it, puts
 *   `/konatus/v1/workout` and the ack with the new `workoutRev`;
 * - `getStatus(connection?)` → connection (only when asked), last published workout, inbox size, recent outcomes.
 *
 * Data Layer calls block, so every call runs on a single background thread
 * (which also serialises them) and replies on the main thread.
 */
class WearBridge(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val app = context.applicationContext
    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        executor.execute {
            try {
                val value: Any? = when (call.method) {
                    "getPendingResults" -> pendingResults()
                    "markApplied" -> markApplied(
                        call.argument<String>("sessionId") ?: throw IllegalArgumentException("sessionId"),
                        call.argument<String>("outcome") ?: throw IllegalArgumentException("outcome"),
                        call.argument<String>("message"),
                    )
                    "publishWorkout" -> publishWorkout(
                        json = call.argument<String>("json") ?: throw IllegalArgumentException("json"),
                        rev = (call.argument<Number>("rev") ?: throw IllegalArgumentException("rev")).toLong(),
                        contentKey = call.argument<String>("contentKey"),
                        kind = call.argument<String>("kind"),
                        subtitle = call.argument<String>("subtitle"),
                    )
                    "getStatus" -> status(call.argument<Boolean>("connection") ?: false)
                    else -> {
                        main.post { result.notImplemented() }
                        return@execute
                    }
                }
                main.post { result.success(value) }
            } catch (e: Exception) {
                Log.e(WearDataLayer.TAG, "${call.method} failed", e)
                main.post { result.error("wear_error", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun pendingResults(): List<Map<String, String>> {
        val inbox = WearInbox.get(app)
        val store = WearStore.get(app)
        // Safety net: results still on the Data Layer that never reached the inbox.
        runCatching { WearDataLayer(app).resultItems() }
            .onSuccess { items ->
                val missing = items.filter { (id, _) ->
                    !inbox.contains(id) && store.outcomeFor(id) !in WearProtocol.TERMINAL_OUTCOMES
                }
                if (missing.isNotEmpty()) KonatusWearListenerService.receiveResults(app, missing)
            }
            .onFailure { Log.w(WearDataLayer.TAG, "result scan failed: $it") }
        return inbox.list().map { mapOf("sessionId" to it.sessionId, "json" to it.json) }
    }

    private fun markApplied(sessionId: String, outcome: String, message: String?): Any? {
        val inbox = WearInbox.get(app)
        if (outcome == "rejected") inbox.reject(sessionId) else inbox.remove(sessionId)
        WearStore.get(app).recordOutcome(sessionId, outcome, message)
        KonatusWearListenerService.putAck(app)
        return null
    }

    private fun publishWorkout(json: String, rev: Long, contentKey: String?, kind: String?, subtitle: String?): Any? {
        val store = WearStore.get(app)
        val layer = WearDataLayer(app)
        // Stored first: a later /sync-request re-puts it even if this put fails.
        store.savePublished(WearStore.Published(json, rev, contentKey, kind, subtitle, System.currentTimeMillis()))
        layer.putWorkout(json)
        KonatusWearListenerService.putAck(app)
        return null
    }

    /** [connection]: also ask Play services for a reachable watch (slow; Settings only). */
    private fun status(connection: Boolean): Map<String, Any?> {
        val store = WearStore.get(app)
        val published = store.published()
        val watches = if (connection) WearDataLayer(app).reachableWatches() else null
        return mapOf(
            "available" to true,
            "watchConnected" to watches?.isNotEmpty(),
            "watchName" to watches?.firstOrNull()?.displayName,
            "lastRev" to published?.rev,
            "lastContentKey" to published?.contentKey,
            "lastKind" to published?.kind,
            "lastSubtitle" to published?.subtitle,
            "lastPublishedAt" to published?.publishedAt,
            "lastSeenWatch" to store.lastSeenWatch().takeIf { it > 0 },
            "pendingResults" to WearInbox.get(app).count(),
            "recent" to store.acks().map {
                mapOf("sessionId" to it.sessionId, "outcome" to it.outcome, "at" to it.at, "message" to it.message)
            },
        )
    }

    companion object {
        const val CHANNEL = "com.apanizza.konatus/wear"
    }
}
