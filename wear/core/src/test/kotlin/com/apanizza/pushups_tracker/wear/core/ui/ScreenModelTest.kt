package com.apanizza.pushups_tracker.wear.core.ui

import com.apanizza.pushups_tracker.wear.core.FakeClock
import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.AckResult
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.payload
import com.apanizza.pushups_tracker.wear.core.reducer
import com.apanizza.pushups_tracker.wear.core.session.SessionEffect
import com.apanizza.pushups_tracker.wear.core.session.SessionEvent
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import com.apanizza.pushups_tracker.wear.core.sync.OutboxState
import com.apanizza.pushups_tracker.wear.core.sync.StoredWorkout
import com.apanizza.pushups_tracker.wear.core.sync.WatchSnapshot
import com.apanizza.pushups_tracker.wear.core.sync.WatchSync
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs

class ScreenModelTest {
    private val clock = FakeClock()
    private val r = reducer(clock)
    private val w = payload("walk:60", "jog:60", rev = 100)

    private fun finish(): Triple<WatchSnapshot, WorkoutSession, SessionResult> {
        val s = r.reduce(WorkoutSession.ready(w), SessionEvent.Start).state
        val skipped = r.reduce(s, SessionEvent.Skip).state
        val t = r.reduce(skipped, SessionEvent.Tick(clock.now + 60_000))
        val res = t.effects.filterIsInstance<SessionEffect.Finish>().single().result
        val snap = WatchSync.onFinished(WatchSnapshot(current = StoredWorkout(w, 1), active = s), t.state, KonatusJson.encodeToString(SessionResult.serializer(), res), 5)
        return Triple(snap, t.state, res)
    }

    @Test fun `loading until the store is read`() {
        assertEquals(WatchScreen.Loading, ScreenModel.derive(false, WatchSnapshot.EMPTY, null, null, false))
    }

    @Test fun `empty, gate and ready`() {
        assertEquals(WatchScreen.Empty(EmptyKind.NO_WORKOUT), ScreenModel.derive(true, WatchSnapshot.EMPTY, null, null, false))
        val gate = WatchSnapshot(current = StoredWorkout(WorkoutPayload(rev = 2, kind = "gate"), 1))
        assertEquals(WatchScreen.Empty(EmptyKind.GATE), ScreenModel.derive(true, gate, null, null, false))
        val none = WatchSnapshot(current = StoredWorkout(WorkoutPayload(rev = 2, kind = "none"), 1))
        assertEquals(WatchScreen.Empty(EmptyKind.NO_WORKOUT), ScreenModel.derive(true, none, null, null, false))
        val ready = WatchSnapshot(current = StoredWorkout(w, 1))
        assertEquals(WatchScreen.Ready(w), ScreenModel.derive(true, ready, null, null, false))
    }

    @Test fun `active session wins, with the cancel overlay flag`() {
        val s = r.reduce(WorkoutSession.ready(w), SessionEvent.Start).state
        val screen = ScreenModel.derive(true, WatchSnapshot(current = StoredWorkout(w, 1)), s, null, true)
        assertEquals(WatchScreen.Active(s, true), screen)
    }

    @Test fun `complete screen after finishing shows summary and sync state`() {
        val (snap, _, res) = finish()
        val screen = ScreenModel.derive(true, snap, null, res, false)
        assertIs<WatchScreen.Complete>(screen)
        assertEquals(1, screen.summary.completedIntervals)
        assertEquals(2, screen.summary.totalIntervals)
        assertEquals(60, screen.summary.totalSeconds)
        assertEquals(SyncStatus.SYNCING, screen.sync)
        assertEquals(false, screen.hasNextWorkout)
        // Same screen after a restart (no in-memory result): rebuilt from the outbox.
        assertEquals(screen, ScreenModel.derive(true, snap, null, null, false))
    }

    @Test fun `sync status follows acks and a new workout offers Next`() {
        val (snap, s, res) = finish()
        val acked = WatchSync.onAck(snap, AckPayload(results = listOf(AckResult(s.sessionId, "applied"))), 9).snapshot
        assertEquals(SyncStatus.APPLIED, (ScreenModel.derive(true, acked, null, null, false) as WatchScreen.Complete).sync)
        val next = WatchSync.onWorkoutReceived(acked, payload("walk:30", rev = 200), 10).first
        assertEquals(WatchScreen.Ready(next.current!!.payload), ScreenModel.derive(true, next, null, null, false))
        val withJustFinished = ScreenModel.derive(true, next, null, res, false)
        assertIs<WatchScreen.Complete>(withJustFinished)
        assertEquals(true, withJustFinished.hasNextWorkout)
    }

    @Test fun `status mapping`() {
        assertEquals(SyncStatus.SYNCING, ScreenModel.syncStatusOf(OutboxState.PENDING))
        assertEquals(SyncStatus.SYNCING, ScreenModel.syncStatusOf(OutboxState.SENT))
        assertEquals(SyncStatus.DELIVERED, ScreenModel.syncStatusOf(OutboxState.RECEIVED))
        assertEquals(SyncStatus.RECORDED_ONLY, ScreenModel.syncStatusOf(OutboxState.RECORDED_ONLY))
        assertEquals(SyncStatus.REJECTED, ScreenModel.syncStatusOf(OutboxState.REJECTED))
        assertEquals(SyncStatus.APPLIED, ScreenModel.syncStatusOf(OutboxState.DUPLICATE))
    }
}
