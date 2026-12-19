package com.apanizza.pushups_tracker.wear.voice

import android.content.res.AssetManager
import com.apanizza.pushups_tracker.wear.core.model.KonatusJson
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import kotlinx.serialization.Serializable

@Serializable
data class VoiceIndexDoc(
    val schema: Int = 1,
    val voice: String? = null,
    val label: String? = null,
    val locale: String? = null,
    val clips: Map<String, String> = emptyMap(),
)

/** `voiceKey -> asset path` map generated at build time from the phone's Dalia pack. */
class VoiceIndex(val doc: VoiceIndexDoc) {
    fun assetFor(key: String?): String? = key?.let { doc.clips[it] }

    /** True when every step of [payload] has a bundled clip. */
    fun covers(payload: WorkoutPayload): Boolean =
        payload.steps.isNotEmpty() && payload.steps.all { assetFor(it.voiceKey) != null }

    companion object {
        const val ASSET = "voice/voice_index.json"

        fun load(assets: AssetManager, log: (String) -> Unit = {}): VoiceIndex = runCatching {
            assets.open(ASSET).use { KonatusJson.decodeFromString(VoiceIndexDoc.serializer(), it.readBytes().toString(Charsets.UTF_8)) }
        }.onFailure { log("voice index unavailable: $it") }
            .getOrDefault(VoiceIndexDoc())
            .let(::VoiceIndex)
    }
}
