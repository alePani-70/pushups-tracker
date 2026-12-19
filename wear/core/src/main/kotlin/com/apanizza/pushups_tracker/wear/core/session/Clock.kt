package com.apanizza.pushups_tracker.wear.core.session

import java.util.UUID

/** Wall-clock source, injectable for tests. */
fun interface Clock {
    fun now(): Long

    companion object {
        val System: Clock = Clock { java.lang.System.currentTimeMillis() }
    }
}

/** Session id source, injectable for tests. */
fun interface IdGenerator {
    fun newId(): String

    companion object {
        val Uuid: IdGenerator = IdGenerator { UUID.randomUUID().toString() }
    }
}
