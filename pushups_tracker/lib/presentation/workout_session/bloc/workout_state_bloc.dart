part of 'workout_bloc.dart';

enum WorkoutBlocStatus { initial, active, resting, complete, saving, saved, abandoned, error }

class WorkoutBlocState extends Equatable {
  final WorkoutBlocStatus status;
  final WorkoutState? workout;

  /// Scheduled slot this session belongs to (null for ad-hoc workouts).
  final int? slotId;
  final String? error;

  /// Routing message produced after a successful save (e.g. what comes next).
  final String? message;

  /// Run mode: bumped once per tick that auto-advanced past one or more timed
  /// segments. The UI plays the advance cue when it changes (never per rebuild).
  final int segmentCue;

  const WorkoutBlocState({
    this.status = WorkoutBlocStatus.initial,
    this.workout,
    this.slotId,
    this.error,
    this.message,
    this.segmentCue = 0,
  });

  WorkoutBlocState copyWith({
    WorkoutBlocStatus? status,
    WorkoutState? workout,
    int? slotId,
    String? error,
    String? message,
    int? segmentCue,
  }) {
    return WorkoutBlocState(
      status: status ?? this.status,
      workout: workout ?? this.workout,
      slotId: slotId ?? this.slotId,
      // A new status clears a stale error unless a new one is supplied.
      error: error ?? (status != null && status != this.status ? null : this.error),
      message: message ?? this.message,
      segmentCue: segmentCue ?? this.segmentCue,
    );
  }

  @override
  List<Object?> get props => [status, workout, slotId, error, message, segmentCue];
}
