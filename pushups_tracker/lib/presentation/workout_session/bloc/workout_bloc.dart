import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import '../../../data/database.dart';
import '../../../data/plan.dart';
import '../../../domain/models/plan_day.dart';
import '../../../domain/models/workout_state.dart';
import '../../../services/app_settings.dart';
import '../../../services/notification_service.dart';
import '../../../services/progression_service.dart';
import '../../../services/session_store.dart';

part 'workout_event.dart';
part 'workout_state_bloc.dart';

/// State machine: initial → active ⇄ resting → … → complete → saving → saved.
///
/// The session runs on the day's [PlanStep]s (one [SetState] per step). The
/// event path is driven by the step type: rep steps use the strength flow
/// (RepAdded/RepRemoved, SetCompleted → rest timer → next set); timed and
/// distance segments complete via [StepCompleted] and chain straight into the
/// next segment without a rest. [StepSelected] moves to any step by index.
///
/// The rest timer is wall-clock based: `restEndsAt` is fixed when a set ends
/// and the displayed countdown is derived from it on every tick, so time spent
/// with the app in the background is accounted for. A local notification is
/// scheduled for the end of each rest so the cue works with the screen off.
/// Every meaningful state change is snapshotted through [SessionStore] for
/// crash recovery.
///
/// Run mode reuses the same pattern for segments: [SegmentStarted] fixes
/// `segmentStartedAt` (+ `segmentEndsAt` for timed segments), [SegmentTicked]
/// derives the countdown / elapsed display from the wall clock and auto-advances
/// every timed segment whose end has passed — each next segment starts exactly
/// when the previous one ended, so a session left in the background catches up
/// correctly. Distance segments never auto-advance: they end on [StepCompleted].
class WorkoutBloc extends Bloc<WorkoutEvent, WorkoutBlocState> {
  final AppDatabase _db;
  final Plan _plan;
  final ProgressionService _progression;
  final SessionStore _sessions;
  final NotificationService _notifications;
  final AppSettings _settings;
  final DateTime Function() _now;
  Timer? _restTimer;
  Timer? _segmentTimer;

  /// [clock] is injectable for tests (defaults to the wall clock).
  WorkoutBloc(
    this._db,
    this._plan,
    this._progression,
    this._sessions,
    this._notifications,
    this._settings, {
    DateTime Function()? clock,
  })  : _now = clock ?? DateTime.now,
        super(const WorkoutBlocState()) {
    on<WorkoutStarted>(_onStarted);
    on<WorkoutRestored>(_onRestored);
    on<RepAdded>(_onRepAdded);
    on<RepRemoved>(_onRepRemoved);
    on<SetCompleted>(_onSetCompleted);
    on<StepCompleted>(_onStepCompleted);
    on<StepSelected>(_onStepSelected);
    on<SegmentStarted>(_onSegmentStarted);
    on<SegmentTicked>(_onSegmentTicked);
    on<SegmentPaused>(_onSegmentPaused);
    on<SegmentResumed>(_onSegmentResumed);
    on<RestTicked>(_onRestTicked);
    on<RestExtended>(_onRestExtended);
    on<RestSkipped>(_onRestSkipped);
    on<WorkoutSaved>(_onSaved);
    on<WorkoutDiscarded>(_onDiscarded);
  }

  // ------------------------------------------------------------ snapshots

  @override
  void onChange(Change<WorkoutBlocState> change) {
    super.onChange(change);
    if (_shouldSnapshot(change.currentState, change.nextState)) {
      final next = change.nextState;
      unawaited(_sessions.save({
        'planId': _plan.id,
        'workout': next.workout!.toJson(),
        'slotId': next.slotId,
        'savedAt': _now().toIso8601String(),
      }));
    }
  }

  bool _shouldSnapshot(WorkoutBlocState prev, WorkoutBlocState next) {
    final ws = next.workout;
    if (ws == null) return false;
    switch (next.status) {
      case WorkoutBlocStatus.active:
      case WorkoutBlocStatus.resting:
      case WorkoutBlocStatus.complete:
        break;
      default:
        return false;
    }
    // Skip writes where only the countdown number changed; restEndsAt (and
    // segmentStartedAt/EndsAt) already capture everything needed to restore.
    final prevWs = prev.workout;
    if (prevWs != null &&
        prev.status == next.status &&
        prevWs.copyWith(
              restSecondsRemaining: ws.restSecondsRemaining,
              segmentSecondsRemaining: ws.segmentSecondsRemaining,
              segmentSecondsElapsed: ws.segmentSecondsElapsed,
            ) ==
            ws) {
      return false;
    }
    return true;
  }

