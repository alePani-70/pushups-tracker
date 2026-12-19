package com.apanizza.pushups_tracker.wear.core.sync

import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.session.Clock
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Watch-side source of truth: persists through [WatchStore] (atomic) and talks to the phone
 * through [SyncTransport]. Transport failures never lose data: the outbox entry stays
 * PENDING and is re-put on the next [syncNow].
 */
class WatchRepository(
    private val store: WatchStore,
    private val transport: SyncTransport,
    private val clock: Clock = Clock.System,
    private val log: (String) -> Unit = {},
) {
    private val mutex = Mutex()
    private val _state = MutableStateFlow(WatchSnapshot.EMPTY)
    val state: StateFlow<WatchSnapshot> = _state.asStateFlow()

    suspend fun load(): WatchSnapshot = mutex.withLock { store.read().also { _state.value = it } }

    private suspend fun commit(transform: (WatchSnapshot) -> WatchSnapshot): WatchSnapshot =
        store.update(transform).also { _state.value = it }

    suspend fun onWorkoutReceived(payload: WorkoutPayload): WorkoutDecision = mutex.withLock {
        var decision: WorkoutDecision = WorkoutDecision.IgnoredStale
        commit { s -> WatchSync.onWorkoutReceived(s, payload, clock.now()).also { decision = it.second }.first }
        log("workout rev=${payload.rev} id=${payload.workoutId} -> $decision")
        decision
    }

    suspend fun onAck(ack: AckPayload) {
        val deletions = mutex.withLock {
            var out: List<String> = emptyList()
            commit { s -> WatchSync.onAck(s, ack, clock.now()).also { out = it.deleteResultItems }.snapshot }
            out
        }
        for (id in deletions) runCatching { transport.deleteResult(id) }.onFailure { log("deleteResult $id: $it") }
    }

    suspend fun saveActive(session: WorkoutSession) {
        mutex.withLock { commit { WatchSync.onActiveSaved(it, session) } }
    }

    suspend fun cancelNotToday() {
        mutex.withLock { commit { WatchSync.onCancelledNotToday(it) } }
    }

    /** Atomic finish transaction, then (unless [send] is false) a best-effort send. */
    suspend fun finish(session: WorkoutSession, result: SessionResult, send: Boolean = true) {
        val json = KonatusJson.encodeToString(SessionResult.serializer(), result)
        mutex.withLock { commit { WatchSync.onFinished(it, session, json, clock.now()) } }
        if (send) sendPending()
    }

    /** Re-put every result that the phone has not confirmed yet. */
    suspend fun sendPending() {
        val toSend = mutex.withLock { _state.value.outbox.filter(OutboxMachine::needsSend) }
        for (e in toSend) {
            val outcome = runCatching { transport.putResult(e.sessionId, e.resultJson) }
            outcome.exceptionOrNull()?.let { log("putResult ${e.sessionId}: $it") }
            mutex.withLock {
                commit { s ->
                    s.copy(outbox = s.outbox.map {
                        if (it.sessionId == e.sessionId) OutboxMachine.onSendAttempt(it, outcome.isSuccess, clock.now(), outcome.exceptionOrNull()?.message) else it
                    })
                }
            }
        }
    }

    /**
     * Launch / reconnection: pull the latest workout and ack the Data Layer already holds,
     * ask the phone to republish, and re-put pending results.
     */
    suspend fun syncNow() {
        runCatching { transport.fetchWorkout() }.getOrNull()?.let { onWorkoutReceived(it) }
        runCatching { transport.fetchAck() }.getOrNull()?.let { onAck(it) }
        sendPending()
        val reached = runCatching { transport.requestSync() }.getOrDefault(false)
        log("sync-request reached phone: $reached")
    }
}
