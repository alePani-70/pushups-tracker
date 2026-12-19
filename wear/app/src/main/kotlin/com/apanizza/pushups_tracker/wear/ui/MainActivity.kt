package com.apanizza.pushups_tracker.wear.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.ambient.AmbientLifecycleObserver
import com.apanizza.pushups_tracker.wear.BuildConfig
import com.apanizza.pushups_tracker.wear.core.ui.WatchScreen
import com.apanizza.pushups_tracker.wear.ui.screens.ActiveActions
import com.apanizza.pushups_tracker.wear.ui.screens.ActiveScreen
import com.apanizza.pushups_tracker.wear.ui.screens.CompleteScreen
import com.apanizza.pushups_tracker.wear.ui.screens.EmptyScreen
import com.apanizza.pushups_tracker.wear.ui.screens.ReadyScreen

class MainActivity : ComponentActivity() {
    private val vm: MainViewModel by viewModels()
    private val ambient = mutableStateOf(false)

    private val ambientObserver = AmbientLifecycleObserver(
        this,
        object : AmbientLifecycleObserver.AmbientLifecycleCallback {
            override fun onEnterAmbient(ambientDetails: AmbientLifecycleObserver.AmbientDetails) { ambient.value = true }
            override fun onExitAmbient() { ambient.value = false; vm.refreshNow() }
            override fun onUpdateAmbient() { vm.refreshNow() }
        },
    )

    private val notificationPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        lifecycle.addObserver(ambientObserver)
        setContent {
            val screen by vm.screen.collectAsStateWithLifecycle()
            val now by vm.now.collectAsStateWithLifecycle()
            WatchApp(screen, now, ambient.value)
        }
    }

    override fun onResume() {
        super.onResume()
        vm.onResume()
    }

    /** The ongoing-activity notification needs POST_NOTIFICATIONS on API 33+; asked at first START. */
    private fun startWorkout() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        vm.start()
    }

    @Composable
    private fun WatchApp(screen: WatchScreen, now: Long, isAmbient: Boolean) {
        when (screen) {
            WatchScreen.Loading -> WatchCanvas { }
            is WatchScreen.Empty -> EmptyScreen(screen.kind, if (BuildConfig.DEBUG) { name: String -> vm.loadDebugSample(name) } else null)
            is WatchScreen.Ready -> ReadyScreen(screen.workout, vm.voiceAvailable(screen.workout), ::startWorkout)
            is WatchScreen.Complete -> CompleteScreen(screen.summary, screen.sync, screen.hasNextWorkout, vm::dismissComplete)
            is WatchScreen.Active -> {
                BackHandler(enabled = screen.confirmingCancel) { vm.keepPaused() }
                ActiveScreen(
                    session = screen.session,
                    confirmingCancel = screen.confirmingCancel,
                    now = now,
                    ambient = isAmbient,
                    actions = ActiveActions(
                        onRepeatPrevious = { vm.repeatPrevious() },
                        onPause = { vm.pause() },
                        onSkip = { vm.skip() },
                        onDone = { vm.done() },
                        onResume = { vm.resume() },
                        onCancel = vm::askCancel,
                        onStartOver = vm::startOver,
                        onNotToday = vm::notToday,
                        onKeepPaused = vm::keepPaused,
                    ),
                )
            }
        }
    }
}