  // ------------------------------------------------------------ helpers

  int _restFor(int week, int day) => _plan.planFor(week: week, day: day)?.restSeconds ?? 60;

  static SetState _stepState(PlanStep step) => switch (step) {
        RepStep s => SetState(index: s.index, prescribed: s.reps, isPlus: s.isPlus),
        RunSegmentStep s => SetState(
            index: s.index,
            prescribed: s.target,
            isPlus: false,
            unit: s.unit,
            pace: s.pace,
          ),
      };

  int _remaining(DateTime? endsAt) {
    if (endsAt == null) return 0;
    final ms = endsAt.difference(_now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  WorkoutState _advanceToNextSet(WorkoutState ws) => ws.copyWith(
        status: WorkoutStatus.active,
        currentSetIndex: ws.currentSetIndex + 1,
        restSecondsRemaining: 0,
        clearRestEndsAt: true,
      );

  void _startRestTimer() {
    _restTimer?.cancel();
    _restTimer = Timer.periodic(const Duration(seconds: 1), (_) => add(const RestTicked()));
  }

  /// Schedules the screen-off cue one second after the rest ends. If the app is
  /// in the foreground the tick at 0 cancels it first, so it only shows when
  /// the in-app timer could not.
  void _scheduleRestAlert(WorkoutState ws) {
    final endsAt = ws.restEndsAt;
    if (endsAt == null || !_settings.timerAlerts) return;
    final next = ws.nextSet;
    final body = next == null ? 'Back to it!' : 'Next: Set ${next.index + 1} — ${next.label} reps';
    unawaited(_notifications.scheduleRestEnd(at: endsAt.add(const Duration(seconds: 1)), body: body));
  }

  void _cancelRestAlert() => unawaited(_notifications.cancelRestEnd());

  // ------------------------------------------------------------ start / restore

  Future<void> _onStarted(WorkoutStarted event, Emitter<WorkoutBlocState> emit) async {
    if (event.resumeWorkoutId != null) {
      await _resume(event, emit);
      return;
    }

    final day = _plan.planFor(week: event.week, day: event.day, column: event.column);
    if (day == null) {
      emit(state.copyWith(status: WorkoutBlocStatus.error, error: 'Invalid workout day'));
      return;
    }

    emit(state.copyWith(
      workout: WorkoutState(
        week: event.week,
        day: event.day,
        column: day.column ?? event.column,
        status: WorkoutStatus.active,
        sets: [for (final step in day.steps) _stepState(step)],
        restDurationSeconds: day.restSeconds,
        startedAt: _now(),
      ),
      status: WorkoutBlocStatus.active,
      slotId: event.slotId,
    ));
  }

  Future<void> _resume(WorkoutStarted event, Emitter<WorkoutBlocState> emit) async {
    final workout = await _db.getWorkout(event.resumeWorkoutId!);
    if (workout == null) {
      emit(state.copyWith(status: WorkoutBlocStatus.error, error: 'Workout to resume was not found'));
      return;
    }
    final rows = await _db.getStepsForWorkout(workout.id);
    final sets = rows
        .map((r) => SetState(
              index: r.stepIndex,
              prescribed: r.prescribed,
              isPlus: r.isPlus,
              performed: r.performed,
              restExtendedSec: r.restExtendedSec,
              unit: r.unit,
              pace: r.pace,
              dbId: r.id,
              elapsedSec: r.elapsedSec,
            ))
        .toList();
    var idx = sets.indexWhere((s) => s.performed == null);
    if (idx < 0) idx = sets.isEmpty ? 0 : sets.length - 1;

    emit(state.copyWith(
      workout: WorkoutState(
        week: workout.week,
        day: workout.day,
        column: workout.column,
        status: WorkoutStatus.active,
        sets: sets,
        currentSetIndex: idx,
        restDurationSeconds: _restFor(workout.week, workout.day),
        workoutId: workout.id,
        startedAt: workout.startedAt ?? _now(),
      ),
      status: WorkoutBlocStatus.active,
      slotId: event.slotId,
    ));
  }

  void _onRestored(WorkoutRestored event, Emitter<WorkoutBlocState> emit) {
    final snapshotPlan = event.snapshot['planId'] as String?;
    if (snapshotPlan != null && snapshotPlan != _plan.id) {
      unawaited(_sessions.clear());
      emit(state.copyWith(status: WorkoutBlocStatus.error, error: 'Saved session belongs to another plan'));
      return;
    }
    final WorkoutState ws;
    try {
      ws = WorkoutState.fromJson(Map<String, dynamic>.from(event.snapshot['workout'] as Map));
    } catch (_) {
      unawaited(_sessions.clear());
      emit(state.copyWith(status: WorkoutBlocStatus.error, error: 'Saved session could not be restored'));
      return;
    }
    final slotId = event.snapshot['slotId'] as int?;

    switch (ws.status) {
      case WorkoutStatus.resting:
        final remaining = _remaining(ws.restEndsAt);
        if (remaining <= 0) {
          _cancelRestAlert();
          emit(state.copyWith(
            workout: _advanceToNextSet(ws),
            status: WorkoutBlocStatus.active,
            slotId: slotId,
          ));
        } else {
          emit(state.copyWith(
            workout: ws.copyWith(restSecondsRemaining: remaining),
            status: WorkoutBlocStatus.resting,
            slotId: slotId,
          ));
          _startRestTimer();
        }
        break;
      case WorkoutStatus.complete:
        emit(state.copyWith(workout: ws, status: WorkoutBlocStatus.complete, slotId: slotId));
        break;
      case WorkoutStatus.active when ws.isSegmentRunning:
        // A segment was running: replay the wall clock (may finish segments or
        // the session). A paused segment stays frozen until SegmentResumed.
        final (caught, _) = _catchUp(ws);
        emit(state.copyWith(
          workout: caught,
          status: caught.status == WorkoutStatus.complete ? WorkoutBlocStatus.complete : WorkoutBlocStatus.active,
          slotId: slotId,
        ));
        if (caught.isSegmentRunning && !caught.isSegmentPaused) {
          _scheduleSegmentAlerts(caught);
          _startSegmentTimer();
        } else {
          _cancelSegmentAlerts(caught);
        }
        break;
      default:
        emit(state.copyWith(
          workout: ws.copyWith(status: WorkoutStatus.active, clearRestEndsAt: true),
          status: WorkoutBlocStatus.active,
          slotId: slotId,
        ));
    }
  }

  // ------------------------------------------------------------ reps

  void _onRepAdded(RepAdded event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active) return;
    final current = ws.currentSet;
    if (current == null || !current.isReps) return;

    final updated = [...ws.sets];
    updated[ws.currentSetIndex] = current.copyWith(performed: (current.performed ?? 0) + 1);
    emit(state.copyWith(workout: ws.copyWith(sets: updated)));
  }

  void _onRepRemoved(RepRemoved event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active) return;
    final current = ws.currentSet;
    if (current == null || !current.isReps || (current.performed ?? 0) <= 0) return;

    final updated = [...ws.sets];
    updated[ws.currentSetIndex] = current.copyWith(performed: current.performed! - 1);
    emit(state.copyWith(workout: ws.copyWith(sets: updated)));
  }

