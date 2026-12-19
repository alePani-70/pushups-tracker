package com.apanizza.pushups_tracker.wear.core.session

import com.apanizza.pushups_tracker.wear.core.FakeClock
import com.apanizza.pushups_tracker.wear.core.SeqIds
import com.apanizza.pushups_tracker.wear.core.T0
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.KonatusProtocol
import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.payload
import com.apanizza.pushups_tracker.wear.core.reducer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class SessionReducerTest {

    private val clock = FakeClock()
    private val ids = SeqIds()
    private val r = reducer(clock, ids)

    /** W1D1-like: 300 walk, 60 jog, 120 walk, 60 jog, 300 walk. */
    private val w = payload("walk:300", "jog:60", "walk:120", "jog:60", "walk:300")

    private fun ready() = WorkoutSession.ready(w)
    private fun started(): WorkoutSession = r.reduce(ready(), SessionEvent.Start).state
    private fun Transition.voices() = effects.filterIsInstance<SessionEffect.PlayVoice>()
    private fun Transition.finish() = effects.filterIsInstance<SessionEffect.Finish>().singleOrNull()?.result
    private fun WorkoutSession.tickAt(at: Long) = r.reduce(this, SessionEvent.Tick(at))
    private fun WorkoutSession.on(e: SessionEvent) = r.reduce(this, e)
    private fun sec(s: Long) = s * 1000

    // ---------------------------------------------------------------- start

    @Test fun `start runs segment 0 against the wall clock and announces it`() {
        val t = ready().on(SessionEvent.Start)
        val s = t.state
        assertEquals(SessionStatus.RUNNING, s.status)
        assertEquals("session-1", s.sessionId)
        assertEquals(0, s.currentIndex)
        assertEquals(T0, s.startedAt)
        assertEquals(T0, s.segmentStartedAt)
        assertEquals(T0 + sec(300), s.segmentEndsAt)
        assertTrue(SessionEffect.PersistActive in t.effects)
        assertTrue(SessionEffect.ScheduleAlarm(T0 + sec(300)) in t.effects)
        assertEquals(listOf(SessionEffect.PlayVoice("couch_to_5k|3|0|0|0", VoiceReason.SEGMENT_START)), t.voices())
        assertTrue(SessionEffect.Haptic(HapticKind.SEGMENT_CHANGE) in t.effects)
    }

    @Test fun `start is ignored when already running or not an interval workout`() {
        val s = started()
        val again = s.on(SessionEvent.Start)
        assertSame(s, again.state)
        assertTrue(again.effects.isEmpty())
        val gate = WorkoutSession.ready(w.copy(kind = "gate")).on(SessionEvent.Start)
        assertEquals(SessionStatus.READY, gate.state.status)
        assertTrue(gate.effects.isEmpty())
    }

    @Test fun `start ignored for an invalid workout`() {
        val bad = WorkoutSession.ready(w.copy(steps = emptyList())).on(SessionEvent.Start)
        assertEquals(SessionStatus.READY, bad.state.status)
    }

    // ---------------------------------------------------------------- tick / timed chaining

    @Test fun `tick before the end changes nothing`() {
        val s = started()
        val t = s.tickAt(T0 + sec(299) + 999)
        assertSame(s, t.state)
        assertTrue(t.effects.isEmpty())
    }

    @Test fun `timed segment auto-advances at its end and chains from the scheduled end`() {
        val s = started()
        val t = s.tickAt(T0 + sec(300) + 700) // tick arrives 0.7 s late
        val n = t.state
        assertEquals(1, n.currentIndex)
        assertEquals(T0 + sec(300), n.segmentStartedAt, "next segment starts at the scheduled end, not the late tick")
        assertEquals(T0 + sec(360), n.segmentEndsAt)
        val rec0 = n.records[0]
        assertTrue(rec0.done)
        assertEquals(sec(300), rec0.elapsedMs)
        assertEquals(300, rec0.performed)
        assertEquals(listOf(SessionEffect.PlayVoice("couch_to_5k|3|0|0|1", VoiceReason.SEGMENT_START)), t.voices())
        assertTrue(SessionEffect.ScheduleAlarm(T0 + sec(360)) in t.effects)
        assertTrue(SessionEffect.PersistActive in t.effects)
        val voiceIdx = t.effects.indexOfFirst { it is SessionEffect.PlayVoice }
        val persistIdx = t.effects.indexOf(SessionEffect.PersistActive)
        assertTrue(voiceIdx in 0 until persistIdx, "voice must be requested before the DB write: ${t.effects}")
    }

    @Test fun `catch-up after a 10 minute gap replays the plan and announces only the landing segment`() {
        val s = started()
        // 300 + 60 + 120 = 480 s -> inside segment 3 (jog 60, 480..540) at 600 s? 600 > 540 -> segment 4 (540..840).
        val t = s.tickAt(T0 + sec(600))
        val n = t.state
        assertEquals(4, n.currentIndex)
        assertEquals(T0 + sec(540), n.segmentStartedAt)
        assertEquals(T0 + sec(840), n.segmentEndsAt)
        assertEquals(listOf(true, true, true, true, false), n.records.map { it.done })
        assertEquals(listOf(300_000L, 60_000L, 120_000L, 60_000L, 0L), n.records.map { it.elapsedMs })
        assertEquals(1, t.voices().size)
        assertEquals("couch_to_5k|3|0|0|4", t.voices().single().key)
        assertEquals(sec(60), n.segmentElapsedMs(T0 + sec(600)))
        assertEquals(sec(240), n.segmentRemainingMs(T0 + sec(600)))
    }

    @Test fun `catch-up past the last segment completes the session with exact timings`() {
        val s = started()
        val t = s.tickAt(T0 + sec(3600))
        assertEquals(SessionStatus.COMPLETED, t.state.status)
        assertEquals(T0 + sec(840), t.state.finishedAt, "finished at the scheduled end of the last segment")
        val result = t.finish()!!
        assertEquals(listOf(300, 60, 120, 60, 300), result.steps.map { it.elapsedSec })
        assertTrue(result.steps.none { it.skipped })
        assertEquals(KonatusProtocol.VOICE_KEY_COMPLETE, t.voices().single().key)
        assertEquals(VoiceReason.COMPLETE, t.voices().single().reason)
        assertTrue(SessionEffect.CancelAlarms in t.effects)
        assertTrue(SessionEffect.PersistActive !in t.effects)
    }

    @Test fun `ticks are ignored when not running`() {
        val ready = ready()
        assertSame(ready, ready.tickAt(T0 + sec(10_000)).state)
        val paused = started().on(SessionEvent.Pause).state
        val t = paused.tickAt(T0 + sec(10_000))
        assertSame(paused, t.state)
        assertTrue(t.effects.isEmpty())
    }

    // ---------------------------------------------------------------- pause / resume

    @Test fun `pause freezes the remaining time and never announces`() {
        val s = started()
        clock.advanceSec(100)
        val t = s.on(SessionEvent.Pause)
        val p = t.state
        assertEquals(SessionStatus.PAUSED, p.status)
        assertEquals(T0 + sec(100), p.pausedAt)
        assertEquals(200, p.pausedRemainingSec)
        assertEquals(listOf(SessionEffect.StopVoice, SessionEffect.CancelAlarms, SessionEffect.PersistActive), t.effects)
        // Hours later the frozen numbers are unchanged.
        assertEquals(sec(200), p.segmentRemainingMs(T0 + sec(9_999)))
        assertEquals(sec(100), p.segmentElapsedMs(T0 + sec(9_999)))
    }

    @Test fun `resume discounts the paused time and re-arms the alarm`() {
        val s = started()
        clock.advanceSec(100)
        val p = s.on(SessionEvent.Pause).state
        clock.advanceSec(45)
        val t = p.on(SessionEvent.Resume)
        val res = t.state
        assertEquals(SessionStatus.RUNNING, res.status)
        assertEquals(T0 + sec(45), res.segmentStartedAt)
        assertEquals(T0 + sec(345), res.segmentEndsAt)
        assertNull(res.pausedAt)
        assertNull(res.pausedRemainingSec)
        assertEquals(listOf(SessionEffect.PersistActive, SessionEffect.ScheduleAlarm(T0 + sec(345))), t.effects)
        assertTrue(t.voices().isEmpty(), "resume does not announce")
        // The segment still lasts exactly 300 s of activity.
        val adv = res.tickAt(T0 + sec(345))
        assertEquals(1, adv.state.currentIndex)
        assertEquals(sec(300), adv.state.records[0].elapsedMs)
    }

    @Test fun `several pauses accumulate correctly`() {
        var s = started()
        clock.advanceSec(50); s = s.on(SessionEvent.Pause).state
        clock.advanceSec(30); s = s.on(SessionEvent.Resume).state
        clock.advanceSec(50); s = s.on(SessionEvent.Pause).state
        clock.advanceSec(600); s = s.on(SessionEvent.Resume).state
        assertEquals(sec(100), s.segmentElapsedMs(clock.now))
        assertEquals(T0 + sec(300 + 630), s.segmentEndsAt)
    }

    @Test fun `pause after the end passed catches up first and pauses the next segment`() {
        val s = started()
        clock.now = T0 + sec(310)
        val t = s.on(SessionEvent.Pause)
        assertEquals(SessionStatus.PAUSED, t.state.status)
        assertEquals(1, t.state.currentIndex)
        assertEquals(50, t.state.pausedRemainingSec)
        assertTrue(t.voices().isEmpty())
    }

    @Test fun `pause and resume are no-ops in the wrong state`() {
        val s = started()
        assertSame(s, s.on(SessionEvent.Resume).state)
        val p = s.on(SessionEvent.Pause).state
        assertSame(p, p.on(SessionEvent.Pause).state)
        val rd = ready()
        assertSame(rd, rd.on(SessionEvent.Pause).state)
    }

    // ---------------------------------------------------------------- skip

    @Test fun `skip mid-segment records nothing for it and starts the next now`() {
        val s = started()
        clock.advanceSec(42)
        val t = s.on(SessionEvent.Skip)
        val n = t.state
        assertEquals(1, n.currentIndex)
        assertEquals(T0 + sec(42), n.segmentStartedAt)
        assertEquals(T0 + sec(102), n.segmentEndsAt)
        val rec = n.records[0]
        assertTrue(rec.skipped)
        assertFalse(rec.done)
        assertEquals(0, rec.elapsedMs)
        assertNull(rec.performed)
        assertEquals("couch_to_5k|3|0|0|1", t.voices().single().key)
    }

    @Test fun `skip on the last segment completes and reports it skipped`() {
        var s = started()
        s = s.tickAt(T0 + sec(540)).state // into segment 4 at 540
        assertEquals(4, s.currentIndex)
        clock.now = T0 + sec(600)
        val t = s.on(SessionEvent.Skip)
        assertEquals(SessionStatus.COMPLETED, t.state.status)
        assertEquals(T0 + sec(600), t.state.finishedAt)
        val last = t.finish()!!.steps.last()
        assertTrue(last.skipped)
        assertNull(last.performed)
        assertNull(last.elapsedSec)
        assertEquals(KonatusProtocol.VOICE_KEY_COMPLETE, t.voices().single().key)
    }

    @Test fun `skipping every segment still completes with all steps skipped`() {
        var s = started()
        var t: Transition? = null
        repeat(5) { t = s.on(SessionEvent.Skip); s = t!!.state }
        assertEquals(SessionStatus.COMPLETED, s.status)
        val res = t!!.finish()!!
        assertTrue(res.steps.all { it.skipped && it.performed == null && it.elapsedSec == null })
        assertEquals("completed", res.status)
    }

    @Test fun `skip is ignored while paused`() {
        val p = started().on(SessionEvent.Pause).state
        assertSame(p, p.on(SessionEvent.Skip).state)
    }

    // ---------------------------------------------------------------- repeat previous

    @Test fun `repeat previous is a no-op on segment 0`() {
        val s = started()
        clock.advanceSec(10)
        val t = s.on(SessionEvent.RepeatPrevious)
        assertSame(s, t.state)
        assertTrue(t.effects.isEmpty())
        assertFalse(s.canRepeatPrevious)
    }

    @Test fun `repeat previous replays i-1 from zero, then continues to i`() {
        var s = started()
        s = s.tickAt(T0 + sec(300)).state // segment 1 (jog 60) from 300
        s = s.tickAt(T0 + sec(360)).state // segment 2 (walk 120) from 360
        assertEquals(2, s.currentIndex)
        assertTrue(s.canRepeatPrevious)
        clock.now = T0 + sec(400) // 40 s into the walk
        val t = s.on(SessionEvent.RepeatPrevious)
        val rp = t.state
        assertEquals(1, rp.currentIndex)
        assertEquals(T0 + sec(400), rp.segmentStartedAt)
        assertEquals(T0 + sec(460), rp.segmentEndsAt)
        assertEquals(1, rp.records[1].repeatCount)
        assertEquals(SessionEffect.PlayVoice("couch_to_5k|3|0|0|1", VoiceReason.REPEAT), t.voices().single())
        assertTrue(SessionEffect.ScheduleAlarm(T0 + sec(460)) in t.effects)

        // Repeated jog ends -> back to segment 2 (restarted from scratch).
        val back = rp.tickAt(T0 + sec(460))
        assertEquals(2, back.state.currentIndex)
        assertEquals(T0 + sec(460), back.state.segmentStartedAt)
        assertEquals(T0 + sec(580), back.state.segmentEndsAt)
        assertEquals(sec(120), back.state.records[1].elapsedMs, "both jog passes accumulate")
        assertEquals(0L, back.state.records[2].elapsedMs, "the interrupted walk pass is discarded")

        // Finish the rest and check the result.
        val end = back.state.tickAt(T0 + sec(5000))
        val res = end.finish()!!
        val jog = res.steps[1]
        assertEquals(120, jog.elapsedSec)
        assertEquals(1, jog.repeatCount)
        assertEquals(60, jog.prescribed)
        assertEquals(60, jog.performed)
        assertFalse(jog.skipped)
        assertEquals(listOf(0, 1, 0, 0, 0), res.steps.map { it.repeatCount })
    }

    @Test fun `repeat previous twice walks back two segments then forward again`() {
        var s = started()
        s = s.tickAt(T0 + sec(360)).state // segment 2 from 360
        clock.now = T0 + sec(370)
        s = s.on(SessionEvent.RepeatPrevious).state // -> 1
        clock.now = T0 + sec(380)
        s = s.on(SessionEvent.RepeatPrevious).state // -> 0 (walk 300) from 380
        assertEquals(0, s.currentIndex)
        assertFalse(s.canRepeatPrevious)
        s = s.tickAt(T0 + sec(680)).state // walk done -> 1 at 680
        assertEquals(1, s.currentIndex)
        s = s.tickAt(T0 + sec(740)).state // jog done -> 2
        assertEquals(2, s.currentIndex)
        assertEquals(sec(600), s.records[0].elapsedMs)
        assertEquals(1, s.records[0].repeatCount)
        assertEquals(sec(120), s.records[1].elapsedMs, "the abandoned repeat pass of segment 1 is not credited")
        assertEquals(1, s.records[1].repeatCount)
    }

    @Test fun `repeating a skipped segment and completing it un-skips it`() {
        var s = started()
        s = s.on(SessionEvent.Skip).state // segment 0 skipped at T0 -> 1
        assertTrue(s.records[0].skipped)
        clock.advanceSec(5)
        s = s.on(SessionEvent.RepeatPrevious).state // back to 0 at T0+5
        s = s.tickAt(T0 + sec(305)).state
        assertEquals(1, s.currentIndex)
        val r0 = s.records[0]
        assertTrue(r0.done)
        assertFalse(r0.skipped)
        assertEquals(sec(300), r0.elapsedMs)
        assertEquals(1, r0.repeatCount)
    }

    @Test fun `skipping a repeat pass keeps the earlier completed pass`() {
        var s = started()
        s = s.tickAt(T0 + sec(300)).state // seg 1
        clock.now = T0 + sec(310)
        s = s.on(SessionEvent.RepeatPrevious).state // back to 0
        clock.now = T0 + sec(320)
        s = s.on(SessionEvent.Skip).state // skip the repeat pass -> 1
        assertEquals(1, s.currentIndex)
        val r0 = s.records[0]
        assertTrue(r0.done)
        assertFalse(r0.skipped)
        assertEquals(sec(300), r0.elapsedMs)
        assertEquals(1, r0.repeatCount)
    }

    @Test fun `repeat is ignored while paused`() {
        var s = started().tickAt(T0 + sec(300)).state
        s = s.on(SessionEvent.Pause).state
        assertSame(s, s.on(SessionEvent.RepeatPrevious).state)
    }

    // ---------------------------------------------------------------- distance segments

    private val week12 = payload("walk:300", "jog@4000", "walk:300")

    @Test fun `distance segment waits for Done and records real elapsed time`() {
        var s = WorkoutSession.ready(week12).on(SessionEvent.Start).state
        s = s.tickAt(T0 + sec(300)).state
        assertEquals(1, s.currentIndex)
        assertNull(s.segmentEndsAt)
        assertNull(s.segmentRemainingMs(T0 + sec(400)))
        assertNull(s.segmentProgress(T0 + sec(400)))
        // No amount of ticking closes it.
        val later = s.tickAt(T0 + sec(5000))
        assertSame(s, later.state)
        clock.now = T0 + sec(300 + 1530)
        val t = s.on(SessionEvent.Done)
        val n = t.state
        assertEquals(2, n.currentIndex)
        assertEquals(T0 + sec(1830), n.segmentStartedAt)
        val r1 = n.records[1]
        assertTrue(r1.done)
        assertEquals(4000, r1.performed)
        assertEquals(sec(1530), r1.elapsedMs)
        val res = n.tickAt(T0 + sec(2130)).finish()!!
        val step = res.steps[1]
        assertEquals("meters", step.unit)
        assertEquals(4000, step.prescribed)
        assertEquals(4000, step.performed)
        assertEquals(1530, step.elapsedSec)
        assertEquals("seconds", res.steps[0].unit)
    }

    @Test fun `entering a distance segment cancels the alarm`() {
        val s = WorkoutSession.ready(week12).on(SessionEvent.Start).state
        val t = s.tickAt(T0 + sec(300))
        assertTrue(SessionEffect.CancelAlarms in t.effects)
        assertTrue(t.effects.none { it is SessionEffect.ScheduleAlarm })
    }

    @Test fun `distance elapsed excludes pauses`() {
        var s = WorkoutSession.ready(week12).on(SessionEvent.Start).state
        s = s.tickAt(T0 + sec(300)).state
        clock.now = T0 + sec(400); s = s.on(SessionEvent.Pause).state
        clock.now = T0 + sec(1000); s = s.on(SessionEvent.Resume).state
        clock.now = T0 + sec(1100)
        s = s.on(SessionEvent.Done).state
        assertEquals(sec(200), s.records[1].elapsedMs)
    }

    @Test fun `Done is ignored on a timed segment`() {
        val s = started()
        clock.advanceSec(10)
        val t = s.on(SessionEvent.Done)
        assertSame(s, t.state)
        assertTrue(t.effects.isEmpty())
    }

    @Test fun `skip on a distance segment marks it skipped`() {
        var s = WorkoutSession.ready(week12).on(SessionEvent.Start).state
        s = s.tickAt(T0 + sec(300)).state
        clock.now = T0 + sec(500)
        s = s.on(SessionEvent.Skip).state
        assertTrue(s.records[1].skipped)
        assertNull(s.records[1].performed)
    }

    @Test fun `Done on the final distance segment completes the workout`() {
        var s = WorkoutSession.ready(payload("walk:60", "jog@5000")).on(SessionEvent.Start).state
        s = s.tickAt(T0 + sec(60)).state
        clock.now = T0 + sec(60 + 1800)
        val t = s.on(SessionEvent.Done)
        assertEquals(SessionStatus.COMPLETED, t.state.status)
        assertEquals(1800, t.finish()!!.steps[1].elapsedSec)
    }

    // ---------------------------------------------------------------- cancel

    @Test fun `cancel Not today wipes progress, returns to Ready and never enqueues a result`() {
        var s = started().tickAt(T0 + sec(400)).state
        s = s.on(SessionEvent.Pause).state
        val t = s.on(SessionEvent.CancelConfirmed(CancelChoice.NOT_TODAY))
        val n = t.state
        assertEquals(SessionStatus.READY, n.status)
        assertEquals("", n.sessionId)
        assertEquals(0, n.currentIndex)
        assertTrue(n.records.all { !it.done && !it.skipped && it.elapsedMs == 0L && it.repeatCount == 0 })
        assertNull(n.startedAt)
        assertEquals(listOf(SessionEffect.StopVoice, SessionEffect.CancelAlarms, SessionEffect.ClearActive), t.effects)
        assertEquals(w, n.workout, "the copied workout stays available")
    }

    @Test fun `cancel Start over wipes progress and restarts segment 0 running with a new id`() {
        var s = started().tickAt(T0 + sec(400)).state
        clock.now = T0 + sec(410)
        s = s.on(SessionEvent.Pause).state
        clock.now = T0 + sec(500)
        val t = s.on(SessionEvent.CancelConfirmed(CancelChoice.START_OVER))
        val n = t.state
        assertEquals(SessionStatus.RUNNING, n.status)
        assertEquals(0, n.currentIndex)
        assertEquals("session-2", n.sessionId)
        assertNotEquals(s.sessionId, n.sessionId)
        assertEquals(T0 + sec(500), n.startedAt)
        assertEquals(T0 + sec(800), n.segmentEndsAt)
        assertTrue(n.records.all { !it.done && it.elapsedMs == 0L })
        assertEquals(SessionEffect.StopVoice, t.effects[0])
        assertEquals(SessionEffect.CancelAlarms, t.effects[1])
        assertTrue(SessionEffect.PersistActive in t.effects)
        assertEquals("couch_to_5k|3|0|0|0", t.voices().single().key)
        assertTrue(t.effects.none { it is SessionEffect.Finish })
    }

    @Test fun `cancel is ignored when nothing is active`() {
        val rd = ready()
        val t = rd.on(SessionEvent.CancelConfirmed(CancelChoice.START_OVER))
        assertSame(rd, t.state)
        assertTrue(t.effects.isEmpty())
    }

    // ---------------------------------------------------------------- restore

    @Test fun `restore of a running session with no expired segment re-arms and persists`() {
        val s = started()
        val t = s.on(SessionEvent.Restore(T0 + sec(100)))
        assertEquals(s, t.state)
        assertEquals(listOf(SessionEffect.PersistActive, SessionEffect.ScheduleAlarm(T0 + sec(300))), t.effects)
    }

    @Test fun `restore after a kill catches up the segments that ran meanwhile`() {
        val s = started()
        val persisted = KonatusJson.encodeToString(WorkoutSession.serializer(), s)
        // Process dies; 7 minutes later the app comes back.
        val revived = KonatusJson.decodeFromString(WorkoutSession.serializer(), persisted)
        assertEquals(s, revived)
        val t = revived.on(SessionEvent.Restore(T0 + sec(420)))
        assertEquals(2, t.state.currentIndex)
        assertEquals(T0 + sec(360), t.state.segmentStartedAt)
        assertEquals("couch_to_5k|3|0|0|2", t.voices().single().key)
        assertTrue(SessionEffect.ScheduleAlarm(T0 + sec(480)) in t.effects)
    }

    @Test fun `restore after a reboot past the end completes the workout`() {
        val s = started()
        val t = s.on(SessionEvent.Restore(T0 + sec(86_400)))
        assertEquals(SessionStatus.COMPLETED, t.state.status)
        assertEquals(T0 + sec(840), t.state.finishedAt)
        assertTrue(t.finish() != null)
    }

    @Test fun `restore of a paused session keeps it paused and frozen`() {
        val s = started()
        clock.advanceSec(120)
        val p = s.on(SessionEvent.Pause).state
        val revived = KonatusJson.decodeFromString(WorkoutSession.serializer(), KonatusJson.encodeToString(WorkoutSession.serializer(), p))
        val t = revived.on(SessionEvent.Restore(T0 + sec(50_000)))
        assertEquals(SessionStatus.PAUSED, t.state.status)
        assertEquals(180, t.state.pausedRemainingSec)
        assertEquals(sec(180), t.state.segmentRemainingMs(T0 + sec(50_000)))
        assertTrue(t.voices().isEmpty())
        // Resume afterwards still yields exactly the remaining 180 s.
        clock.now = T0 + sec(50_000)
        val res = t.state.on(SessionEvent.Resume).state
        assertEquals(T0 + sec(50_180), res.segmentEndsAt)
    }

    @Test fun `restore on a distance segment does not schedule an alarm`() {
        var s = WorkoutSession.ready(week12).on(SessionEvent.Start).state
        s = s.tickAt(T0 + sec(300)).state
        val t = s.on(SessionEvent.Restore(T0 + sec(4000)))
        assertEquals(1, t.state.currentIndex)
        assertTrue(t.effects.none { it is SessionEffect.ScheduleAlarm })
    }

    // ---------------------------------------------------------------- result

    @Test fun `result carries base, version and ISO timestamps with offset`() {
        val t = started().tickAt(T0 + sec(840))
        val res: SessionResult = t.finish()!!
        assertEquals("session-1", res.sessionId)
        assertEquals("slot-412-w3d1", res.workoutId)
        assertEquals("couch_to_5k", res.planId)
        assertEquals("0.1.0+1", res.watchAppVersion)
        assertEquals(1765300000123L, res.base.rev)
        assertEquals(3, res.base.week)
        assertEquals(1, res.base.day)
        assertEquals(1, res.base.column)
        assertEquals(412L, res.base.slotId)
        assertEquals("2025-12-17T14:02:11-03:00", res.startedAt)
        assertEquals("2025-12-17T14:16:11-03:00", res.finishedAt)
        assertEquals("completed", res.status)
        assertEquals(1, res.schema)
    }

    @Test fun `elapsed seconds round to the nearest second`() {
        var s = WorkoutSession.ready(payload("jog@400")).on(SessionEvent.Start).state
        clock.now = T0 + 90_499
        val res = s.on(SessionEvent.Done).finish()!!
        assertEquals(90, res.steps[0].elapsedSec)
        s = WorkoutSession.ready(payload("jog@400")).on(SessionEvent.Start).state
        clock.now = T0 + 90_500 + (s.startedAt!! - T0)
        assertEquals(91, s.on(SessionEvent.Done).finish()!!.steps[0].elapsedSec)
    }

    @Test fun `progress and remaining of the current timed segment`() {
        val s = started()
        assertEquals(0f, s.segmentProgress(T0))
        assertEquals(0.5f, s.segmentProgress(T0 + sec(150)))
        assertEquals(1f, s.segmentProgress(T0 + sec(1000)))
        assertEquals(0L, s.segmentRemainingMs(T0 + sec(1000)))
    }
}
