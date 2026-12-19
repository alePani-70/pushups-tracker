package com.apanizza.pushups_tracker.wear.platform

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.VibrationEffect
import android.os.VibratorManager
import com.apanizza.pushups_tracker.wear.core.session.HapticKind
import com.apanizza.pushups_tracker.wear.core.session.SessionPlatform
import com.apanizza.pushups_tracker.wear.core.session.SessionStatus
import com.apanizza.pushups_tracker.wear.core.session.VoiceReason
import com.apanizza.pushups_tracker.wear.graph
import com.apanizza.pushups_tracker.wear.service.WorkoutService
import com.apanizza.pushups_tracker.wear.voice.AndroidVoicePlayer
import kotlinx.coroutines.launch

class AndroidSessionPlatform(
    private val alarms: SegmentAlarmScheduler,
    private val voice: AndroidVoicePlayer,
    private val haptics: Haptics,
) : SessionPlatform {
    override fun scheduleAlarm(at: Long) = alarms.schedule(at)
    override fun cancelAlarms() = alarms.cancel()
    override fun playVoice(key: String?, reason: VoiceReason) = voice.play(key)
    override fun stopVoice() = voice.stop()
    override fun haptic(kind: HapticKind) = haptics.play(kind)
}

class Haptics(context: Context) {
    private val vibrator = context.getSystemService(VibratorManager::class.java)?.defaultVibrator

    fun play(kind: HapticKind) {
        val v = vibrator ?: return
        if (!v.hasVibrator()) return
        val timings = when (kind) {
            HapticKind.SEGMENT_CHANGE -> longArrayOf(0, 140, 90, 140)
            HapticKind.COMPLETE -> longArrayOf(0, 300, 120, 300, 120, 450)
        }
        runCatching { v.vibrate(VibrationEffect.createWaveform(timings, -1)) }
    }
}

/**
 * One exact alarm at the end of the current timed segment (spec §6.1): wakes the watch with
 * the screen off so the next segment starts and is announced on time. Falls back to an
 * inexact while-idle alarm if exact alarms are not allowed.
 */
class SegmentAlarmScheduler(private val context: Context, private val log: (String) -> Unit = {}) {
    private val alarmManager = context.getSystemService(AlarmManager::class.java)

    private fun pendingIntent(): PendingIntent = PendingIntent.getBroadcast(
        context,
        REQUEST_CODE,
        Intent(context, SegmentAlarmReceiver::class.java).setAction(ACTION_SEGMENT_END),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun schedule(at: Long) {
        val pi = pendingIntent()
        val exactAllowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarmManager.canScheduleExactAlarms()
        if (exactAllowed) alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
        else {
            log("exact alarms not allowed; using inexact while-idle alarm")
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
        }
    }

    fun cancel() = alarmManager.cancel(pendingIntent())

    companion object {
        const val ACTION_SEGMENT_END = "com.apanizza.pushups_tracker.wear.SEGMENT_END"
        private const val REQUEST_CODE = 41
    }
}

/** Alarm at a segment end: catch up the session (advance, announce) even if the process died. */
class SegmentAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val g = context.graph
        val pending = goAsync()
        g.scope.launch {
            try {
                g.awaitReady()
                // Keep the FGS up first so the process survives while the cue plays; the voice
                // player holds its own wake lock (taken synchronously) until the clip ends.
                if (g.engine.session.value != null || g.repository.state.value.active != null) WorkoutService.start(context)
                android.util.Log.i(com.apanizza.pushups_tracker.wear.TAG, "alarm: segment end at ${g.clock.now()}")
                g.engine.restore()
            } finally {
                pending.finish()
            }
        }
    }
}

/** After a reboot or an update: restore the active session (catch-up) and re-arm alarms. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val g = context.graph // Application.onCreate already started restore + sync.
        val pending = goAsync()
        g.scope.launch {
            try {
                g.awaitReady()
                val s = g.engine.session.value
                if (s != null && s.status != SessionStatus.COMPLETED) WorkoutService.start(context)
            } finally {
                pending.finish()
            }
        }
    }
}
