package com.apanizza.pushups_tracker.wear.core

import com.apanizza.pushups_tracker.wear.core.model.AckPayload
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.model.WorkoutStep
import com.apanizza.pushups_tracker.wear.core.session.Clock
import com.apanizza.pushups_tracker.wear.core.session.IdGenerator
import com.apanizza.pushups_tracker.wear.core.session.SessionReducer
import com.apanizza.pushups_tracker.wear.core.sync.SyncTransport
import java.time.ZoneId

const val T0 = 1_765_990_931_000L // 2025-12-17T17:02:11Z

class FakeClock(var now: Long = T0) : Clock {
    override fun now(): Long = now
    fun advanceSec(s: Long) { now += s * 1000 }
    fun advanceMs(ms: Long) { now += ms }
}

class SeqIds(private val prefix: String = "session-") : IdGenerator {
    var n = 0
    override fun newId(): String = prefix + (++n)
}

val MONTEVIDEO: ZoneId = ZoneId.of("America/Montevideo")

fun reducer(clock: FakeClock, ids: IdGenerator = SeqIds()) =
    SessionReducer(clock = clock, ids = ids, zone = MONTEVIDEO, watchAppVersion = "0.1.0+1")

/** Spec-like step builder: "walk:300", "jog:60", "jog@400" (distance). */
fun steps(vararg specs: String, planId: String = "couch_to_5k", week: Int = 3, day: Int = 1): List<WorkoutStep> =
    specs.mapIndexed { i, spec ->
        val (pace, amount, distance) = if ('@' in spec) spec.split('@').let { Triple(it[0], it[1].toInt(), true) }
        else spec.split(':').let { Triple(it[0], it[1].toInt(), false) }
        WorkoutStep(
            index = i,
            pace = pace,
            durationSec = if (distance) null else amount,
            distanceM = if (distance) amount else null,
            voiceKey = "$planId|$week|${day - 1}|0|$i",
        )
    }

fun payload(vararg specs: String, rev: Long = 1765300000123L, kind: String = "interval_workout") = WorkoutPayload(
    rev = rev,
    workoutId = "slot-412-w3d1",
    kind = kind,
    planId = "couch_to_5k",
    week = 3, day = 1, column = 1, slotId = 412,
    title = "Couch to 5K",
    subtitle = "Week 3 · Day 1",
    summary = "${specs.size} intervals",
    steps = steps(*specs),
)

/** Recording fake for the Data Layer. */
class FakeTransport : SyncTransport {
    var failPuts = false
    var phoneReachable = true
    val puts = mutableListOf<Pair<String, String>>()
    val deletes = mutableListOf<String>()
    var syncRequests = 0
    var workout: WorkoutPayload? = null
    var ack: AckPayload? = null

    override suspend fun putResult(sessionId: String, resultJson: String) {
        if (failPuts) throw IllegalStateException("data layer down")
        puts += sessionId to resultJson
    }
    override suspend fun deleteResult(sessionId: String) { deletes += sessionId }
    override suspend fun requestSync(): Boolean { syncRequests++; return phoneReachable }
    override suspend fun fetchWorkout(): WorkoutPayload? = workout
    override suspend fun fetchAck(): AckPayload? = ack
}
