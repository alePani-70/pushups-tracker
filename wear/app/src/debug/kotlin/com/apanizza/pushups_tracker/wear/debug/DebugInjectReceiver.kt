package com.apanizza.pushups_tracker.wear.debug

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.apanizza.pushups_tracker.wear.TAG
import com.apanizza.pushups_tracker.wear.graph
import com.apanizza.pushups_tracker.wear.sync.WireCodec
import com.apanizza.pushups_tracker.wear.ui.SampleWorkouts
import kotlinx.coroutines.launch

/** Debug-only stand-in for the phone: feeds the same repository paths as the Data Layer listener. */
class DebugInjectReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val g = context.graph
        val pending = goAsync()
        g.scope.launch {
            try {
                g.awaitReady()
                val now = g.clock.now()
                intent.getStringExtra("sample")?.let { name ->
                    val p = SampleWorkouts.byName(name, rev = now)
                    Log.i(TAG, "debug inject sample=$name -> ${p?.let { g.repository.onWorkoutReceived(it) }}")
                }
                intent.getStringExtra("workoutJson")?.let { json ->
                    val p = WireCodec.decodeWorkout(json.toByteArray())
                    Log.i(TAG, "debug inject workoutJson -> ${p?.let { g.repository.onWorkoutReceived(it) } ?: "unparseable"}")
                }
                intent.getStringExtra("ackJson")?.let { json ->
                    WireCodec.decodeAck(json.toByteArray())?.let { g.repository.onAck(it) }
                    Log.i(TAG, "debug inject ack")
                }
            } finally {
                pending.finish()
            }
        }
    }
}
