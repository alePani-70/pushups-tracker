package com.apanizza.pushups_tracker.wear.core.sync

import com.apanizza.pushups_tracker.wear.core.FakeClock
import com.apanizza.pushups_tracker.wear.core.FakeTransport
import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.AckResult
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.payload
import com.apanizza.pushups_tracker.wear.core.reducer
import com.apanizza.pushups_tracker.wear.core.session.SessionEffect
import com.apanizza.pushups_tracker.wear.core.session.SessionEvent
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class WatchRepositoryTest {
    private val clock = FakeClock()
    private val store = InMemoryWatchStore()
    private val transport = FakeTransport()
    private val repo = WatchRepository(store, transport, clock)
    private val r = reducer(clock)
    private val w1 = payload("walk:60", "jog:60", rev = 100)

    private suspend fun finishOne(): Pair<WorkoutSession, SessionResult> {
        repo.onWorkoutReceived(w1)
        var s = r.reduce(WorkoutSession.ready(w1), SessionEvent.Start).state
        repo.saveActive(s)
        val t = r.reduce(s, SessionEvent.Tick(clock.now + 120_000))
        s = t.state
        val result = t.effects.filterIsInstance<SessionEffect.Finish>().single().result
        repo.finish(s, result)
        return s to result
    }

    @Test fun `finish persists atomically and puts the result DataItem`() = runTest {
        val (s, result) = finishOne()
        val snap = store.snapshot
        assertNull(snap.active)
        assertEquals(s.sessionId, snap.current!!.completedSessionId)
        val e = snap.outbox.single()
        assertEquals(OutboxState.SENT, e.state)
        assertEquals(1, e.attempts)
        val (id, json) = transport.puts.single()
        assertEquals(s.sessionId, id)
        assertEquals(result, KonatusJson.decodeFromString(SessionResult.serializer(), json))
        assertEquals(snap, repo.state.value)
    }

    @Test fun `a failed put keeps the result pending and syncNow retries it`() = runTest {
        transport.failPuts = true
        val (s, _) = finishOne()
        val e = store.snapshot.outbox.single()
        assertEquals(OutboxState.PENDING, e.state)
        assertEquals(1, e.attempts)
        assertTrue(e.lastError!!.contains("data layer down"))
        assertEquals(s.sessionId, store.snapshot.current!!.completedSessionId, "the result is safe locally")

        transport.failPuts = false
        repo.syncNow()
        assertEquals(OutboxState.SENT, store.snapshot.outbox.single().state)
        assertEquals(2, store.snapshot.outbox.single().attempts)
        assertEquals(1, transport.syncRequests)
    }

    @Test fun `terminal ack deletes the result DataItem then the next workout replaces everything`() = runTest {
        val (s, _) = finishOne()
        repo.onAck(AckPayload(results = listOf(AckResult(s.sessionId, "applied"))))
        assertEquals(listOf(s.sessionId), transport.deletes)
        assertEquals(OutboxState.APPLIED, store.snapshot.outbox.single().state)
        val w2 = payload("walk:60", rev = 200)
        assertEquals(WorkoutDecision.Accepted, repo.onWorkoutReceived(w2))
        assertEquals(w2, store.snapshot.current!!.payload)
        assertTrue(store.snapshot.outbox.isEmpty())
    }

    @Test fun `received ack does not delete the DataItem nor re-send`() = runTest {
        val (s, _) = finishOne()
        repo.onAck(AckPayload(results = listOf(AckResult(s.sessionId, "received"))))
        assertTrue(transport.deletes.isEmpty())
        repo.sendPending()
        assertEquals(1, transport.puts.size)
    }

    @Test fun `syncNow pulls the workout and ack already in the Data Layer`() = runTest {
        val (s, _) = finishOne()
        transport.workout = payload("walk:30", rev = 300)
        transport.ack = AckPayload(workoutRev = 300, results = listOf(AckResult(s.sessionId, "applied")))
        repo.syncNow()
        assertEquals(300, store.snapshot.current!!.rev)
        assertTrue(store.snapshot.outbox.isEmpty())
        assertEquals(listOf(s.sessionId), transport.deletes)
    }

    @Test fun `syncNow without phone keeps everything local`() = runTest {
        transport.phoneReachable = false
        repo.syncNow()
        assertEquals(WatchSnapshot.EMPTY, store.snapshot)
        assertEquals(1, transport.syncRequests)
    }

    @Test fun `load exposes the persisted snapshot after a restart`() = runTest {
        finishOne()
        val restarted = WatchRepository(store, transport, clock)
        assertEquals(WatchSnapshot.EMPTY, restarted.state.value)
        restarted.load()
        assertEquals(store.snapshot, restarted.state.value)
    }

    @Test fun `stale workout is ignored`() = runTest {
        repo.onWorkoutReceived(w1)
        assertEquals(WorkoutDecision.IgnoredStale, repo.onWorkoutReceived(w1.copy(rev = 50)))
        assertEquals(100, store.snapshot.current!!.rev)
    }
}
