package com.apanizza.pushups_tracker.wear.core.sync

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class OutboxMachineTest {
    private val e0 = OutboxMachine.create("s1", "w1", 7, "{}", now = 100)

    @Test fun `new entries are pending and need sending`() {
        assertEquals(OutboxState.PENDING, e0.state)
        assertEquals(0, e0.attempts)
        assertTrue(OutboxMachine.needsSend(e0))
    }

    @Test fun `successful put moves to SENT, failures stay PENDING and count attempts`() {
        val failed = OutboxMachine.onSendAttempt(e0, success = false, now = 200, error = "boom")
        assertEquals(OutboxState.PENDING, failed.state)
        assertEquals(1, failed.attempts)
        assertEquals("boom", failed.lastError)
        val sent = OutboxMachine.onSendAttempt(failed, success = true, now = 300)
        assertEquals(OutboxState.SENT, sent.state)
        assertEquals(2, sent.attempts)
        assertNull(sent.lastError)
        assertEquals(300, sent.updatedAt)
        assertTrue(OutboxMachine.needsSend(sent), "SENT is re-put on reconnection until the phone confirms")
    }

    @Test fun `acks advance monotonically`() {
        val sent = OutboxMachine.onSendAttempt(e0, true, 1)
        val received = OutboxMachine.onAck(sent, "received", 2)
        assertEquals(OutboxState.RECEIVED, received.state)
        assertFalse(OutboxMachine.needsSend(received))
        val applied = OutboxMachine.onAck(received, "applied", 3)
        assertEquals(OutboxState.APPLIED, applied.state)
        assertTrue(applied.state.terminal)
        assertSame(applied, OutboxMachine.onAck(applied, "received", 4), "late received after applied is ignored")
        assertSame(applied, OutboxMachine.onAck(applied, "rejected", 5), "terminal states are final")
    }

    @Test fun `terminal outcomes`() {
        for ((outcome, state) in listOf(
            "applied" to OutboxState.APPLIED,
            "duplicate" to OutboxState.DUPLICATE,
            "recorded_only" to OutboxState.RECORDED_ONLY,
            "rejected" to OutboxState.REJECTED,
        )) {
            val e = OutboxMachine.onAck(e0, outcome, 9)
            assertEquals(state, e.state)
            assertTrue(e.state.terminal)
            assertFalse(OutboxMachine.needsSend(e))
        }
    }

    @Test fun `ack can arrive before the put is confirmed`() {
        assertEquals(OutboxState.APPLIED, OutboxMachine.onAck(e0, "applied", 1).state)
    }

    @Test fun `unknown outcomes are ignored`() {
        assertSame(e0, OutboxMachine.onAck(e0, "maybe", 1))
    }

    @Test fun `send attempts do not touch received or terminal entries`() {
        val received = OutboxMachine.onAck(e0, "received", 1)
        assertSame(received, OutboxMachine.onSendAttempt(received, true, 2))
        val applied = OutboxMachine.onAck(e0, "applied", 1)
        assertSame(applied, OutboxMachine.onSendAttempt(applied, false, 2))
    }
}
