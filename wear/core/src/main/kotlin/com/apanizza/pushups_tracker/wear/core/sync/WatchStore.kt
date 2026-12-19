package com.apanizza.pushups_tracker.wear.core.sync

/**
 * Local persistence. Every change is a whole-snapshot transaction so "finish" (result into
 * the outbox + active session cleared + workout marked done) is atomic. Room implements it
 * on the watch; [InMemoryWatchStore] backs the JVM tests.
 */
interface WatchStore {
    suspend fun read(): WatchSnapshot
    suspend fun update(transform: (WatchSnapshot) -> WatchSnapshot): WatchSnapshot
}

class InMemoryWatchStore(initial: WatchSnapshot = WatchSnapshot.EMPTY) : WatchStore {
    @Volatile var snapshot: WatchSnapshot = initial
        private set
    var writes: Int = 0
        private set

    override suspend fun read(): WatchSnapshot = snapshot

    @Synchronized
    private fun apply(transform: (WatchSnapshot) -> WatchSnapshot): WatchSnapshot {
        val next = transform(snapshot)
        if (next != snapshot) writes++
        snapshot = next
        return next
    }

    override suspend fun update(transform: (WatchSnapshot) -> WatchSnapshot): WatchSnapshot = apply(transform)
}
