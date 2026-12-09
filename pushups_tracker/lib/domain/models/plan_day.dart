import 'units.dart' show UnitSystem;
import 'units.dart' as units_fmt show formatDistance;

/// Domain model of one training day, shared by every plan kind (spec §4.1).
///
/// A [PlanDay] is a list of typed [PlanStep]s: strength plans produce
/// [RepStep]s (column already resolved), interval plans produce
/// [RunSegmentStep]s measured by time or by distance.
sealed class PlanStep {
  final int index; // 0-based position within the day
  final String? notes;

  const PlanStep({required this.index, this.notes});

  /// Unit of [target]: `reps` | `seconds` | `meters` (matches `workout_steps.unit`).
  String get unit;

  /// The prescribed amount in [unit].
  int get target;

  /// Short label for summaries, e.g. "9+" or "1:00 jog".
  String get label;

  /// [label] with distances rendered in [units] (what the UI shows).
  String labelIn(UnitSystem units) => label;
}

/// One prescribed strength set (column resolved at read time).
class RepStep extends PlanStep {
  final int reps;
  final bool isPlus;

  const RepStep({required super.index, required this.reps, required this.isPlus, super.notes});

  @override
  String get unit => 'reps';

  @override
  int get target => reps;

  @override
  String get label => isPlus ? '$reps+' : '$reps';
}

/// One interval segment, measured by exactly one of [durationSec] / [distanceM].
class RunSegmentStep extends PlanStep {
  final int? durationSec;
  final int? distanceM;
  final String pace; // walk | jog | run

  const RunSegmentStep({
    required super.index,
    required this.pace,
    this.durationSec,
    this.distanceM,
    super.notes,
  }) : assert((durationSec == null) != (distanceM == null), 'exactly one of durationSec/distanceM');

  bool get isTimed => durationSec != null;
  bool get isDistance => distanceM != null;

  @override
  String get unit => isTimed ? 'seconds' : 'meters';

  @override
  int get target => durationSec ?? distanceM!;

  /// Nominal pace per level, used only for display estimates of distance
  /// segments (no pace is ever measured): walk 10:00/km, jog 6:30/km, run 5:00/km.
  static const Map<String, int> nominalSecondsPerKm = {'walk': 600, 'jog': 390, 'run': 300};

  /// Seconds this segment is expected to take (exact for timed segments).
  int get estimatedSeconds =>
      durationSec ?? (distanceM! * (nominalSecondsPerKm[pace] ?? nominalSecondsPerKm['jog']!) / 1000).round();

  @override
  String get label => isTimed ? '${formatClock(durationSec!)} $pace' : '${formatDistance(distanceM!)} $pace';

  @override
  String labelIn(UnitSystem units) => isTimed ? label : '${formatDistanceIn(distanceM!, units)} $pace';

  static String formatClock(int seconds) => '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  static String formatDistance(int meters) => meters >= 1000 && meters % 100 == 0
      ? '${(meters / 1000).toStringAsFixed(meters % 1000 == 0 ? 0 : 1)} km'
      : '$meters m';

  /// The shared user-facing distance formatter ("1.20 km" / "0.75 mi").
  /// [formatDistance] above is the compact plan-content form ("400 m").
  static String formatDistanceIn(int meters, UnitSystem units) => units_fmt.formatDistance(meters, units);
}

/// What one workout day looks like (for a specific column on strength plans):
/// the content shown in the Workout Preview (spec §3.8) and the Next Up card.
class PlanDay {
  final int week;
  final int day; // 0-based

  /// 1-based column; null on column-less plans.
  final int? column;
  final String columnLabel; // e.g. "6-10"; empty when unknown / column-less
  final int restSeconds;
  final String? notes;
  final List<PlanStep> steps;

  const PlanDay({
    required this.week,
    required this.day,
    required this.column,
    required this.columnLabel,
    required this.restSeconds,
    required this.steps,
    this.notes,
  });

  bool get isRunDay => steps.isNotEmpty && steps.every((s) => s is RunSegmentStep);

  /// Strength sets of the day (empty for run days).
  List<RepStep> get sets => steps.whereType<RepStep>().toList(growable: false);

  List<RunSegmentStep> get segments => steps.whereType<RunSegmentStep>().toList(growable: false);

  int get stepCount => steps.length;
  int get setCount => sets.length;
  int get totalMinReps => sets.fold<int>(0, (sum, s) => sum + s.reps);

  /// Strength (spec §3.8): ≈ 2 s per rep + rest × (sets − 1).
  /// Run: sum of segment durations (distance segments at nominal pace).
  Duration get estimatedDuration {
    if (isRunDay) {
      return Duration(seconds: segments.fold<int>(0, (sum, s) => sum + s.estimatedSeconds));
    }
    return Duration(seconds: totalMinReps * 2 + restSeconds * (setCount - 1).clamp(0, setCount));
  }

  int get estimatedMinutes => (estimatedDuration.inSeconds / 60).ceil();

  /// Strength: "10 · 12 · 7 · 7 · 9+". Run: "1:00 jog · 1:30 walk ×4" (a
  /// repeated pattern is collapsed).
  String get summary => summaryIn(null);

  /// [summary] with distances in [units] (null = compact plan-content form).
  String summaryIn(UnitSystem? units) {
    final labels = steps.map((s) => units == null ? s.label : s.labelIn(units)).toList();
    if (!isRunDay) return labels.join(' · ');
    for (var period = 1; period <= labels.length ~/ 2; period++) {
      if (labels.length % period != 0) continue;
      var repeats = true;
      for (var i = period; i < labels.length && repeats; i++) {
        repeats = labels[i] == labels[i % period];
      }
      if (repeats) return '${labels.take(period).join(' · ')} ×${labels.length ~/ period}';
    }
    return labels.join(' · ');
  }

  /// One short human line for lists (plan browser, Next up). Strength days keep
  /// the compact set string ("10 · 12 · 7 · 7 · 9+"); run days never print
  /// their segments — those live on the workout detail screen.
  String get shortDescription {
    if (!isRunDay) return summary;
    final paces = segments.map((s) => s.pace).toSet();
    if (segments.any((s) => s.isDistance)) {
      return paces.contains('run') ? 'Distance run' : 'Distance jog';
    }
    if (paces.contains('run')) return paces.contains('jog') ? 'Jog/run intervals' : 'Run intervals';
    if (paces.contains('jog')) return paces.contains('walk') ? 'Walk/jog intervals' : 'Steady jog';
    return 'Walk';
  }

  /// Meta line under [shortDescription]: "18 segments · ~34 min" for run
  /// days, "Rest 60 s · min 38 reps · ~9 min" for strength days.
  String get metaLine => isRunDay
      ? '$stepCount segments · ~$estimatedMinutes min'
      : 'Rest $restSeconds s · min $totalMinReps reps · ~$estimatedMinutes min';

  String get title => 'Week $week · Day ${day + 1}';

  String get columnTitle {
    if (column == null) return '';
    return columnLabel.isEmpty ? 'Column $column' : 'Column $column · $columnLabel';
  }
}