  // ------------------------------------------------------------ sets & rest

  void _onSetCompleted(SetCompleted event, Emitter<WorkoutBlocState> emit) {
    final current = state.workout?.currentSet;
    if (current != null && !current.isReps) {
      _completeSegment(null, emit);
      return;
    }
    _completeRepStep(null, emit);
  }

  void _onStepCompleted(StepCompleted event, Emitter<WorkoutBlocState> emit) {
    final current = state.workout?.currentSet;
    if (current == null) return;
    if (current.isReps) {
      _completeRepStep(event.performed, emit);
    } else {
      _completeSegment(event.performed, emit);
    }
  }

  /// Timed / distance segment done: record it (prescribed unless the caller
  /// reports otherwise) and move straight to the next segment — no rest.
  /// A segment whose clock was started also records the seconds actually
  /// spent on it (`elapsedSec`, frozen while paused); otherwise it stays null.
  void _completeSegment(int? performed, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active) return;
    final current = ws.currentSet!;
    final updated = [...ws.sets];
    updated[ws.currentSetIndex] = SetState(
      index: current.index,
      prescribed: current.prescribed,
      isPlus: current.isPlus,
      performed: performed ?? current.prescribed,
      restExtendedSec: current.restExtendedSec,
      unit: current.unit,
      pace: current.pace,
      dbId: current.dbId,
      // Explicit null when not started: copyWith cannot clear a value left
      // over from an earlier run of the same segment (StepSelected redo).
      // Computed from the wall clock, not the last tick: a Done tap right
      // after a background resume must not record a stale 0.
      elapsedSec: _segmentElapsed(ws),
    );
    _cancelSegmentAlerts(ws);
    if (ws.isLastSet) {
      _segmentTimer?.cancel();
      emit(state.copyWith(
        workout: ws.copyWith(sets: updated, status: WorkoutStatus.complete, clearRestEndsAt: true, clearSegment: true),
        status: WorkoutBlocStatus.complete,
      ));
      return;
    }
    final wasRunning = ws.isSegmentRunning;
    var next = _advanceToNextSet(ws.copyWith(sets: updated, clearSegment: true));
    // Mid-session "Done" / end-early: the next segment starts right away
    // (also when the finished segment was paused: the pause ends with it).
    if (wasRunning) next = _startSegment(next, _now());
    emit(state.copyWith(workout: next));
    if (next.isSegmentRunning) {
      _scheduleSegmentAlerts(next);
      if (ws.isSegmentPaused) _startSegmentTimer();
    }
  }

  // ------------------------------------------------------------ run segments

  /// Seconds a running segment has actually taken (frozen while paused), or
  /// null when its clock never started.
  int? _segmentElapsed(WorkoutState ws) {
    final startedAt = ws.segmentStartedAt;
    if (startedAt == null) return null;
    final seconds = (ws.segmentPausedAt ?? _now()).difference(startedAt).inSeconds;
    return seconds < 0 ? 0 : seconds;
  }

  /// Starts the clock of the current segment at [at].
  WorkoutState _startSegment(WorkoutState ws, DateTime at) {
    final seg = ws.currentSet!;
    final endsAt = seg.isTimed ? at.add(Duration(seconds: seg.prescribed)) : null;
    return _withSegmentDisplay(ws.copyWith(segmentStartedAt: at, segmentEndsAt: endsAt));
  }

  /// Derives countdown / elapsed display values from the wall clock (frozen
  /// at `segmentPausedAt` while paused).
  WorkoutState _withSegmentDisplay(WorkoutState ws) {
    final startedAt = ws.segmentStartedAt;
    if (startedAt == null) return ws;
    final reference = ws.segmentPausedAt ?? _now();
    final elapsedMs = reference.difference(startedAt).inMilliseconds;
    final endsAt = ws.segmentEndsAt;
    final remainingMs = endsAt == null ? 0 : endsAt.difference(reference).inMilliseconds;
    return ws.copyWith(
      segmentSecondsRemaining: remainingMs <= 0 ? 0 : (remainingMs / 1000).ceil(),
      segmentSecondsElapsed: elapsedMs <= 0 ? 0 : elapsedMs ~/ 1000,
    );
  }

  /// Completes every timed segment whose end has passed; each following
  /// segment starts at the previous end (not at "now"). Stops at a distance
  /// segment, a segment still running, or the end of the session.
  /// Returns the new state and whether any segment auto-advanced.
  (WorkoutState, bool) _catchUp(WorkoutState start) {
    if (start.isSegmentPaused) return (_withSegmentDisplay(start), false);
    final now = _now();
    var ws = start;
    var advanced = false;
    while (true) {
      final seg = ws.currentSet;
      final endsAt = ws.segmentEndsAt;
      if (seg == null || !seg.isTimed || endsAt == null || now.isBefore(endsAt)) break;
      final sets = [...ws.sets];
      // Ran to its end: the time spent is exactly the prescribed duration.
      sets[ws.currentSetIndex] = seg.copyWith(performed: seg.prescribed, elapsedSec: seg.prescribed);
      advanced = true;
      if (ws.isLastSet) {
        return (
          ws.copyWith(sets: sets, status: WorkoutStatus.complete, clearRestEndsAt: true, clearSegment: true),
          true,
        );
      }
      ws = _startSegment(_advanceToNextSet(ws.copyWith(sets: sets, clearSegment: true)), endsAt);
    }
    return (_withSegmentDisplay(ws), advanced);
  }

  void _startSegmentTimer() {
    _segmentTimer?.cancel();
    _segmentTimer = Timer.periodic(const Duration(seconds: 1), (_) => add(const SegmentTicked()));
  }

  /// Schedules screen-off alerts for the chain of timed segments ahead (up to
  /// the next distance segment, whose end is unknown). Each fires one second
  /// after its segment ends; in the foreground the tick cancels them first.
  void _scheduleSegmentAlerts(WorkoutState ws) {
    var endsAt = ws.segmentEndsAt;
    if (endsAt == null || ws.isSegmentPaused || !_settings.timerAlerts) return;
    for (var i = ws.currentSetIndex; i < ws.sets.length && ws.sets[i].isTimed; i++) {
      final next = i + 1 < ws.sets.length ? ws.sets[i + 1] : null;
      final body = next == null ? 'Session complete. Great job!' : 'Next: ${next.labelIn(_settings.units)}';
      unawaited(_notifications.scheduleSegmentEnd(
        stepIndex: i,
        at: endsAt!.add(const Duration(seconds: 1)),
        body: body,
      ));
      if (next == null || !next.isTimed) break;
      endsAt = endsAt.add(Duration(seconds: next.prescribed));
    }
  }

  void _cancelSegmentAlerts(WorkoutState ws) {
    if (!ws.isRunSession) return;
    unawaited(_notifications.cancelSegmentEnds(ws.sets.length));
  }

  void _onSegmentStarted(SegmentStarted event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active || ws.isSegmentRunning) return;
    final seg = ws.currentSet;
    if (seg == null || seg.isReps) return;
    final running = _startSegment(ws, _now());
    emit(state.copyWith(workout: running));
    _scheduleSegmentAlerts(running);
    _startSegmentTimer();
  }

  void _onSegmentTicked(SegmentTicked event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active || !ws.isSegmentRunning || ws.isSegmentPaused) {
      _segmentTimer?.cancel();
      return;
    }
    _emitCaughtUp(ws, emit);
  }

  /// Applies [_catchUp] to [ws]: emits the result, fires one advance cue when
  /// segments ended, and keeps the screen-off alerts in sync.
  void _emitCaughtUp(WorkoutState ws, Emitter<WorkoutBlocState> emit) {
    final (next, advanced) = _catchUp(ws);
    if (advanced) {
      _cancelSegmentAlerts(ws);
      if (next.status == WorkoutStatus.complete) {
        _segmentTimer?.cancel();
        emit(state.copyWith(workout: next, status: WorkoutBlocStatus.complete, segmentCue: state.segmentCue + 1));
        return;
      }
      emit(state.copyWith(workout: next, segmentCue: state.segmentCue + 1));
      _scheduleSegmentAlerts(next);
    } else if (next != ws) {
      emit(state.copyWith(workout: next));
    }
  }

  /// Freeze the running segment. Expirations up to "now" are applied first,
  /// so a pause right after returning from the background lands on the
  /// segment that is actually running.
  void _onSegmentPaused(SegmentPaused event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active || !ws.isSegmentRunning || ws.isSegmentPaused) return;
    _emitCaughtUp(ws, emit);
    final caught = state.workout!;
    if (caught.status != WorkoutStatus.active || !caught.isSegmentRunning) return;
    _segmentTimer?.cancel();
    _cancelSegmentAlerts(caught);
    emit(state.copyWith(workout: _withSegmentDisplay(caught.copyWith(segmentPausedAt: _now()))));
  }

  /// Continue a paused segment: its deadlines move forward by the paused
  /// duration, then the regular wall-clock path (ticks, catch-up, alerts) runs.
  void _onSegmentResumed(SegmentResumed event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active || !ws.isSegmentPaused) return;
    final pausedFor = _now().difference(ws.segmentPausedAt!);
    final shift = pausedFor.isNegative ? Duration.zero : pausedFor;
    final resumed = ws.copyWith(
      segmentStartedAt: ws.segmentStartedAt!.add(shift),
      segmentEndsAt: ws.segmentEndsAt?.add(shift),
      clearSegmentPause: true,
    );
    emit(state.copyWith(workout: _withSegmentDisplay(resumed)));
    _emitCaughtUp(resumed, emit);
    final current = state.workout!;
    if (current.status == WorkoutStatus.active && current.isSegmentRunning) {
      _scheduleSegmentAlerts(current);
      _startSegmentTimer();
    }
  }

  /// Jump to any step by index (e.g. redo a segment or skip ahead). A running
  /// rest is cancelled; the session stays active.
  void _onStepSelected(StepSelected event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null) return;
    if (ws.status != WorkoutStatus.active && ws.status != WorkoutStatus.resting) return;
    if (event.index < 0 || event.index >= ws.sets.length) return;
    _restTimer?.cancel();
    _cancelRestAlert();
    // Run mode: the picked segment waits for SegmentStarted.
    _segmentTimer?.cancel();
    _cancelSegmentAlerts(ws);
    emit(state.copyWith(
      workout: ws.copyWith(
        status: WorkoutStatus.active,
        currentSetIndex: event.index,
        restSecondsRemaining: 0,
        clearRestEndsAt: true,
        clearSegment: true,
      ),
      status: WorkoutBlocStatus.active,
    ));
  }

  void _completeRepStep(int? performed, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.active) return;
    final current = ws.currentSet;
    if (current == null) return;

    // A set that was ended is "attempted": store 0 rather than null.
    final updated = [...ws.sets];
    updated[ws.currentSetIndex] = current.copyWith(performed: performed ?? current.performed ?? 0);

    if (ws.isLastSet) {
      _restTimer?.cancel();
      _cancelRestAlert();
      emit(state.copyWith(
        workout: ws.copyWith(sets: updated, status: WorkoutStatus.complete, clearRestEndsAt: true),
        status: WorkoutBlocStatus.complete,
      ));
      return;
    }

    final restSeconds = _restFor(ws.week, ws.day);
    final resting = ws.copyWith(
      sets: updated,
      status: WorkoutStatus.resting,
      restSecondsRemaining: restSeconds,
      restDurationSeconds: restSeconds,
      restEndsAt: _now().add(Duration(seconds: restSeconds)),
    );
    emit(state.copyWith(workout: resting, status: WorkoutBlocStatus.resting));
    _scheduleRestAlert(resting);
    _startRestTimer();
  }

  void _onRestTicked(RestTicked event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.resting) {
      _restTimer?.cancel();
      return;
    }
    final remaining = _remaining(ws.restEndsAt);
    if (remaining <= 0) {
      _restTimer?.cancel();
      _cancelRestAlert();
      emit(state.copyWith(workout: _advanceToNextSet(ws), status: WorkoutBlocStatus.active));
    } else if (remaining != ws.restSecondsRemaining) {
      emit(state.copyWith(workout: ws.copyWith(restSecondsRemaining: remaining)));
    }
  }

  void _onRestExtended(RestExtended event, Emitter<WorkoutBlocState> emit) {
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.resting || ws.restEndsAt == null) return;

    final updated = [...ws.sets];
    final current = updated[ws.currentSetIndex];
    updated[ws.currentSetIndex] = current.copyWith(restExtendedSec: current.restExtendedSec + event.seconds);

    final endsAt = ws.restEndsAt!.add(Duration(seconds: event.seconds));
    final extended = ws.copyWith(
      sets: updated,
      restEndsAt: endsAt,
      restSecondsRemaining: _remaining(endsAt),
      restDurationSeconds: ws.restDurationSeconds + event.seconds,
    );
    emit(state.copyWith(workout: extended));
    _scheduleRestAlert(extended);
  }

  void _onRestSkipped(RestSkipped event, Emitter<WorkoutBlocState> emit) {
    _restTimer?.cancel();
    final ws = state.workout;
    if (ws == null || ws.status != WorkoutStatus.resting) return;
    _cancelRestAlert();
    emit(state.copyWith(workout: _advanceToNextSet(ws), status: WorkoutBlocStatus.active));
  }

  // ------------------------------------------------------------ persistence

  Future<void> _onSaved(WorkoutSaved event, Emitter<WorkoutBlocState> emit) async {
    final ws = state.workout;
    if (ws == null || state.status == WorkoutBlocStatus.saving || state.status == WorkoutBlocStatus.saved) {
      return;
    }
    _restTimer?.cancel();
    _cancelRestAlert();
    _segmentTimer?.cancel();
    _cancelSegmentAlerts(ws);
    emit(state.copyWith(status: WorkoutBlocStatus.saving));

    final isComplete = ws.status == WorkoutStatus.complete;
    final now = _now();
    final workoutStatus = isComplete ? 'completed' : 'incomplete';
    int? slotId = state.slotId;

    try {
      await _db.transaction(() async {
        // Ad-hoc workout (no slot): create one so history stays relational.
        slotId ??= await _db.insertSlot(ScheduledSlotsCompanion(
          planId: Value(_plan.id),
          dueAt: Value(now),
          week: Value(ws.week),
          day: Value(ws.day),
          kind: const Value('workout'),
          status: const Value('pending'),
        ));

        if (ws.workoutId != null) {
          await _db.updateWorkoutStatus(ws.workoutId!, workoutStatus, finishedAt: now);
          for (final set in ws.sets) {
            if (set.dbId != null) {
              await _db.updateStepResult(set.dbId!,
                  performed: set.performed, restExtendedSec: set.restExtendedSec, elapsedSec: set.elapsedSec);
            } else {
              await _db.insertStep(_stepCompanion(ws.workoutId!, set));
            }
          }
        } else {
          final workoutId = await _db.insertWorkout(WorkoutsCompanion(
            scheduledSlotId: Value(slotId!),
            planId: Value(_plan.id),
            week: Value(ws.week),
            day: Value(ws.day),
            column: Value(ws.column),
            status: Value(workoutStatus),
            startedAt: Value(ws.startedAt ?? now),
            finishedAt: Value(now),
          ));
          for (final set in ws.sets) {
            await _db.insertStep(_stepCompanion(workoutId, set));
          }
        }
      });

      await _sessions.clear();

      String? message;
      if (isComplete) {
        await _db.updateSlotStatus(slotId!, 'done');
        if (event.repeat) {
          await _progression.repeatWorkout(week: ws.week, day: ws.day);
          message = 'Saved. Week ${ws.week} · Day ${ws.day + 1} will repeat at your next workout slot.';
        } else {
          final route = await _progression.onWorkoutCompleted(
            week: ws.week,
            day: ws.day,
            column: ws.column,
          );
          message = route.message;
        }
      } else if (event.repeat) {
        // Redo from scratch: the partial session stays in history (abandoned),
        // and the same workout is scheduled fresh for the next slot.
        await _db.updateSlotStatus(slotId!, 'rescheduled');
        await _progression.repeatWorkout(week: ws.week, day: ws.day);
        message = 'Saved as incomplete. Week ${ws.week} · Day ${ws.day + 1} will start fresh at your next workout slot.';
      } else {
        await _progression.onWorkoutIncomplete(slotId: slotId!);
        final stepNoun = ws.isRunSession ? 'segment' : 'set';
        message = 'Saved. Resume from $stepNoun ${ws.completedSets + 1} at your next workout slot.';
      }

      emit(state.copyWith(status: WorkoutBlocStatus.saved, message: message));
    } catch (e) {
      emit(state.copyWith(
        status: isComplete ? WorkoutBlocStatus.complete : WorkoutBlocStatus.active,
        error: 'Could not save workout: $e',
      ));
    }
  }

  WorkoutStepsCompanion _stepCompanion(int workoutId, SetState set) => WorkoutStepsCompanion(
        workoutId: Value(workoutId),
        stepIndex: Value(set.index),
        unit: Value(set.unit),
        pace: Value(set.pace),
        prescribed: Value(set.prescribed),
        isPlus: Value(set.isPlus),
        performed: Value(set.performed),
        restExtendedSec: Value(set.restExtendedSec),
        elapsedSec: Value(set.elapsedSec),
      );

  Future<void> _onDiscarded(WorkoutDiscarded event, Emitter<WorkoutBlocState> emit) async {
    _restTimer?.cancel();
    _cancelRestAlert();
    _segmentTimer?.cancel();
    if (state.workout != null) _cancelSegmentAlerts(state.workout!);
    await _sessions.clear();
    if (state.workout == null) return;
    emit(state.copyWith(
      workout: state.workout!.copyWith(status: WorkoutStatus.abandoned),
      status: WorkoutBlocStatus.abandoned,
    ));
  }

  @override
  Future<void> close() {
    _restTimer?.cancel();
    _segmentTimer?.cancel();
    return super.close();
  }
}
