package com.apanizza.pushups_tracker.wear.core.session

import com.apanizza.pushups_tracker.wear.core.model.KonatusProtocol
import com.apanizza.pushups_tracker.wear.core.model.ResultBase
import com.apanizza.pushups_tracker.wear.core.model.SessionResult
import com.apanizza.pushups_tracker.wear.core.model.StepResult
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

data class Transition(val state: WorkoutSession, val effects: List<SessionEffect> = emptyList())

/**
 * Pure session state machine (spec §3 + §6.1). No Android, no I/O: every side effect is
 * returned as a [SessionEffect]. Wall-clock time comes from [clock] (or from the
 * `now` carried by Tick/Restore) so tests are deterministic.
 */
class SessionReducer(
    private val clock: Clock = Clock.System,
    private val ids: IdGenerator = IdGenerator.Uuid,
    private val zone: ZoneId = ZoneId.systemDefault(),
    private val watchAppVersion: String = "0.0.0",
) {

    fun reduce(state: WorkoutSession, event: SessionEvent): Transition = when (event) {
        SessionEvent.Start -> start(state, clock.now())
        is SessionEvent.Tick -> tick(state, event.now)
        SessionEvent.Pause -> pause(state, clock.now())
        SessionEvent.Resume -> resume(state, clock.now())
        SessionEvent.Skip -> skip(state, clock.now())
        SessionEvent.Done -> done(state, clock.now())
        SessionEvent.RepeatPrevious -> repeatPrevious(state, clock.now())
        is SessionEvent.CancelConfirmed -> cancel(state, event.choice, clock.now())
        is SessionEvent.Restore -> restore(state, event.now)
    }

    // ---- Start ---------------------------------------------------------------------------

    private fun start(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.READY || !state.workout.isRunnable) return Transition(state)
        val fresh = WorkoutSession.ready(state.workout).copy(
            sessionId = ids.newId(),
            status = SessionStatus.RUNNING,
            startedAt = now,
        )
        val running = beginSegment(fresh, 0, now)
        return Transition(running, segmentEntryEffects(running, VoiceReason.SEGMENT_START, persist = true))
    }

    // ---- Tick / catch-up -------------------------------------------------------------------

    private fun tick(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.RUNNING) return Transition(state)
        return catchUp(state, now, forceRearm = false)
    }

    /**
     * Completes every timed segment whose end has passed, chaining each next segment from
     * the previous one's *scheduled* end (not from `now`), so a 10-minute gap replays the
     * plan exactly. Stops at a distance segment (waits for Done) or at completion.
     */
    private fun catchUp(state: WorkoutSession, now: Long, forceRearm: Boolean): Transition {
        var s = state
        var advanced = 0
        while (s.status == SessionStatus.RUNNING) {
            val step = s.currentStep ?: break
            val endsAt = s.segmentEndsAt
            if (!step.isTimed || endsAt == null || now < endsAt) break
            s = completeCurrent(s, step.durationMs)
            s = advance(s, endsAt)
            advanced++
        }
        if (s.status == SessionStatus.COMPLETED) return Transition(s, completionEffects(s))
        if (advanced == 0) {
            return if (forceRearm) Transition(s, listOf(SessionEffect.PersistActive) + alarmEffect(s))
            else Transition(s)
        }
        // Only the segment we landed on is announced, never a burst of stale clips.
        return Transition(s, segmentEntryEffects(s, VoiceReason.SEGMENT_START, persist = true))
    }

    // ---- Pause / Resume --------------------------------------------------------------------

    private fun pause(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.RUNNING) return Transition(state)
        val caught = catchUp(state, now, forceRearm = false)
        if (caught.state.status != SessionStatus.RUNNING) return caught
        val s = caught.state
        val paused = s.copy(
            status = SessionStatus.PAUSED,
            pausedAt = now,
            pausedRemainingSec = s.segmentRemainingMs(now)?.let { ((it + 999) / 1000).toInt() },
        )
        // Any voice/haptic from the catch-up is dropped: pause never announces.
        return Transition(
            paused,
            listOf(SessionEffect.StopVoice, SessionEffect.CancelAlarms, SessionEffect.PersistActive),
        )
    }

    private fun resume(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.PAUSED) return Transition(state)
        val pausedAt = state.pausedAt ?: now
        val shift = (now - pausedAt).coerceAtLeast(0)
        val resumed = state.copy(
            status = SessionStatus.RUNNING,
            segmentStartedAt = state.segmentStartedAt?.plus(shift),
            segmentEndsAt = state.segmentEndsAt?.plus(shift),
            pausedAt = null,
            pausedRemainingSec = null,
        )
        return Transition(resumed, listOf(SessionEffect.PersistActive) + alarmEffect(resumed))
    }

    // ---- Skip / Done / Repeat --------------------------------------------------------------

    private fun skip(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.RUNNING) return Transition(state)
        val caught = catchUp(state, now, forceRearm = false)
        if (caught.state.status != SessionStatus.RUNNING) return caught
        var s = caught.state
        val i = s.currentIndex
        s = s.updateRecord(i) { r ->
            // A step already completed in an earlier pass keeps that pass; only the
            // current (partial) pass is discarded.
            if (r.done) r else r.copy(skipped = true, performed = null, elapsedMs = 0)
        }
        s = advance(s, now)
        return enterAfterManualAdvance(s)
    }

    private fun done(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.RUNNING) return Transition(state)
        val step = state.currentStep ?: return Transition(state)
        if (!step.isDistance) return Transition(state)
        var s = completeCurrent(state, state.segmentElapsedMs(now))
        s = advance(s, now)
        return enterAfterManualAdvance(s)
    }

    private fun repeatPrevious(state: WorkoutSession, now: Long): Transition {
        if (state.status != SessionStatus.RUNNING) return Transition(state)
        val caught = catchUp(state, now, forceRearm = false)
        if (caught.state.status != SessionStatus.RUNNING) return caught
        var s = caught.state
        if (s.currentIndex <= 0) return caught
        val target = s.currentIndex - 1
        // The partial pass of the current step is discarded; it restarts after the repeat.
        s = s.updateRecord(target) { it.copy(repeatCount = it.repeatCount + 1) }
        s = beginSegment(s, target, now)
        return Transition(s, segmentEntryEffects(s, VoiceReason.REPEAT, persist = true))
    }

    // ---- Cancel ----------------------------------------------------------------------------

    private fun cancel(state: WorkoutSession, choice: CancelChoice, now: Long): Transition {
        if (!state.isActive) return Transition(state)
        val reset = WorkoutSession.ready(state.workout)
        val stop = listOf(SessionEffect.StopVoice, SessionEffect.CancelAlarms)
        return when (choice) {
            CancelChoice.NOT_TODAY -> Transition(reset, stop + SessionEffect.ClearActive)
            CancelChoice.START_OVER -> {
                val started = start(reset, now)
                Transition(started.state, stop + started.effects)
            }
        }
    }

    // ---- Restore ---------------------------------------------------------------------------

    private fun restore(state: WorkoutSession, now: Long): Transition = when (state.status) {
        SessionStatus.RUNNING -> catchUp(state, now, forceRearm = true)
        SessionStatus.PAUSED -> Transition(state, listOf(SessionEffect.CancelAlarms))
        SessionStatus.READY, SessionStatus.COMPLETED -> Transition(state)
    }

    // ---- Helpers ---------------------------------------------------------------------------

    private fun beginSegment(s: WorkoutSession, index: Int, at: Long): WorkoutSession {
        val step = s.steps[index]
        return s.copy(
            currentIndex = index,
            segmentStartedAt = at,
            segmentEndsAt = if (step.isTimed) at + step.durationMs else null,
            pausedAt = null,
            pausedRemainingSec = null,
        )
    }

    /** Credit a completed pass of the current step. */
    private fun completeCurrent(s: WorkoutSession, passMs: Long): WorkoutSession {
        val step = s.currentStep ?: return s
        return s.updateRecord(s.currentIndex) {
            it.copy(
                done = true,
                skipped = false,
                performed = step.prescribed,
                elapsedMs = it.elapsedMs + passMs.coerceAtLeast(0),
            )
        }
    }

    /** Move to the next step starting at [at], or complete the session after the last. */
    private fun advance(s: WorkoutSession, at: Long): WorkoutSession {
        val next = s.currentIndex + 1
        return if (next >= s.stepCount) {
            s.copy(
                status = SessionStatus.COMPLETED,
                finishedAt = at,
                segmentStartedAt = null,
                segmentEndsAt = null,
                pausedAt = null,
                pausedRemainingSec = null,
            )
        } else beginSegment(s, next, at)
    }

    private fun enterAfterManualAdvance(s: WorkoutSession): Transition =
        if (s.status == SessionStatus.COMPLETED) Transition(s, completionEffects(s))
        else Transition(s, segmentEntryEffects(s, VoiceReason.SEGMENT_START, persist = true))

    /**
     * Voice first: the announcement must not wait behind the Room write or the alarm call
     * (a transition fired by an alarm with the screen off has a short wake window).
     */
    private fun segmentEntryEffects(s: WorkoutSession, reason: VoiceReason, persist: Boolean): List<SessionEffect> {
        val effects = mutableListOf<SessionEffect>()
        effects += SessionEffect.PlayVoice(s.currentStep?.voiceKey, reason)
        effects += SessionEffect.Haptic(HapticKind.SEGMENT_CHANGE)
        if (persist) effects += SessionEffect.PersistActive
        effects += alarmEffect(s)
        return effects
    }

    private fun alarmEffect(s: WorkoutSession): List<SessionEffect> {
        val endsAt = s.segmentEndsAt
        return if (s.status == SessionStatus.RUNNING && endsAt != null) listOf(SessionEffect.ScheduleAlarm(endsAt))
        else listOf(SessionEffect.CancelAlarms)
    }

    private fun completionEffects(s: WorkoutSession): List<SessionEffect> = listOf(
        SessionEffect.PlayVoice(KonatusProtocol.VOICE_KEY_COMPLETE, VoiceReason.COMPLETE),
        SessionEffect.Haptic(HapticKind.COMPLETE),
        SessionEffect.CancelAlarms,
        SessionEffect.Finish(buildResult(s)),
    )

    /** Builds the spec §5.2 result for a COMPLETED session. */
    fun buildResult(s: WorkoutSession): SessionResult {
        val w = s.workout
        val steps = s.steps.map { step ->
            val r = s.records.firstOrNull { it.index == step.index } ?: StepRecord(step.index)
            StepResult(
                index = step.index,
                unit = step.unit,
                prescribed = step.prescribed,
                performed = if (r.done) r.performed ?: step.prescribed else null,
                elapsedSec = if (r.done) msToSec(r.elapsedMs) else null,
                skipped = !r.done,
                repeatCount = r.repeatCount,
            )
        }
        return SessionResult(
            sessionId = s.sessionId,
            workoutId = w.workoutId,
            planId = w.planId,
            watchAppVersion = watchAppVersion,
            base = ResultBase(rev = w.rev, week = w.week, day = w.day, column = w.column, slotId = w.slotId),
            status = SessionResult.STATUS_COMPLETED,
            startedAt = iso(s.startedAt ?: s.finishedAt ?: 0L),
            finishedAt = iso(s.finishedAt ?: 0L),
            steps = steps,
        )
    }

    private fun iso(epochMs: Long): String =
        OffsetDateTime.ofInstant(Instant.ofEpochMilli(epochMs), zone)
            .truncatedTo(ChronoUnit.SECONDS)
            .format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)

    private fun msToSec(ms: Long): Int = ((ms + 500) / 1000).toInt()
}

internal inline fun WorkoutSession.updateRecord(index: Int, f: (StepRecord) -> StepRecord): WorkoutSession =
    copy(records = records.map { if (it.index == index) f(it) else it })
