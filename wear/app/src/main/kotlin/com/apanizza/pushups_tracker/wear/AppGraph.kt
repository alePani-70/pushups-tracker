package com.apanizza.pushups_tracker.wear

import android.app.Application
import android.util.Log
import com.apanizza.pushups_tracker.wear.core.session.Clock
import com.apanizza.pushups_tracker.wear.core.session.IdGenerator
import com.apanizza.pushups_tracker.wear.core.session.SessionEngine
import com.apanizza.pushups_tracker.wear.core.session.SessionReducer
import com.apanizza.pushups_tracker.wear.core.sync.WatchRepository
import com.apanizza.pushups_tracker.wear.data.KonatusDatabase
import com.apanizza.pushups_tracker.wear.data.RoomWatchStore
import com.apanizza.pushups_tracker.wear.platform.AndroidSessionPlatform
import com.apanizza.pushups_tracker.wear.platform.Haptics
import com.apanizza.pushups_tracker.wear.platform.SegmentAlarmScheduler
import com.apanizza.pushups_tracker.wear.service.WorkoutService
import com.apanizza.pushups_tracker.wear.sync.DataLayerTransport
import com.apanizza.pushups_tracker.wear.voice.AndroidVoicePlayer
import com.apanizza.pushups_tracker.wear.voice.VoiceIndex
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.time.ZoneId

const val TAG = "KonatusWatch"

/** Hand-wired singletons (one process, tiny graph: no DI framework needed). */
class AppGraph(private val app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    val clock: Clock = Clock.System
    private val log: (String) -> Unit = { Log.i(TAG, it) }

    val database: KonatusDatabase = KonatusDatabase.build(app)
    val store = RoomWatchStore(database, log)
    val transport = DataLayerTransport(app, log)
    val repository = WatchRepository(store, transport, clock, log)

    val voiceIndex: VoiceIndex by lazy { VoiceIndex.load(app.assets, log) }
    val voicePlayer = AndroidVoicePlayer(app, { voiceIndex }, log)
    val alarms = SegmentAlarmScheduler(app, log)
    val haptics = Haptics(app)

    val engine = SessionEngine(
        reducer = SessionReducer(
            clock = clock,
            ids = IdGenerator.Uuid,
            zone = ZoneId.systemDefault(),
            watchAppVersion = BuildConfig.WATCH_APP_VERSION,
        ),
        repository = repository,
        platform = AndroidSessionPlatform(alarms, voicePlayer, haptics),
        clock = clock,
        log = log,
        backgroundScope = scope,
    )

    private val ready = CompletableDeferred<Unit>()
    val isReady: Boolean get() = ready.isCompleted

    suspend fun awaitReady() = ready.await()

    /** Load the store, restore an active session with catch-up, then sync with the phone. */
    fun bootstrap() {
        scope.launch {
            runCatching { repository.load() }.onFailure { log("load failed: $it") }
            runCatching { engine.restore() }.onFailure { log("restore failed: $it") }
            ready.complete(Unit)
            runCatching { repository.syncNow() }.onFailure { log("sync failed: $it") }
        }
        // Keep the foreground service alive exactly while a session is active.
        scope.launch {
            engine.session.map { it != null }.distinctUntilChanged().collect { active ->
                if (active) WorkoutService.start(app, log)
            }
        }
    }
}
