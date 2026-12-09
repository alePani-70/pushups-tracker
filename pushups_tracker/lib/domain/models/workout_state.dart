import 'package:equatable/equatable.dart';

import 'plan_day.dart';
import 'units.dart';

enum WorkoutStatus { idle, active, resting, complete, abandoned }

class WorkoutState extends Equatable {
  final int week;
  final int day; // 0-based
  final int column;
  final int currentSetIndex;
  final int restSecondsRemaining;

  /// Prescribed rest for this day plus any extensions on the current rest.
  final int restDurationSeconds;

  /// Wall-clock instant at which the current rest ends (null when not resting).
  final DateTime? restEndsAt;

  /// Run mode: wall-clock instant the current segment started (null while the
  /// segment has not been started). Display values below are derived from it.
  final DateTime? segmentStartedAt;

  /// Run mode: wall-clock instant the current *timed* segment ends (null for
  /// distance segments and while not running).
  final DateTime? segmentEndsAt;

  /// Run mode: wall-clock instant the running segment was paused (null when
  /// not paused). While paused the display is derived from this instant
  /// instead of "now"; resuming shifts [segmentStartedAt]/[segmentEndsAt] by
  /// the paused duration.
  final DateTime? segmentPausedAt;

  /// Display-only countdown of the current timed segment (derived per tick).
  final int segmentSecondsRemaining;

  /// Display-only elapsed time of the current segment (derived per tick).
  final int segmentSecondsElapsed;
  final WorkoutStatus status;
  final List<SetState> sets;

  /// Database id when this state continues a previously saved workout.
  final int? workoutId;
  final DateTime? startedAt;

  const WorkoutState({
    required this.week,
    required this.day,
    required this.column,
    this.currentSetIndex = 0,
    this.restSecondsRemaining = 0,
    this.restDurationSeconds = 0,
    this.restEndsAt,
    this.segmentStartedAt,
    this.segmentEndsAt,
    this.segmentPausedAt,
    this.segmentSecondsRemaining = 0,
    this.segmentSecondsElapsed = 0,
    this.status = WorkoutStatus.idle,
    this.sets = const [],
    this.workoutId,
    this.startedAt,
  });

  WorkoutState copyWith({
    int? week,
    int? day,
    int? column,
    int? currentSetIndex,
    int? restSecondsRemaining,
    int? restDurationSeconds,
    DateTime? restEndsAt,
    bool clearRestEndsAt = false,
    DateTime? segmentStartedAt,
    DateTime? segmentEndsAt,
    DateTime? segmentPausedAt,
    bool clearSegmentPause = false,
    bool clearSegment = false,
    int? segmentSecondsRemaining,
    int? segmentSecondsElapsed,
    WorkoutStatus? status,
    List<SetState>? sets,
    int? workoutId,
    DateTime? startedAt,
  }) {
    return WorkoutState(
      week: week ?? this.week,
      day: day ?? this.day,
      column: column ?? this.column,
      currentSetIndex: currentSetIndex ?? this.currentSetIndex,
      restSecondsRemaining: restSecondsRemaining ?? this.restSecondsRemaining,
      restDurationSeconds: restDurationSeconds ?? this.restDurationSeconds,
      restEndsAt: clearRestEndsAt ? null : (restEndsAt ?? this.restEndsAt),
      // clearSegment resets the running segment; new values may be set in the same call.
      segmentStartedAt: segmentStartedAt ?? (clearSegment ? null : this.segmentStartedAt),
      segmentEndsAt: segmentEndsAt ?? (clearSegment ? null : this.segmentEndsAt),
      segmentPausedAt:
          segmentPausedAt ?? (clearSegment || clearSegmentPause ? null : this.segmentPausedAt),
      segmentSecondsRemaining:
          segmentSecondsRemaining ?? (clearSegment ? 0 : this.segmentSecondsRemaining),
      segmentSecondsElapsed: segmentSecondsElapsed ?? (clearSegment ? 0 : this.segmentSecondsElapsed),
      status: status ?? this.status,
      sets: sets ?? this.sets,
      workoutId: workoutId ?? this.workoutId,
      startedAt: startedAt ?? this.startedAt,
    );
  }

