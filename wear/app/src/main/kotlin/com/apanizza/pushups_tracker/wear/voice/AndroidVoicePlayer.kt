package com.apanizza.pushups_tracker.wear.voice

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import java.util.concurrent.atomic.AtomicInteger

/**
 * Plays one Dalia clip at a time (spec §4/§6.3).
 *
 * Built for transitions that fire with the screen off (exact alarm -> receiver -> engine):
 * - A partial wake lock is taken synchronously in [play] (before the alarm receiver returns)
 *   and held until the clip completes, fails, is stopped or the watchdog expires, so the CPU
 *   cannot sleep between `prepareAsync` and the end of the clip. MediaPlayer's own wake mode
 *   only covers the playing phase.
 * - Audio focus: AUDIOFOCUS_GAIN_TRANSIENT (music pauses, like the phone coach); if denied,
 *   AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK; if still denied the clip plays anyway (logged):
 *   a missed cue is worse than overlapping audio.
 * - USAGE_MEDIA + CONTENT_TYPE_SPEECH: routed to connected Bluetooth audio, else the speaker.
 * - A key without a bundled clip is logged and skipped; it never throws.
 * Every step logs `voice: ...` (tag KonatusWatch) so logcat can tell where a cue was lost.
 * All MediaPlayer work runs on the main looper.
 */
class AndroidVoicePlayer(
    private val context: Context,
    private val index: () -> VoiceIndex,
    private val log: (String) -> Unit = {},
) {
    private val audioManager = context.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private val wakeLock: PowerManager.WakeLock =
        context.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Konatus:voice")
            .apply { setReferenceCounted(false) }

    /** play() calls posted but not yet started; a stop() in between must not drop the wake lock. */
    private val queuedPlays = AtomicInteger(0)
    private var player: MediaPlayer? = null
    private var focus: AudioFocusRequest? = null
    private var generation = 0
    private val watchdog = Runnable {
        log("voice: FAIL watchdog released a stalled clip")
        releaseOnMain()
    }

    fun play(key: String?) {
        // Synchronous on purpose: the caller may be an alarm receiver about to finish.
        queuedPlays.incrementAndGet()
        runCatching { wakeLock.acquire(WAKE_TIMEOUT_MS) }.onFailure { log("voice: wake lock failed: $it") }
        log("voice: request '$key'")
        main.post {
            queuedPlays.decrementAndGet()
            playOnMain(key)
        }
    }

    fun stop() {
        main.post {
            if (player != null) log("voice: stop")
            releaseOnMain()
        }
    }

    private fun gainName(gain: Int) =
        if (gain == AudioManager.AUDIOFOCUS_GAIN_TRANSIENT) "transient" else "transient_may_duck"

    private fun requestFocus(key: String?): AudioFocusRequest? {
        for (gain in intArrayOf(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)) {
            val request = AudioFocusRequest.Builder(gain)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener({ change ->
                    // Only a permanent loss stops the cue; transient losses let it finish.
                    if (change == AudioManager.AUDIOFOCUS_LOSS) {
                        log("voice: focus lost permanently, stopping")
                        releaseOnMain()
                    }
                }, main)
                .build()
            val result = runCatching { audioManager.requestAudioFocus(request) }
                .getOrDefault(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
            if (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                log("voice: focus granted (${gainName(gain)}) for '$key'")
                return request
            }
            log("voice: focus ${gainName(gain)} denied (result=$result) for '$key'")
        }
        log("voice: playing '$key' without audio focus")
        return null
    }

    private fun playOnMain(key: String?) {
        releaseOnMain(keepWakeLock = true)
        val asset = index().assetFor(key)
        if (asset == null) {
            log("voice: no bundled clip for key '$key' (continuing silently)")
            releaseWakeLockIfIdle()
            return
        }
        val gen = ++generation
        focus = requestFocus(key)
        val mp = MediaPlayer()
        player = mp
        try {
            context.assets.openFd(asset).use { afd -> mp.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length) }
            mp.setAudioAttributes(attributes)
            mp.setWakeMode(context, PowerManager.PARTIAL_WAKE_LOCK)
            mp.setOnPreparedListener {
                if (gen == generation && player === it) {
                    it.start()
                    log("voice: started '$key' (${it.duration} ms)")
                }
            }
            mp.setOnCompletionListener {
                if (gen == generation && player === it) {
                    log("voice: completed '$key'")
                    releaseOnMain()
                }
            }
            mp.setOnErrorListener { p, what, extra ->
                log("voice: FAIL MediaPlayer error $what/$extra on '$key'")
                if (gen == generation && player === p) releaseOnMain()
                true
            }
            mp.prepareAsync()
            main.removeCallbacks(watchdog)
            main.postDelayed(watchdog, WATCHDOG_MS)
            log("voice: preparing '$key' -> $asset")
        } catch (e: Exception) {
            log("voice: FAIL cannot play '$key': $e")
            releaseOnMain()
        }
    }

    private fun releaseOnMain(keepWakeLock: Boolean = false) {
        main.removeCallbacks(watchdog)
        player?.let { runCatching { it.reset() }; runCatching { it.release() } }
        player = null
        focus?.let { runCatching { audioManager.abandonAudioFocusRequest(it) } }
        focus = null
        if (!keepWakeLock) releaseWakeLockIfIdle()
    }

    private fun releaseWakeLockIfIdle() {
        if (queuedPlays.get() == 0 && player == null && wakeLock.isHeld) runCatching { wakeLock.release() }
    }

    private companion object {
        /** Clips are a few seconds; this bounds playback if a callback never arrives. */
        const val WATCHDOG_MS = 20_000L
        const val WAKE_TIMEOUT_MS = 25_000L
    }
}
