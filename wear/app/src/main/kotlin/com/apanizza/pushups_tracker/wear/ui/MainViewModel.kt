package com.apanizza.pushups_tracker.wear.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.session.CancelChoice
import com.apanizza.pushups_tracker.wear.core.session.SessionEvent
import com.apanizza.pushups_tracker.wear.core.session.SessionStatus
import com.apanizza.pushups_tracker.wear.core.ui.ScreenModel
import com.apanizza.pushups_tracker.wear.core.ui.WatchScreen
import com.apanizza.pushups_tracker.wear.graph
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

class MainViewModel(app: Application) : AndroidViewModel(app) {
    private val g = app.graph
    private val loaded = MutableStateFlow(g.isReady)
    private val confirmingCancel = MutableStateFlow(false)
    private val _now = MutableStateFlow(g.clock.now())

    /** Wall clock for countdowns; refreshed 4×/s while the UI is alive. */
    val now: StateFlow<Long> = _now.asStateFlow()

    val screen: StateFlow<WatchScreen> = combine(
        loaded, g.repository.state, g.engine.session, g.engine.lastFinished, confirmingCancel,
    ) { l, snapshot, session, finished, confirming ->
        ScreenModel.derive(l, snapshot, session, finished, confirming && session?.status == SessionStatus.PAUSED)
    }.stateIn(viewModelScope, SharingStarted.Eagerly, WatchScreen.Loading)

    init {
        viewModelScope.launch {
            g.awaitReady()
            loaded.value = true
        }
        viewModelScope.launch {
            while (isActive) {
                val t = g.clock.now()
                _now.value = t
                if (g.engine.session.value?.status == SessionStatus.RUNNING) g.engine.dispatch(SessionEvent.Tick(t))
                delay(250)
            }
        }
    }

    fun voiceAvailable(workout: WorkoutPayload): Boolean = g.voiceIndex.covers(workout)

    /** Activity resumed: catch up and re-sync with the phone. */
    fun onResume() {
        viewModelScope.launch {
            g.awaitReady()
            g.engine.restore()
            runCatching { g.repository.syncNow() }
        }
    }

    fun refreshNow() { _now.value = g.clock.now() }

    fun start() = viewModelScope.launch { g.engine.start() }
    private fun send(e: SessionEvent) = viewModelScope.launch { g.engine.dispatch(e) }
    fun pause() = send(SessionEvent.Pause)
    fun resume() = send(SessionEvent.Resume)
    fun skip() = send(SessionEvent.Skip)
    fun done() = send(SessionEvent.Done)
    fun repeatPrevious() = send(SessionEvent.RepeatPrevious)
    fun askCancel() { confirmingCancel.value = true }
    fun keepPaused() { confirmingCancel.value = false }
    fun startOver() { confirmingCancel.value = false; send(SessionEvent.CancelConfirmed(CancelChoice.START_OVER)) }
    fun notToday() { confirmingCancel.value = false; send(SessionEvent.CancelConfirmed(CancelChoice.NOT_TODAY)) }
    fun dismissComplete() = g.engine.dismissFinished()

    fun loadDebugSample(name: String) = viewModelScope.launch {
        SampleWorkouts.byName(name, rev = g.clock.now())?.let { g.repository.onWorkoutReceived(it) }
    }
}