  /// Steps of the session (a strength set or a timed/distance segment).
  List<SetState> get steps => sets;
  SetState? get currentStep => currentSet;

  int get totalSets => sets.length;
  bool get isLastSet => currentSetIndex >= totalSets - 1;
  SetState? get currentSet => currentSetIndex < sets.length ? sets[currentSetIndex] : null;
  SetState? get nextSet => currentSetIndex + 1 < sets.length ? sets[currentSetIndex + 1] : null;
  int get completedSets => sets.where((s) => s.performed != null).length;
  int get totalReps => sets.fold<int>(0, (sum, s) => sum + (s.performed ?? 0));
  bool get hasAnyReps => sets.any((s) => (s.performed ?? 0) > 0);

  /// Run-mode session: every step is a timed or distance segment.
  bool get isRunSession => sets.isNotEmpty && sets.every((s) => !s.isReps);

  /// A segment is currently running (its clock started).
  bool get isSegmentRunning => segmentStartedAt != null;

  /// The running segment's clock is frozen (user pause).
  bool get isSegmentPaused => segmentStartedAt != null && segmentPausedAt != null;

  /// Seconds recorded on timed segments.
  int get totalSegmentSeconds =>
      sets.where((s) => s.isTimed).fold<int>(0, (sum, s) => sum + (s.performed ?? 0));

  /// Time actually spent on the session's segments: each segment's recorded
  /// [SetState.elapsedSec], falling back to the recorded seconds of a timed
  /// segment (snapshots / rows from before schema v4 have no elapsed time).
  int get totalElapsedSeconds => sets
      .where((s) => !s.isReps)
      .fold<int>(0, (sum, s) => sum + (s.elapsedSec ?? (s.isTimed ? s.performed ?? 0 : 0)));

  /// Meters recorded on distance segments (self-reported).
  int get totalSegmentMeters =>
      sets.where((s) => s.isDistance).fold<int>(0, (sum, s) => sum + (s.performed ?? 0));

  Map<String, dynamic> toJson() => {
        'week': week,
        'day': day,
        'column': column,
        'currentSetIndex': currentSetIndex,
        'restSecondsRemaining': restSecondsRemaining,
        'restDurationSeconds': restDurationSeconds,
        'restEndsAt': restEndsAt?.toIso8601String(),
        'segmentStartedAt': segmentStartedAt?.toIso8601String(),
        'segmentEndsAt': segmentEndsAt?.toIso8601String(),
        'segmentPausedAt': segmentPausedAt?.toIso8601String(),
        'status': status.name,
        'sets': sets.map((s) => s.toJson()).toList(),
        'workoutId': workoutId,
        'startedAt': startedAt?.toIso8601String(),
      };

  factory WorkoutState.fromJson(Map<String, dynamic> json) {
    return WorkoutState(
      week: json['week'] as int,
      day: json['day'] as int,
      column: json['column'] as int,
      currentSetIndex: json['currentSetIndex'] as int? ?? 0,
      restSecondsRemaining: json['restSecondsRemaining'] as int? ?? 0,
      restDurationSeconds: json['restDurationSeconds'] as int? ?? 0,
      restEndsAt: json['restEndsAt'] == null ? null : DateTime.parse(json['restEndsAt'] as String),
      segmentStartedAt:
          json['segmentStartedAt'] == null ? null : DateTime.parse(json['segmentStartedAt'] as String),
      segmentEndsAt: json['segmentEndsAt'] == null ? null : DateTime.parse(json['segmentEndsAt'] as String),
      segmentPausedAt:
          json['segmentPausedAt'] == null ? null : DateTime.parse(json['segmentPausedAt'] as String),
      status: WorkoutStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => WorkoutStatus.active,
      ),
      sets: (json['sets'] as List? ?? const [])
          .map((s) => SetState.fromJson(s as Map<String, dynamic>))
          .toList(),
      workoutId: json['workoutId'] as int?,
      startedAt: json['startedAt'] == null ? null : DateTime.parse(json['startedAt'] as String),
    );
  }

  @override
  List<Object?> get props => [
        week,
        day,
        column,
        currentSetIndex,
        restSecondsRemaining,
        restDurationSeconds,
        restEndsAt,
        segmentStartedAt,
        segmentEndsAt,
        segmentPausedAt,
        segmentSecondsRemaining,
        segmentSecondsElapsed,
        status,
        sets,
        workoutId,
        startedAt,
      ];
}

