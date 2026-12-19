package com.apanizza.pushups_tracker.wear.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleService
import androidx.lifecycle.lifecycleScope
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import com.apanizza.pushups_tracker.wear.R
import com.apanizza.pushups_tracker.wear.TAG
import com.apanizza.pushups_tracker.wear.core.session.SessionEvent
import com.apanizza.pushups_tracker.wear.core.session.SessionStatus
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import com.apanizza.pushups_tracker.wear.graph
import com.apanizza.pushups_tracker.wear.ui.MainActivity
import com.apanizza.pushups_tracker.wear.ui.paceLabelRes
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.launch

/**
 * Foreground service + Ongoing Activity while a session is RUNNING or PAUSED (plan F2.9).
 * Keeps the process alive, drives wall-clock ticks between alarms, and shows the session
 * on the watch face / recents. Stops itself as soon as no session is active.
 *
 * FGS types `specialUse|mediaPlayback`: no runtime permission needed (`health` would require
 * ACTIVITY_RECOGNITION/BODY_SENSORS); mediaPlayback because the service's process plays the
 * coach voice with the screen off. To be confirmed in the F0 spike on Wear OS 6.
 */
class WorkoutService : LifecycleService() {

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        val s = graph.engine.session.value
        val notification = buildNotification(s)
        // specialUse keeps the session alive; mediaPlayback covers the coach voice played with
        // the screen off. Some background starts (e.g. after boot) may refuse mediaPlayback,
        // so fall back to specialUse alone rather than not running at all.
        val started = runCatching {
            ServiceCompat.startForeground(
                this, NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        }.onFailure { android.util.Log.w(TAG, "startForeground(specialUse|mediaPlayback) refused: $it") }
        if (started.isFailure) {
            runCatching {
                ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            }.onFailure {
                android.util.Log.e(TAG, "startForeground(specialUse) refused: $it")
                stopSelf()
                return
            }
        }
        lifecycleScope.launch {
            graph.engine.session
                .distinctUntilChangedBy { it?.status to it?.currentIndex }
                .collect { session ->
                    if (session == null) {
                        ServiceCompat.stopForeground(this@WorkoutService, ServiceCompat.STOP_FOREGROUND_REMOVE)
                        stopSelf()
                    } else {
                        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification(session))
                    }
                }
        }
        // Wall-clock ticks while the process is awake; the exact alarm covers deep sleep.
        lifecycleScope.launch {
            val engine = graph.engine
            while (true) {
                val s = engine.session.value
                val now = graph.clock.now()
                val wait = if (s?.status == SessionStatus.RUNNING) {
                    s.segmentEndsAt?.let { (it - now).coerceIn(50L, 1_000L) } ?: 1_000L
                } else 1_000L
                delay(wait)
                if (engine.session.value?.status == SessionStatus.RUNNING) engine.dispatch(SessionEvent.Tick(graph.clock.now()))
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        if (graph.engine.session.value == null && graph.isReady) stopSelf()
        return START_STICKY
    }

    private fun ensureChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, getString(R.string.notif_channel_name), NotificationManager.IMPORTANCE_LOW),
            )
        }
    }

    private fun statusText(s: WorkoutSession?): String {
        if (s == null) return getString(R.string.notif_title)
        val n = s.stepCount
        val i = s.currentIndex + 1
        return if (s.status == SessionStatus.PAUSED) getString(R.string.notif_paused, i, n)
        else getString(R.string.notif_running, getString(paceLabelRes(s.currentStep?.paceKind)), i, n)
    }

    private fun buildNotification(s: WorkoutSession?): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = statusText(s)
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_konatus)
            .setContentTitle(getString(R.string.notif_title))
            .setContentText(text)
            .setCategory(NotificationCompat.CATEGORY_WORKOUT)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(open)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        runCatching {
            OngoingActivity.Builder(applicationContext, NOTIFICATION_ID, builder)
                .setStaticIcon(R.drawable.ic_stat_konatus)
                .setTouchIntent(open)
                .setCategory(NotificationCompat.CATEGORY_WORKOUT)
                .setStatus(Status.Builder().addTemplate(text).build())
                .build()
                .apply(applicationContext)
        }.onFailure { android.util.Log.w(TAG, "ongoing activity: $it") }
        return builder.build()
    }

    companion object {
        private const val CHANNEL_ID = "konatus_workout"
        private const val NOTIFICATION_ID = 7001

        /** Safe from any context: background-start restrictions are logged, not thrown. */
        fun start(context: Context, log: (String) -> Unit = { android.util.Log.w(TAG, it) }) {
            runCatching { ContextCompat.startForegroundService(context, Intent(context, WorkoutService::class.java)) }
                .onFailure { log("cannot start WorkoutService: $it") }
        }
    }
}
