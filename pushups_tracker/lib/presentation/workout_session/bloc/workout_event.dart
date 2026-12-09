part of 'workout_bloc.dart';

abstract class WorkoutEvent extends Equatable {
  const WorkoutEvent();
  @override
  List<Object?> get props => [];
}

/// Start a fresh workout, or resume a saved incomplete one when
/// [resumeWorkoutId] is given (week/day/column are then read from the DB).
class WorkoutStarted extends WorkoutEvent {
  final int week;
  final int day;
  final int column;
  final int? slotId;
  final int? resumeWorkoutId;

  const WorkoutStarted({
    required this.week,
    required this.day,
    required this.column,
    this.slotId,
    this.resumeWorkoutId,
  });

  @override
  List<Object?> get props => [week, day, column, slotId, resumeWorkoutId];
}

/// Restore an interrupted session from a [SessionStore] snapshot.
class WorkoutRestored extends WorkoutEvent {
  final Map<String, dynamic> snapshot;
  const WorkoutRestored(this.snapshot);

  @override
  List<Object?> get props => [snapshot];
}

class RepAdded extends WorkoutEvent {
  const RepAdded();
}

class RepRemoved extends WorkoutEvent {
  const RepRemoved();
}

class SetCompleted extends WorkoutEvent {
  const SetCompleted();
}

/// Complete the current step whatever its type. Rep steps behave like
/// [SetCompleted] ([performed] overrides the tapped count); timed/distance
/// segments record [performed] (default: the prescribed amount) and advance
/// to the next step without a rest.
class StepCompleted extends WorkoutEvent {
  final int? performed;
  const StepCompleted({this.performed});

  @override
  List<Object?> get props => [performed];
}

/// Move to the step at [index] (0-based); cancels a running rest.
class StepSelected extends WorkoutEvent {
  final int index;
  const StepSelected(this.index);

  @override
  List<Object?> get props => [index];
}

/// Run mode: start the clock of the current segment (the first one, or one
/// picked with [StepSelected]). Later segments start on their own as the
/// previous one ends (timed) or is marked done (distance).
class SegmentStarted extends WorkoutEvent {
  const SegmentStarted();
}

/// Run mode: periodic tick; the segment display and any auto-advance are
/// derived from the wall clock, so missed ticks (app in background) catch up.
class SegmentTicked extends WorkoutEvent {
  const SegmentTicked();
}

/// Run mode: freeze the running segment's clock. Segments that already ended
/// (e.g. while the app was in the background) are completed first.
class SegmentPaused extends WorkoutEvent {
  const SegmentPaused();
}

/// Run mode: continue a paused segment from where its countdown stopped (the
/// wall-clock deadlines move forward by the paused duration).
class SegmentResumed extends WorkoutEvent {
  const SegmentResumed();
}

class RestTicked extends WorkoutEvent {
  const RestTicked();
}

class RestExtended extends WorkoutEvent {
  final int seconds;
  const RestExtended(this.seconds);

  @override
  List<Object?> get props => [seconds];
}

class RestSkipped extends WorkoutEvent {
  const RestSkipped();
}

/// Persist the workout (complete or incomplete) and update the program state.
/// With [repeat] the same week/day is scheduled again at the next workout day
/// instead of advancing (or resuming) — the complement of skipping a slot.
class WorkoutSaved extends WorkoutEvent {
  final bool repeat;
  const WorkoutSaved({this.repeat = false});

  @override
  List<Object?> get props => [repeat];
}

/// Throw the in-memory session away (clears the crash-recovery snapshot).
class WorkoutDiscarded extends WorkoutEvent {
  const WorkoutDiscarded();
}
