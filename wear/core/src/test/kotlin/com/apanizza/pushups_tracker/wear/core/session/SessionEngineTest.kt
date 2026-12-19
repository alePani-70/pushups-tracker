package com.apanizza.pushups_tracker.wear.core.session

import com.apanizza.pushups_tracker.wear.core.FakeClock
import com.apanizza.pushups_tracker.wear.core.FakeTransport
import com.apanizza.pushups_tracker.wear.core.SeqIds
import com.apanizza.pushups_tracker.wear.core.T0
import com.apanizza.pushups_tracker.wear.core.payload
import com.apanizza.pushups_tracker.wear.core.reducer
import com.apanizza.pushups_tracker.wear.core.sync.InMemoryWatchStore
import com.apanizza.pushups_tracker.wear.core.sync.OutboxState
import com.apanizza.pushups_tracker.wear.core.sync.WatchRepository
import com.apanizza.pushups_tracker.wear.core.sync.WatchSnapshot
import com.apanizza.pushups_tracker.wear.core.sync.WatchStore
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class RecordingPlatform : SessionPlatform {
    val log = mutableListOf<String>()
    override fun scheduleAlarm(at: Long) { log += "alarm@$at" }
    override fun cancelAlarms() { log += "cancelAlarms" }
    override fun playVoice(key: String?, reason: VoiceReason) { log += "voice:$key" }
    override fun stopVoice() { log += "stopVoice" }
    override fun haptic(kind: HapticKind) { log += "haptic:$kind" }
    val voices get() = log.filter { it.startsWith("voice:") }
}

class SessionEngineTest {
    private val clock = FakeClock()
    private val store = InMemoryWatchStore()
    private val transport = FakeTransport()
    private val ids = SeqIds()
    private val w = payload("walk:60", "jog:60", "walk:60", rev = 100)

    private fun newEngine(platform: SessionPlatform = RecordingPlatform()): Pair<SessionEngine, WatchRepository> {
        val repo = WatchRepository(store, transport, clock)
        return SessionEngine(reducer(clock, ids), repo, platform, clock) to repo
    }

    @Test fun `full workout - start, auto-advance, complete, outbox and voice`() = runTest {
        val platform = RecordingPlatform()
        val (engine, repo) = newEngine(platform)
        repo.onWorkoutReceived(w)
        assertTrue(engine.start())
        val s = engine.session.value!!
        assertEquals(SessionStatus.RUNNING, s.status)
        assertEquals(s, store.snapshot.active, "active session persisted on start")
        assertEquals(listOf("voice:couch_to_5k|3|0|0|0"), platform.voices)
        assertTrue("alarm@${T0 + 60_000}" in platform.log)

        engine.dispatch(SessionEvent.Tick(T0 + 60_000))
        assertEquals(1, engine.session.value!!.currentIndex)
        assertEquals(1, store.snapshot.active!!.currentIndex)

        engine.dispatch(SessionEvent.Tick(T0 + 180_000))
        assertNull(engine.session.value)
        assertNull(store.snapshot.active)
        assertEquals(s.sessionId, store.snapshot.current!!.completedSessionId)
        assertEquals(OutboxState.SENT, store.snapshot.outbox.single().state)
        assertNotNull(engine.lastFinished.value)
        assertEquals("voice:fixed|complete", platform.voices.last())
        assertFalse(engine.start(), "a finished workout cannot be started again")
    }

    @Test fun `start needs a runnable, unfinished workout`() = runTest {
        val (engine, repo) = newEngine()
        assertFalse(engine.start())
        repo.onWorkoutReceived(com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload(rev = 5, kind = "gate"))
        assertFalse(engine.start())
    }

    @Test fun `process death mid-run - a new engine restores with catch-up`() = runTest {
        val (engine, repo) = newEngine()
        repo.onWorkoutReceived(w)
        engine.start()
        clock.advanceSec(30)
        engine.dispatch(SessionEvent.Pause)
        clock.advanceSec(10)
        engine.dispatch(SessionEvent.Resume)

        // Kill: only the store survives.
        val platform2 = RecordingPlatform()
        val (engine2, repo2) = newEngine(platform2)
        repo2.load()
        engine2.restore(now = T0 + 40_000 + 60_000 + 5_000) // seg0 ended at T0+70s, seg1 at T0+130s -> in seg 2? no: 105 s -> seg1
        val s = engine2.session.value!!
        assertEquals(1, s.currentIndex)
        assertEquals(T0 + 70_000, s.segmentStartedAt)
        assertEquals(listOf("voice:couch_to_5k|3|0|0|1"), platform2.voices)
        assertTrue("alarm@${T0 + 130_000}" in platform2.log)
    }

