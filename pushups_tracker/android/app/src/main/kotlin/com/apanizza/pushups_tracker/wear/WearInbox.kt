package com.apanizza.pushups_tracker.wear

import android.content.Context
import java.io.File
import java.net.URLDecoder
import java.net.URLEncoder

/**
 * Results received from the watch while Flutter may not be running (spec §5.3):
 * `filesDir/wear/inbox/<sessionId>.json`, written atomically (temp file + rename),
 * holding the SessionResult JSON exactly as received. Flutter drains it through
 * [WearBridge]; rejected results are moved to `filesDir/wear/rejected/` for diagnosis.
 */
class WearInbox private constructor(context: Context) {
    private val root = File(context.filesDir, "wear")
    private val inboxDir = File(root, "inbox")
    private val rejectedDir = File(root, "rejected")

    data class Entry(val sessionId: String, val json: String)

    @Synchronized
    fun write(sessionId: String, json: String) {
        inboxDir.mkdirs()
        val target = fileFor(inboxDir, sessionId)
        val tmp = File(inboxDir, target.name + ".tmp")
        tmp.writeText(json, Charsets.UTF_8)
        if (!tmp.renameTo(target)) {
            target.delete()
            if (!tmp.renameTo(target)) throw IllegalStateException("could not move ${tmp.name} into the inbox")
        }
    }

    @Synchronized
    fun contains(sessionId: String): Boolean = fileFor(inboxDir, sessionId).exists()

    @Synchronized
    fun list(): List<Entry> {
        val files = inboxDir.listFiles { f -> f.isFile && f.name.endsWith(".json") } ?: return emptyList()
        return files.sortedBy { it.name }.mapNotNull { f ->
            runCatching { Entry(decodeName(f.name.removeSuffix(".json")), f.readText(Charsets.UTF_8)) }.getOrNull()
        }
    }

    @Synchronized
    fun count(): Int = inboxDir.listFiles { f -> f.isFile && f.name.endsWith(".json") }?.size ?: 0

    @Synchronized
    fun remove(sessionId: String) {
        fileFor(inboxDir, sessionId).delete()
    }

    /** Keeps the JSON under `wear/rejected/` and drops it from the inbox. */
    @Synchronized
    fun reject(sessionId: String) {
        val source = fileFor(inboxDir, sessionId)
        if (!source.exists()) return
        rejectedDir.mkdirs()
        val target = fileFor(rejectedDir, sessionId)
        target.delete()
        if (!source.renameTo(target)) {
            source.copyTo(target, overwrite = true)
            source.delete()
        }
    }

    private fun fileFor(dir: File, sessionId: String) = File(dir, encodeName(sessionId) + ".json")

    companion object {
        @Volatile private var instance: WearInbox? = null

        /** One instance per process, so the listener service and the bridge share its lock. */
        fun get(context: Context): WearInbox =
            instance ?: synchronized(this) { instance ?: WearInbox(context.applicationContext).also { instance = it } }

        /** Session ids are UUIDs; anything else is URL-encoded so it is always a safe file name. */
        fun encodeName(sessionId: String): String = URLEncoder.encode(sessionId, "UTF-8")

        fun decodeName(name: String): String = URLDecoder.decode(name, "UTF-8")
    }
}