/// Runtime state of one step of a session. Strength sets use `unit = reps`;
/// run segments (phase 5 UI) use `seconds` or `meters` plus a [pace].
class SetState extends Equatable {
  final int index;
  final int prescribed;
  final bool isPlus;
  final int? performed;
  final int restExtendedSec;

  /// Unit of [prescribed]/[performed]: reps | seconds | meters.
  final String unit;

  /// Pace label of a run segment (walk | jog | run); null for strength sets.
  final String? pace;

  /// Row id in `workout_steps` when this step has already been persisted.
  final int? dbId;

  /// Seconds actually spent on a run segment (null when it was never started,
  /// for strength sets, and for steps recorded before schema v4).
  final int? elapsedSec;

  const SetState({
    required this.index,
    required this.prescribed,
    required this.isPlus,
    this.performed,
    this.restExtendedSec = 0,
    this.unit = 'reps',
    this.pace,
    this.dbId,
    this.elapsedSec,
  });

  bool get isReps => unit == 'reps';
  bool get isTimed => unit == 'seconds';
  bool get isDistance => unit == 'meters';

  SetState copyWith({
    int? index,
    int? prescribed,
    bool? isPlus,
    int? performed,
    int? restExtendedSec,
    String? unit,
    String? pace,
    int? dbId,
    int? elapsedSec,
  }) {
    return SetState(
      index: index ?? this.index,
      prescribed: prescribed ?? this.prescribed,
      isPlus: isPlus ?? this.isPlus,
      performed: performed ?? this.performed,
      restExtendedSec: restExtendedSec ?? this.restExtendedSec,
      unit: unit ?? this.unit,
      pace: pace ?? this.pace,
      dbId: dbId ?? this.dbId,
      elapsedSec: elapsedSec ?? this.elapsedSec,
    );
  }

  String get label {
    if (isTimed) return '${prescribed ~/ 60}:${(prescribed % 60).toString().padLeft(2, '0')} ${pace ?? ''}'.trim();
    if (isDistance) return '${RunSegmentStep.formatDistance(prescribed)} ${pace ?? ''}'.trim();
    return isPlus ? '$prescribed+' : '$prescribed';
  }

  /// [label] with distances in [units] (what the UI shows).
  String labelIn(UnitSystem units) =>
      isDistance ? '${RunSegmentStep.formatDistanceIn(prescribed, units)} ${pace ?? ''}'.trim() : label;

  Map<String, dynamic> toJson() => {
        'index': index,
        'prescribed': prescribed,
        'isPlus': isPlus,
        'performed': performed,
        'restExtendedSec': restExtendedSec,
        'unit': unit,
        'pace': pace,
        'dbId': dbId,
        'elapsedSec': elapsedSec,
      };

  /// Snapshots written before multi-plan support have no unit/pace: reps.
  factory SetState.fromJson(Map<String, dynamic> json) => SetState(
        index: json['index'] as int,
        prescribed: json['prescribed'] as int,
        isPlus: json['isPlus'] as bool? ?? false,
        performed: json['performed'] as int?,
        restExtendedSec: json['restExtendedSec'] as int? ?? 0,
        unit: json['unit'] as String? ?? 'reps',
        pace: json['pace'] as String?,
        dbId: json['dbId'] as int?,
        elapsedSec: json['elapsedSec'] as int?, // absent in pre-v4 snapshots
      );

  @override
  List<Object?> get props => [index, prescribed, isPlus, performed, restExtendedSec, unit, pace, dbId, elapsedSec];
}
