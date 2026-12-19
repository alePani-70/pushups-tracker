package com.apanizza.pushups_tracker.wear.core.model

import com.apanizza.pushups_tracker.wear.core.payload
import kotlin.test.Test
import kotlin.test.assertEquals

class FormatTest {
    @Test fun clock() {
        assertEquals("0:00", Format.clock(0))
        assertEquals("0:42", Format.clock(42))
        assertEquals("4:12", Format.clock(252))
        assertEquals("34:00", Format.clock(2040))
        assertEquals("1:02:03", Format.clock(3723))
        assertEquals("0:00", Format.clock(-5))
    }

    @Test fun `remaining seconds round up`() {
        assertEquals(0, Format.remainingSeconds(0))
        assertEquals(1, Format.remainingSeconds(1))
        assertEquals(60, Format.remainingSeconds(60_000))
        assertEquals(61, Format.remainingSeconds(60_001))
    }

    @Test fun distance() {
        assertEquals("400 m", Format.distance(400))
        assertEquals("4.00 km", Format.distance(4000))
        assertEquals("4.50 km", Format.distance(4500))
        assertEquals("4.00" to "km", Format.distanceParts(4000))
        assertEquals("400" to "m", Format.distanceParts(400))
    }

    @Test fun `step short and summary`() {
        val p = payload("walk:300", "jog:60", "walk:120", "jog@4000")
        assertEquals("5:00 walk", Format.stepShort(p.steps[0]))
        assertEquals("1:00 jog", Format.stepShort(p.steps[1]))
        assertEquals("4.00 km jog", Format.stepShort(p.steps[3]))
        assertEquals("4 intervals · 8 min · 4.00 km", Format.summary(p))
        assertEquals("Week 3 · Day 1", Format.subtitle(p))
        assertEquals("Week 2 · Day 3", Format.subtitle(p.copy(subtitle = null, week = 2, day = 3)))
    }
}
