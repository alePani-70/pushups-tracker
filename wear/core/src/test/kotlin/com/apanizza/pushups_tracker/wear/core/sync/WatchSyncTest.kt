package com.apanizza.pushups_tracker.wear.core.sync

import com.apanizza.pushups_tracker.wear.core.FakeClock
import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.AckResult
import com.apanizza.pushups_tracker.wear.core.payload
import com.apanizza.pushups_tracker.wear.core.reducer
import com.apanizza.pushups_tracker.wear.core.session.SessionEvent
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

class WatchSyncTest {
    private val w1 = payload("walk:60", "jog:60", rev = 100)
    private val w2 = payload("walk:60", "jog:90", rev = 200).copy(workoutId = "slot-413-w3d2")
    private val clock = FakeClock()
    private val r = reducer(clock)

    private fun running(p: com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload) =
        r.reduce(WorkoutSession.ready(p), SessionEvent.Start).state

    @Test fun `first workout is accepted`() {
        val (s, d) = WatchSync.onWorkoutReceived(WatchSnapshot.EMPTY, w1, 5)
        assertEquals(WorkoutDecision.Accepted, d)
        assertEquals(w1, s.current!!.payload)
        assertEquals(5, s.current!!.receivedAt)
        assertNull(s.current!!.completedSessionId)
    }

    @Test fun `older or equal rev is ignored`() {
        val s1 = WatchSync.onWorkoutReceived(WatchSnapshot.EMPTY, w2, 1).first
        val (s2, d) = WatchSync.onWorkoutReceived(s1, w1, 2)
        assertEquals(WorkoutDecision.IgnoredStale, d)
        assertEquals(s1, s2)
        assertEquals(WorkoutDecision.IgnoredStale, WatchSync.onWorkoutReceived(s1, w2, 3).second)
    }

    @Test fun `invalid payloads are rejected and change nothing`() {
        val bad = w1.copy(rev = 999, steps = emptyList())
        val (s, d) = WatchSync.onWorkoutReceived(WatchSnapshot.EMPTY, bad, 1)
        assertIs<WorkoutDecision.Rejected>(d)
        assertEquals(WatchSnapshot.EMPTY, s)
    }

    @Test fun `gate and none replace the current workout`() {
        val s1 = WatchSync.onWorkoutReceived(WatchSnapshot.EMPTY, w1, 1).first
        val gate = com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload(rev = 300, kind = "gate")
        val (s2, d) = WatchSync.onWorkoutReceived(s1, gate, 2)
        assertEquals(WorkoutDecision.Accepted, d)
        assertEquals("gate", s2.current!!.payload.kind)
    }

    @Test fun `a new workout during an active session is deferred, not applied`() {
        val active = running(w1)
        val s0 = WatchSnapshot(current = StoredWorkout(w1, 1), active = active)
        val (s1, d) = WatchSync.onWorkoutReceived(s0, w2, 2)
        assertEquals(WorkoutDecision.Deferred, d)
        assertEquals(w1, s1.current!!.payload)
        assertEquals(w2, s1.deferred!!.payload)
        assertEquals(active, s1.active)
        // A second, even newer push replaces the deferred one; a stale one does not.
        val w3 = w2.copy(rev = 300)
        assertEquals(WorkoutDecision.Deferred, WatchSync.onWorkoutReceived(s1, w3, 3).second)
        assertEquals(WorkoutDecision.IgnoredStale, WatchSync.onWorkoutReceived(s1, w2.copy(rev = 150), 3).second)
    }

    @Test fun `finish is one atomic change - outbox, active cleared, workout marked done`() {
        val active = running(w1)
        val s0 = WatchSnapshot(current = StoredWorkout(w1, 1), active = active)
        val s1 = WatchSync.onFinished(s0, active, "{json}", 10)
        assertNull(s1.active)
        assertEquals(active.sessionId, s1.current!!.completedSessionId)
        val e = s1.outbox.single()
        assertEquals(active.sessionId, e.sessionId)
        assertEquals(OutboxState.PENDING, e.state)
        assertEquals("{json}", e.resultJson)
        assertEquals(100, e.workoutRev)
    }

