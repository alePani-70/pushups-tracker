package com.apanizza.pushups_tracker.wear

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.OffsetDateTime

/**
 * Small persistent state of the phone bridge, in `filesDir/wear/store.json`
 * (atomic writes): the last published WorkoutPayload and the outcomes of the
 * latest results, which together form the `/konatus/v1/ack` DataItem.
 *
 * Kept native (not in Drift) so the listener service can answer the watch
 * (`received`, re-publish on `/sync-request`) without starting Flutter.
 */
class WearStore private constructor(context: Context) {
    private val file = File(File(context.filesDir, "wear"), "store.json")

    data class AckEntry(val sessionId: String, val outcome: String, val at: String?, val message: String?)

    data class Published(
        val json: String,
        val rev: Long,
        val contentKey: String?,
        val kind: String?,
        val subtitle: String?,
        val publishedAt: Long,
    )

    @Synchronized
    fun published(): Published? {
        val o = read().optJSONObject("workout") ?: return null
        return Published(
            json = o.optString("json"),
            rev = o.optLong("rev"),
            contentKey = o.optStringOrNull("contentKey"),
            kind = o.optStringOrNull("kind"),
            subtitle = o.optStringOrNull("subtitle"),
            publishedAt = o.optLong("publishedAt"),
        )
    }

    @Synchronized
    fun savePublished(p: Published) {
        val doc = read()
        doc.put("workout", JSONObject().apply {
            put("json", p.json)
            put("rev", p.rev)
            put("contentKey", p.contentKey ?: JSONObject.NULL)
            put("kind", p.kind ?: JSONObject.NULL)
            put("subtitle", p.subtitle ?: JSONObject.NULL)
            put("publishedAt", p.publishedAt)
        })
        write(doc)
    }

    @Synchronized
    fun acks(): List<AckEntry> {
        val arr = read().optJSONArray("acks") ?: return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            val o = arr.optJSONObject(i) ?: return@mapNotNull null
            AckEntry(o.optString("sessionId"), o.optString("outcome"), o.optStringOrNull("at"), o.optStringOrNull("message"))
        }
    }

    fun outcomeFor(sessionId: String): String? = acks().lastOrNull { it.sessionId == sessionId }?.outcome

    /**
     * Records [outcome] for [sessionId] (latest last, at most [MAX_ACKS]).
     * A terminal outcome is never downgraded to `received`.
     */
    @Synchronized
    fun recordOutcome(sessionId: String, outcome: String, message: String? = null) {
        val current = acks()
        val previous = current.lastOrNull { it.sessionId == sessionId }
        if (outcome == "received" && previous != null && previous.outcome in WearProtocol.TERMINAL_OUTCOMES) return
        val next = (current.filterNot { it.sessionId == sessionId } +
            AckEntry(sessionId, outcome, OffsetDateTime.now().toString(), message)).takeLast(MAX_ACKS)
        val doc = read()
        doc.put("acks", JSONArray().apply {
            next.forEach { e ->
                put(JSONObject().apply {
                    put("sessionId", e.sessionId)
                    put("outcome", e.outcome)
                    put("at", e.at ?: JSONObject.NULL)
                    put("message", e.message ?: JSONObject.NULL)
                })
            }
        })
        write(doc)
    }

    @Synchronized
    fun lastSeenWatch(): Long = read().optLong("lastSeenWatch", 0L)

    @Synchronized
    fun touchWatch(now: Long = System.currentTimeMillis()) {
        write(read().put("lastSeenWatch", now))
    }

    /** The `/konatus/v1/ack` body: mirrors `AckPayload` in the watch's `:core`. */
    fun ackJson(): String = JSONObject().apply {
        put("schema", WearProtocol.SCHEMA)
        put("workoutRev", published()?.rev ?: JSONObject.NULL)
        put("results", JSONArray().apply {
            acks().forEach { e ->
                put(JSONObject().apply {
                    put("sessionId", e.sessionId)
                    put("outcome", e.outcome)
                    put("at", e.at ?: JSONObject.NULL)
                    put("message", e.message ?: JSONObject.NULL)
                })
            }
        })
    }.toString()

    private fun read(): JSONObject =
        runCatching { if (file.exists()) JSONObject(file.readText(Charsets.UTF_8)) else JSONObject() }.getOrDefault(JSONObject())

    private fun write(doc: JSONObject) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.writeText(doc.toString(), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.delete()
            tmp.renameTo(file)
        }
    }

    private fun JSONObject.optStringOrNull(key: String): String? = if (isNull(key)) null else optString(key)

    companion object {
        @Volatile private var instance: WearStore? = null

        /** One instance per process, so the listener service and the bridge share its lock. */
        fun get(context: Context): WearStore =
            instance ?: synchronized(this) { instance ?: WearStore(context.applicationContext).also { instance = it } }

        /** The ack DataItem only needs recent sessions; the watch keeps one result at a time. */
        const val MAX_ACKS = 20
    }
}
