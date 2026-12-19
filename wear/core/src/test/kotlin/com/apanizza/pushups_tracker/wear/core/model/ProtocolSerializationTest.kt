package com.apanizza.pushups_tracker.wear.core.model

import com.apanizza.pushups_tracker.wear.core.payload
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.JsonNull
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ProtocolSerializationTest {

    private val specWorkout = """
        {
          "schema": 1,
          "rev": 1765300000123,
          "workoutId": "slot-412-w3d1",
          "kind": "interval_workout",
          "planId": "couch_to_5k",
          "week": 3, "day": 1, "column": 1, "slotId": 412,
          "title": "Couch to 5K",
          "subtitle": "Week 3 · Day 1",
          "summary": "18 intervals · 34 min",
          "steps": [
            {"index": 0, "type": "segment", "pace": "walk", "durationSec": 300,
             "distanceM": null, "voiceKey": "couch_to_5k|3|0|0|0", "notes": "Warm-up"}
          ]
        }
    """.trimIndent()

    @Test fun `parses the spec 5_1 example`() {
        val p = KonatusJson.decodeFromString(WorkoutPayload.serializer(), specWorkout)
        assertEquals(1765300000123L, p.rev)
        assertEquals(WorkoutKind.INTERVAL_WORKOUT, p.workoutKind)
        assertEquals(412L, p.slotId)
        val s = p.steps.single()
        assertEquals(300, s.durationSec)
        assertEquals(null, s.distanceM)
        assertEquals("couch_to_5k|3|0|0|0", s.voiceKey)
        assertEquals(Pace.WALK, s.paceKind)
        assertTrue(p.isRunnable)
    }

    @Test fun `ignores unknown fields at every level (forward compatible)`() {
        val json = specWorkout
            .replace("\"schema\": 1,", "\"schema\": 1, \"futureTopLevel\": {\"x\": [1,2]},")
            .replace("\"notes\": \"Warm-up\"", "\"notes\": \"Warm-up\", \"hr\": 140, \"cue\": {\"a\": 1}")
        val p = KonatusJson.decodeFromString(WorkoutPayload.serializer(), json)
        assertEquals("slot-412-w3d1", p.workoutId)
        assertEquals(1, p.steps.size)
    }

    @Test fun `unknown kind and pace degrade instead of failing`() {
        val json = specWorkout.replace("interval_workout", "strength_workout").replace("\"walk\"", "\"sprint\"")
        val p = KonatusJson.decodeFromString(WorkoutPayload.serializer(), json)
        assertEquals(WorkoutKind.NONE, p.workoutKind)
        assertEquals(Pace.OTHER, p.steps[0].paceKind)
        assertFalse(p.isRunnable)
    }

    @Test fun `gate and none payloads need no steps`() {
        val gate = KonatusJson.decodeFromString(WorkoutPayload.serializer(), """{"schema":1,"rev":5,"kind":"gate"}""")
        assertEquals(WorkoutKind.GATE, gate.workoutKind)
        assertTrue(gate.validate().isEmpty())
        assertFalse(gate.isRunnable)
    }

    @Test fun `payload round-trips and always writes schema and explicit nulls`() {
        val p = payload("walk:300", "jog@400")
        val json = KonatusJson.encodeToString(WorkoutPayload.serializer(), p)
        val tree = KonatusJson.parseToJsonElement(json).jsonObject
        assertEquals("1", tree["schema"]!!.jsonPrimitive.content)
        val step0 = KonatusJson.parseToJsonElement(json).jsonObject["steps"]!!.let { (it as kotlinx.serialization.json.JsonArray)[0].jsonObject }
        assertEquals(JsonNull, step0["distanceM"])
        assertEquals(p, KonatusJson.decodeFromString(WorkoutPayload.serializer(), json))
    }

    @Test fun `validation catches malformed interval workouts`() {
        val base = payload("walk:300", "jog:60")
        assertTrue(base.validate().isEmpty())
        assertTrue(base.copy(steps = emptyList()).validate().any { "without steps" in it })
        val both = base.copy(steps = listOf(base.steps[0].copy(distanceM = 400), base.steps[1]))
        assertTrue(both.validate().any { "exactly one" in it })
        val neither = base.copy(steps = listOf(base.steps[0].copy(durationSec = null), base.steps[1]))
        assertTrue(neither.validate().any { "exactly one" in it })
        val gap = base.copy(steps = listOf(base.steps[0], base.steps[1].copy(index = 5)))
        assertTrue(gap.validate().any { "0..n-1" in it })
        assertTrue(base.copy(schema = 2).validate().any { "schema" in it })
        assertTrue(base.copy(rev = 0).validate().any { "rev" in it })
        assertTrue(base.copy(workoutId = "").validate().any { "workoutId" in it })
    }

    @Test fun `steps are ordered by index even when sent out of order`() {
        val p = payload("walk:300", "jog:60", "walk:120")
        val shuffled = p.copy(steps = p.steps.reversed())
        assertEquals(listOf(0, 1, 2), shuffled.orderedSteps.map { it.index })
        assertTrue(shuffled.validate().isEmpty())
    }

    @Test fun `session result matches the spec 5_2 shape`() {
        val r = SessionResult(
            sessionId = "uuid-v4",
            workoutId = "slot-412-w3d1",
            planId = "couch_to_5k",
            watchAppVersion = "0.1.0+1",
            base = ResultBase(rev = 1765300000123, week = 3, day = 1, column = 1, slotId = 412),
            startedAt = "2026-12-17T18:02:11-03:00",
            finishedAt = "2026-12-17T18:14:40-03:00",
            steps = listOf(
                StepResult(0, "seconds", 300, 300, 300, false, 0),
                StepResult(1, "seconds", 60, null, null, true, 0),
            ),
        )
        val json = KonatusJson.encodeToString(SessionResult.serializer(), r)
        val o = KonatusJson.parseToJsonElement(json).jsonObject
        assertEquals("1", o["schema"]!!.jsonPrimitive.content)
        assertEquals("completed", o["status"]!!.jsonPrimitive.content)
        assertEquals(setOf("rev", "week", "day", "column", "slotId"), o["base"]!!.jsonObject.keys)
        val skipped = (o["steps"] as kotlinx.serialization.json.JsonArray)[1].jsonObject
        assertEquals(JsonNull, skipped["performed"])
        assertEquals(JsonNull, skipped["elapsedSec"])
        assertEquals(setOf("index", "unit", "prescribed", "performed", "elapsedSec", "skipped", "repeatCount"), skipped.keys)
        assertEquals(r, KonatusJson.decodeFromString(SessionResult.serializer(), json))
    }

    @Test fun `ack parses with unknown fields and defaults`() {
        val a = KonatusJson.decodeFromString(
            AckPayload.serializer(),
            """{"schema":1,"workoutRev":42,"results":[{"sessionId":"s1","outcome":"applied","extra":true}],"phone":"x"}""",
        )
        assertEquals(42L, a.workoutRev)
        assertEquals("applied", a.results.single().outcome)
        assertEquals(AckPayload(), KonatusJson.decodeFromString(AckPayload.serializer(), "{}"))
    }

    @Test fun `result path helpers`() {
        assertEquals("/konatus/v1/result/abc", KonatusProtocol.resultPath("abc"))
        assertEquals("abc", KonatusProtocol.sessionIdFromResultPath("/konatus/v1/result/abc"))
        assertEquals(null, KonatusProtocol.sessionIdFromResultPath("/konatus/v1/workout"))
    }
}