    @Test fun `restore of a paused session stays paused and silent`() = runTest {
        val (engine, repo) = newEngine()
        repo.onWorkoutReceived(w)
        engine.start()
        clock.advanceSec(20)
        engine.dispatch(SessionEvent.Pause)
        val platform2 = RecordingPlatform()
        val (engine2, repo2) = newEngine(platform2)
        repo2.load()
        engine2.restore(now = T0 + 999_999)
        assertEquals(SessionStatus.PAUSED, engine2.session.value!!.status)
        assertTrue(platform2.voices.isEmpty())
    }

    @Test fun `not today clears the active session and leaves the workout ready`() = runTest {
        val platform = RecordingPlatform()
        val (engine, repo) = newEngine(platform)
        repo.onWorkoutReceived(w)
        engine.start()
        engine.dispatch(SessionEvent.Pause)
        engine.dispatch(SessionEvent.CancelConfirmed(CancelChoice.NOT_TODAY))
        assertNull(engine.session.value)
        assertNull(store.snapshot.active)
        assertTrue(store.snapshot.outbox.isEmpty())
        assertNull(store.snapshot.current!!.completedSessionId)
        assertTrue(transport.puts.isEmpty())
        assertTrue(engine.start(), "the same workout can be started again")
    }

    @Test fun `start over keeps a running session with a fresh id`() = runTest {
        val (engine, repo) = newEngine()
        repo.onWorkoutReceived(w)
        engine.start()
        val first = engine.session.value!!.sessionId
        engine.dispatch(SessionEvent.Pause)
        engine.dispatch(SessionEvent.CancelConfirmed(CancelChoice.START_OVER))
        val s = engine.session.value!!
        assertEquals(SessionStatus.RUNNING, s.status)
        assertTrue(s.sessionId != first)
        assertEquals(s, store.snapshot.active)
    }

    @Test fun `a workout pushed mid-session is applied after finishing`() = runTest {
        val (engine, repo) = newEngine()
        repo.onWorkoutReceived(w)
        engine.start()
        val next = payload("walk:30", rev = 200)
        repo.onWorkoutReceived(next)
        assertEquals(100, store.snapshot.current!!.rev, "running workout untouched")
        engine.dispatch(SessionEvent.Tick(T0 + 1_000_000))
        assertEquals(200, store.snapshot.current!!.rev)
        assertEquals(1, store.snapshot.outbox.size)
    }

    @Test fun `first timed transition plays the jog cue before persisting the session`() = runTest {
        val events = mutableListOf<String>()
        val platform = object : SessionPlatform {
            override fun scheduleAlarm(at: Long) { events += "alarm@$at" }
            override fun cancelAlarms() { events += "cancelAlarms" }
            override fun playVoice(key: String?, reason: VoiceReason) { events += "voice:$key" }
            override fun stopVoice() { events += "stopVoice" }
            override fun haptic(kind: HapticKind) { events += "haptic:$kind" }
        }
        val inner = InMemoryWatchStore()
        val loggedStore = object : WatchStore {
            override suspend fun read(): WatchSnapshot = inner.read()
            override suspend fun update(transform: (WatchSnapshot) -> WatchSnapshot): WatchSnapshot =
                inner.update(transform).also { events += "persist" }
        }
        val repo = WatchRepository(loggedStore, transport, clock)
        val engine = SessionEngine(reducer(clock, ids), repo, platform, clock)
        repo.onWorkoutReceived(payload("walk:300", "jog:60", "walk:60", rev = 100))
        engine.start()
        events.clear()

        engine.dispatch(SessionEvent.Tick(T0 + 300_000 + 250))

        val s = engine.session.value!!
        assertEquals(1, s.currentIndex)
        assertEquals("couch_to_5k|3|0|0|1", s.currentStep?.voiceKey)
        val voice = events.indexOf("voice:couch_to_5k|3|0|0|1")
        val persist = events.indexOf("persist")
        assertTrue(voice >= 0, "transition voice effect missing: $events")
        assertTrue(persist > voice, "voice must start before the DB write: $events")
    }
}
