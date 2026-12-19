package com.apanizza.pushups_tracker.wear.core.session

import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.sync.WatchRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Platform side of the session effects (alarms, audio, vibration). */
interface SessionPlatform {
    fun scheduleAlarm(at: Long)
    fun cancelAlarms()
    fun playVoice(key: String?, reason: VoiceReason)
    fun stopVoice()
    fun haptic(kind: HapticKind)
}

/**
 * Serialises events into [SessionReducer] and executes its effects in order. The active
 * session (RUNNING/PAUSED) is exposed as [session]; null when none is active.
 */
class SessionEngine(
    private val reducer: SessionReducer,
    private val repository: WatchRepository,
    private val platform: SessionPlatform,
    private val clock: Clock = Clock.System,
    private val log: (String) -> Unit = {},
    /**
     * When set, the result is handed to the Data Layer here instead of inside the engine
     * lock, so a slow `putDataItem` never delays the next event. Tests leave it null.
     */
    private val backgroundScope: CoroutineScope? = null,
) {
    private val mutex = Mutex()
    private val _session = MutableStateFlow<WorkoutSession?>(null)
    val session: StateFlow<WorkoutSession?> = _session.asStateFlow()

    private val _lastFinished = MutableStateFlow<SessionResult?>(null)
    /** Result of the session finished in this process (drives the Complete screen). */
    val lastFinished: StateFlow<SessionResult?> = _lastFinished.asStateFlow()

    fun dismissFinished() { _lastFinished.value = null }

    /** Starts the current workout if it is runnable and nothing is active. */
    suspend fun start(): Boolean = mutex.withLock {
        if (_session.value != null) return@withLock false
        val current = repository.state.value.current ?: return@withLock false
        if (current.completedSessionId != null || !current.payload.isRunnable) return@withLock false
        _lastFinished.value = null
        apply(WorkoutSession.ready(current.payload), SessionEvent.Start)
        true
    }

    suspend fun dispatch(event: SessionEvent) = mutex.withLock {
        val cur = _session.value ?: return@withLock
        apply(cur, event)
    }

    /** Restore the persisted active session with wall-clock catch-up (launch, boot, alarm). */
    suspend fun restore(now: Long = clock.now()) = mutex.withLock {
        if (_session.value != null) {
            apply(_session.value!!, SessionEvent.Tick(now))
            return@withLock
        }
        val persisted = repository.state.value.active ?: return@withLock
        if (!persisted.isActive) return@withLock
        _session.value = persisted
        apply(persisted, SessionEvent.Restore(now))
    }

    private suspend fun apply(from: WorkoutSession, event: SessionEvent) {
        val t = reducer.reduce(from, event)
        if (t.state == from && t.effects.isEmpty()) return
        _session.value = t.state.takeIf { it.isActive }
        for (effect in t.effects) {
            runCatching { execute(t.state, effect) }.onFailure { log("effect $effect failed: $it") }
        }
    }

    private suspend fun execute(state: WorkoutSession, effect: SessionEffect) {
        when (effect) {
            SessionEffect.PersistActive -> if (state.isActive) repository.saveActive(state)
            SessionEffect.ClearActive -> repository.cancelNotToday()
            is SessionEffect.ScheduleAlarm -> platform.scheduleAlarm(effect.at)
            SessionEffect.CancelAlarms -> platform.cancelAlarms()
            is SessionEffect.PlayVoice -> platform.playVoice(effect.key, effect.reason)
            SessionEffect.StopVoice -> platform.stopVoice()
            is SessionEffect.Haptic -> platform.haptic(effect.kind)
            is SessionEffect.Finish -> {
                _lastFinished.value = effect.result
                val scope = backgroundScope
                if (scope == null) repository.finish(state, effect.result)
                else {
                    repository.finish(state, effect.result, send = false)
                    scope.launch { runCatching { repository.sendPending() }.onFailure { log("sendPending failed: $it") } }
                }
            }
        }
    }
}
