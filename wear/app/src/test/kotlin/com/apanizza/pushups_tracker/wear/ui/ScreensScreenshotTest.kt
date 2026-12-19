package com.apanizza.pushups_tracker.wear.ui

import androidx.compose.runtime.Composable
import app.cash.paparazzi.DeviceConfig
import app.cash.paparazzi.Paparazzi
import com.apanizza.pushups_tracker.wear.core.session.Clock
import com.apanizza.pushups_tracker.wear.core.session.IdGenerator
import com.apanizza.pushups_tracker.wear.core.session.SessionEvent
import com.apanizza.pushups_tracker.wear.core.session.SessionReducer
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import com.apanizza.pushups_tracker.wear.core.ui.CompletionSummary
import com.apanizza.pushups_tracker.wear.core.ui.EmptyKind
import com.apanizza.pushups_tracker.wear.core.ui.SyncStatus
import com.apanizza.pushups_tracker.wear.ui.screens.ActiveActions
import com.apanizza.pushups_tracker.wear.ui.screens.ActiveScreen
import com.apanizza.pushups_tracker.wear.ui.screens.CompleteScreen
import com.apanizza.pushups_tracker.wear.ui.screens.EmptyScreen
import com.apanizza.pushups_tracker.wear.ui.screens.ReadyScreen
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.time.ZoneOffset

/**
 * Renders the 8 Astra states on round Wear screens (JVM, layoutlib; no emulator) so layout,
 * clipping and fontScale 1.3 can be reviewed: `./gradlew :app:recordPaparazziDebug`, PNGs in
 * app/src/test/snapshots/images (git-ignored). This is a render check, not a device test.
 */
@RunWith(Parameterized::class)
class ScreensScreenshotTest(private val label: String, private val device: DeviceConfig) {

    companion object {
        private val small = DeviceConfig.WEAR_OS_SMALL_ROUND
        private val large = DeviceConfig.WEAR_OS_SMALL_ROUND.copy(screenWidth = 454, screenHeight = 454)

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun devices() = listOf(
            arrayOf("small", small),
            arrayOf("large", large),
            arrayOf("small_font130", small.copy(fontScale = 1.3f)),
        )
    }

    @get:Rule
    val paparazzi = Paparazzi(deviceConfig = device, theme = "android:Theme.DeviceDefault.NoActionBar")

    private var now = 1_765_990_931_000L
    private val reducer = SessionReducer(Clock { now }, IdGenerator { "s" }, ZoneOffset.ofHours(-3), "0.1.0+1")
    private val noop = ActiveActions({}, {}, {}, {}, {}, {}, {}, {}, {})
    private val w1d1 = SampleWorkouts.c25kW1D1(rev = 1)
    private val w12 = SampleWorkouts.c25kW12D1(rev = 1)

    private fun shot(name: String, content: @Composable () -> Unit) = paparazzi.snapshot(name = "${label}_$name") { content() }

    private fun started(p: com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload): WorkoutSession =
        reducer.reduce(WorkoutSession.ready(p), SessionEvent.Start).state

    @Test
    fun screens() {
        val t0 = now
        shot("01_ready") { ReadyScreen(w1d1, voiceAvailable = true, onStart = {}) }

        val walk = started(w1d1)
        shot("02_running_walk") { ActiveScreen(walk, false, t0 + 48_000, false, noop) }

        // Interval 3 (jog... index 2 is walk in W1D1; use index 1 = jog) with 42 s left.
        val jog = reducer.reduce(walk, SessionEvent.Tick(t0 + 300_000)).state
        shot("03_running_jog") { ActiveScreen(jog, false, t0 + 318_000, false, noop) }

        var dist = started(w12)
        dist = reducer.reduce(dist, SessionEvent.Tick(t0 + 300_000)).state
        shot("04_running_distance") { ActiveScreen(dist, false, t0 + 300_000 + 754_000, false, noop) }

        now = t0 + 318_000
        val paused = reducer.reduce(jog, SessionEvent.Pause).state
        shot("05_paused") { ActiveScreen(paused, false, now, false, noop) }
        shot("06_cancel_confirm") { ActiveScreen(paused, true, now, false, noop) }

        shot("07_complete") {
            CompleteScreen(CompletionSummary("s", 18, 18, 2040), SyncStatus.SYNCING, hasNext = false, onNext = {})
        }
        shot("08_empty") { EmptyScreen(EmptyKind.NO_WORKOUT, onDebugSample = null) }
        shot("09_gate") { EmptyScreen(EmptyKind.GATE, onDebugSample = null) }
        shot("10_running_ambient") { ActiveScreen(jog, false, t0 + 318_000, true, noop) }
    }
}