    @Test fun `finish promotes a deferred workout`() {
        val active = running(w1)
        val s0 = WatchSnapshot(current = StoredWorkout(w1, 1), deferred = StoredWorkout(w2, 2), active = active)
        val s1 = WatchSync.onFinished(s0, active, "{}", 10)
        assertEquals(w2, s1.current!!.payload)
        assertNull(s1.current!!.completedSessionId)
        assertNull(s1.deferred)
        assertEquals(1, s1.outbox.size, "the result still waits for its ack")
    }

    @Test fun `not today keeps the workout, or promotes a deferred one`() {
        val active = running(w1)
        val s0 = WatchSnapshot(current = StoredWorkout(w1, 1), active = active)
        val kept = WatchSync.onCancelledNotToday(s0)
        assertNull(kept.active)
        assertEquals(w1, kept.current!!.payload)
        assertTrue(kept.outbox.isEmpty())
        val promoted = WatchSync.onCancelledNotToday(s0.copy(deferred = StoredWorkout(w2, 2)))
        assertEquals(w2, promoted.current!!.payload)
        assertNull(promoted.deferred)
    }

    private fun finishedSnapshot(): Pair<WatchSnapshot, String> {
        val active = running(w1)
        val s = WatchSync.onFinished(WatchSnapshot(current = StoredWorkout(w1, 1), active = active), active, "{}", 10)
        return s to active.sessionId
    }

    @Test fun `ack received then applied, with deletions only for terminal outcomes`() {
        val (s0, id) = finishedSnapshot()
        val a1 = WatchSync.onAck(s0, AckPayload(results = listOf(AckResult(id, "received"))), 20)
        assertEquals(OutboxState.RECEIVED, a1.snapshot.outbox.single().state)
        assertTrue(a1.deleteResultItems.isEmpty())
        val a2 = WatchSync.onAck(a1.snapshot, AckPayload(results = listOf(AckResult(id, "applied"))), 30)
        assertEquals(OutboxState.APPLIED, a2.snapshot.outbox.single().state, "kept while the completed workout is shown")
        assertEquals(listOf(id), a2.deleteResultItems)
        assertEquals(w1, a2.snapshot.current!!.payload, "no newer rev yet: the finished workout stays")
    }

    @Test fun `terminal ack with a newer workoutRev drops the finished workout`() {
        val (s0, id) = finishedSnapshot()
        val a = WatchSync.onAck(s0, AckPayload(workoutRev = 200, results = listOf(AckResult(id, "applied"))), 30)
        assertNull(a.snapshot.current)
        assertTrue(a.snapshot.outbox.isEmpty())
    }

    @Test fun `newer workoutRev without a terminal ack keeps the finished workout`() {
        val (s0, id) = finishedSnapshot()
        val a = WatchSync.onAck(s0, AckPayload(workoutRev = 200, results = listOf(AckResult(id, "received"))), 30)
        assertEquals(w1, a.snapshot.current!!.payload)
        assertEquals(OutboxState.RECEIVED, a.snapshot.outbox.single().state)
    }

    @Test fun `ack never drops a workout that was not finished`() {
        val s0 = WatchSnapshot(current = StoredWorkout(w1, 1))
        val a = WatchSync.onAck(s0, AckPayload(workoutRev = 999), 30)
        assertEquals(s0, a.snapshot)
    }

    @Test fun `the next workout replaces the finished one, keeping an unconfirmed result`() {
        val (s0, id) = finishedSnapshot()
        val (s1, d) = WatchSync.onWorkoutReceived(s0, w2, 40)
        assertEquals(WorkoutDecision.Accepted, d)
        assertEquals(w2, s1.current!!.payload)
        assertEquals(id, s1.outbox.single().sessionId, "still pending: kept until acked")
        val a = WatchSync.onAck(s1, AckPayload(results = listOf(AckResult(id, "duplicate"))), 50)
        assertTrue(a.snapshot.outbox.isEmpty(), "settled and no longer shown -> pruned")
        assertEquals(listOf(id), a.deleteResultItems)
    }

    @Test fun `acks for unknown sessions are ignored`() {
        val (s0, _) = finishedSnapshot()
        val a = WatchSync.onAck(s0, AckPayload(results = listOf(AckResult("nope", "applied"))), 1)
        assertEquals(s0, a.snapshot)
        assertTrue(a.deleteResultItems.isEmpty())
    }
}
