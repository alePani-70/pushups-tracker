import '../domain/models/plan_day.dart';

/// The kind of a training plan (schema v2).
enum PlanKind { strengthSets, runIntervals }

/// Per-plan accessor (spec §4.2 `Plan planFor(String planId)`). Services take
/// this instead of the repository so they always resolve the plan a row
/// belongs to.
typedef PlanLookup = Plan Function(String planId);

/// A parsed and validated training plan (one JSON file under `assets/plans/`).
///
/// Schema v2: each day has a `steps` list. Strength plans use
/// `{type: "set", reps: [...per column], isPlus}`; running plans use
/// `{type: "segment", durationSec | distanceM, pace, notes?}`.
/// Validation throws [FormatException] naming the plan and the broken path.
class Plan {
  final String id;
  final String name;
  final PlanKind kind;
  final String unit; // reps | seconds | meters (of the plan's steps)
  final String exerciseSingular;
  final String exercisePlural;
  final Map<String, dynamic> _doc;

  /// Schema version of the plan file (2 for all v2 plans).
  int get version => _doc['version'] as int? ?? 0;

  /// Short description for the plan picker (optional in the file).
  String get description => _doc['description'] as String? ?? '';

  /// Optional plan-level note.
  String? get notes => _doc['notes'] as String?;

  /// Where the program comes from (attribution), e.g. "hundredpushups.com".
  String? get source => _doc['source'] as String?;

  bool get isStrength => kind == PlanKind.strengthSets;

  Plan._({
    required this.id,
    required this.name,
    required this.kind,
    required this.unit,
    required this.exerciseSingular,
    required this.exercisePlural,
    required Map<String, dynamic> doc,
  }) : _doc = doc;

  factory Plan.fromJson(Map<String, dynamic> doc, {required String source}) {
    final version = doc['version'];
    if (version != 2) {
      throw FormatException('Plan "$source": unsupported version $version (expected 2)');
    }
    final id = doc['id'];
    if (id is! String || id.isEmpty) {
      throw FormatException('Plan "$source": missing id');
    }
    final name = doc['name'];
    if (name is! String || name.isEmpty) {
      throw FormatException('Plan "$source": missing name');
    }
    final kindRaw = doc['kind'];
    final kind = switch (kindRaw) {
      'strength_sets' => PlanKind.strengthSets,
      'run_intervals' => PlanKind.runIntervals,
      _ => throw FormatException('Plan "$source": unknown kind "$kindRaw"'),
    };

    final weeksRaw = doc['weeks'];
    if (weeksRaw is! List || weeksRaw.isEmpty) {
      throw FormatException('Plan "$source": missing weeks');
    }
    final exercise = (doc['exercise'] as Map?)?.cast<String, dynamic>() ?? const {};
    final plan = Plan._(
      id: id,
      name: name,
      kind: kind,
      unit: doc['unit'] as String? ?? (kind == PlanKind.strengthSets ? 'reps' : 'seconds'),
      exerciseSingular: exercise['singular'] as String? ?? '',
      exercisePlural: exercise['plural'] as String? ?? '',
      doc: doc,
    );
    plan._validate(source);
    return plan;
  }

  void _validate(String source) {
    void fail(String msg) => throw FormatException('Plan "$source": $msg');
    for (final w in weeks) {
      final week = w['week'];
      final days = w['days'];
      if (days is! List || days.isEmpty) fail('week $week: missing days');
      final nCols = (w['columnLabels'] as List?)?.length ?? 0;
      for (var di = 0; di < (days as List).length; di++) {
        final d = days[di] as Map<String, dynamic>;
        final steps = d['steps'];
        if (steps is! List || steps.isEmpty) fail('week $week day $di: missing steps');
        for (var si = 0; si < steps.length; si++) {
          final s = steps[si] as Map<String, dynamic>;
          final at = 'week $week day $di step $si';
          switch (kind) {
            case PlanKind.strengthSets:
              if (s['type'] != 'set') fail('$at: type must be "set"');
              final reps = s['reps'];
              if (reps is! List || reps.isEmpty) fail('$at: missing reps array');
              if (nCols > 0 && reps.length != nCols) {
                fail('$at: reps has ${reps.length} columns, expected $nCols');
              }
            case PlanKind.runIntervals:
              if (s['type'] != 'segment') fail('$at: type must be "segment"');
              final hasTime = s['durationSec'] != null;
              final hasDist = s['distanceM'] != null;
              if (hasTime == hasDist) {
                fail('$at: exactly one of durationSec/distanceM is required');
              }
              final pace = s['pace'];
              if (pace is! String || !const {'walk', 'jog', 'run'}.contains(pace)) {
                fail('$at: pace must be walk|jog|run');
              }
          }
          if (s['notes'] != null && s['notes'] is! String) fail('$at: notes must be a string');
        }
      }
    }
    if (_doc['description'] != null && _doc['description'] is! String) {
      fail('description must be a string');
    }
    if (kind == PlanKind.strengthSets && initialTest == null) {
      fail('strength plans require initialTest');
    }
  }

  // ------------------------------------------------------------ structure

  List<Map<String, dynamic>> get weeks =>
      (_doc['weeks'] as List).cast<Map<String, dynamic>>();

  Map<String, dynamic>? getWeek(int weekNumber) {
    for (final w in weeks) {
      if (w['week'] == weekNumber) return w;
    }
    return null;
  }

  Map<String, dynamic>? getDay(int weekNumber, int dayIndex) {
    final week = getWeek(weekNumber);
    if (week == null) return null;
    final days = week['days'] as List;
    if (dayIndex < 0 || dayIndex >= days.length) return null;
    return days[dayIndex] as Map<String, dynamic>;
  }

  int daysInWeek(int weekNumber) => (getWeek(weekNumber)?['days'] as List?)?.length ?? 3;

  /// Week numbers in file order (1..N for every bundled plan).
  List<int> get weekNumbers => [for (final w in weeks) w['week'] as int];

  int get firstWeek => weekNumbers.reduce((a, b) => a < b ? a : b);

  /// The last week of the plan; finishing it leads to the final test (or
  /// straight to completion on plans without one).
  int get lastWeek => weekNumbers.reduce((a, b) => a > b ? a : b);

  /// Number of columns of [weekNumber] (0 for column-less weeks / plans).
  int columnCount(int weekNumber) => (getWeek(weekNumber)?['columnLabels'] as List?)?.length ?? 0;

  /// Whether the plan routes through columns (strength plans with tables).
  bool get hasColumns => weeks.any((w) => (w['columnLabels'] as List?)?.isNotEmpty ?? false);

  List<Map<String, dynamic>> get exhaustionTests =>
      (_doc['exhaustionTests'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

  Map<String, dynamic>? getExhaustionTestAfterWeek(int week) {
    for (final t in exhaustionTests) {
      if (t['afterWeek'] == week) return t;
    }
    return null;
  }

  Map<String, dynamic>? get finalTest => _doc['finalTest'] as Map<String, dynamic>?;

  Map<String, dynamic>? get initialTest => _doc['initialTest'] as Map<String, dynamic>?;

  /// Final-test goal (e.g. 100 push-ups, 50 pull-ups); null without a final test.
  int? get finalGoal => finalTest?['goal'] as int?;

  /// Display noun for counts, e.g. "push-ups" (falls back to the unit).
  String get unitNoun => exercisePlural.isNotEmpty ? exercisePlural : unit;

  /// Advice shown next to a rank-1 initial-test result (plan-specific).
  String? get lowRankTip => initialTest?['lowRankTip'] as String?;

  // ------------------------------------------------------------ plans

  /// Test-result label of a column for a week, e.g. "6-10". Empty if unknown.
  String columnLabel(int week, int column) {
    final labels = (getWeek(week)?['columnLabels'] as List?)?.cast<String>();
    if (labels == null || column < 1 || column > labels.length) return '';
    return labels[column - 1];
  }

  /// One workout day as domain steps. Strength plans resolve [column]
  /// (clamped to the week's columns) into [RepStep]s; interval plans ignore
  /// it and yield [RunSegmentStep]s with a null column.
  PlanDay? planFor({required int week, required int day, int? column}) {
    final dayData = getDay(week, day);
    if (dayData == null) return null;
    final raw = (dayData['steps'] as List).cast<Map<String, dynamic>>();
    final nCols = columnCount(week);
    final int? col = nCols == 0 ? null : ((column ?? 1).clamp(1, nCols));

    PlanStep toStep(int i, Map<String, dynamic> s) {
      final notes = s['notes'] as String?;
      if (s['type'] == 'segment') {
        return RunSegmentStep(
          index: i,
          pace: s['pace'] as String,
          durationSec: s['durationSec'] as int?,
          distanceM: s['distanceM'] as int?,
          notes: notes,
        );
      }
      final reps = (s['reps'] as List).cast<int>();
      final idx = ((col ?? 1) - 1).clamp(0, reps.length - 1);
      return RepStep(index: i, reps: reps[idx], isPlus: s['isPlus'] as bool? ?? false, notes: notes);
    }

    return PlanDay(
      week: week,
      day: day,
      column: col,
      columnLabel: col == null ? '' : columnLabel(week, col),
      restSeconds: dayData['restSeconds'] as int? ?? (isStrength ? 60 : 0),
      notes: dayData['notes'] as String?,
      steps: [for (var i = 0; i < raw.length; i++) toStep(i, raw[i])],
    );
  }

  // ------------------------------------------------------------ ranks

  List<Map<String, dynamic>> get ranks =>
      (initialTest?['ranks'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

  /// Rank-table column for an age (spec §2: <40 / 40–55 / >55).
  static String ageBandKey(int age) => age < 40 ? 'age_lt40' : (age <= 55 ? 'age_40_55' : 'age_gt55');

  static String ageBandLabel(int age) => age < 40 ? 'under 40' : (age <= 55 ? '40–55' : 'over 55');

  /// Rank (1–7) for [result] reps at [age], or null if not in the table.
  int? rankFor({required int age, required int result}) {
    final key = ageBandKey(age);
    for (final row in ranks) {
      final range = row[key] as String?;
      if (range != null && inRange(range, result)) return row['rank'] as int?;
    }
    return null;
  }

  /// Parses "6-14" and ">150" style ranges from the rank table.
  static bool inRange(String range, int value) {
    final s = range.trim();
    if (s.startsWith('>')) return value > (int.tryParse(s.substring(1).trim()) ?? 0);
    final parts = s.split('-');
    if (parts.length == 2) {
      final lo = int.tryParse(parts[0].trim());
      final hi = int.tryParse(parts[1].trim());
      return lo != null && hi != null && value >= lo && value <= hi;
    }
    return false;
  }

  // ------------------------------------------------------------ routing

  /// Determine starting position from initial test result
  Map<String, int> routeInitialTest(int result) {
    final routing = (initialTest?['startRouting'] as List?)?.cast<Map<String, dynamic>>();
    if (routing == null) return {'week': 1, 'column': 1};
    for (final rule in routing) {
      if (result <= (rule['max'] as int)) {
        final goto = rule['goto'] as Map<String, dynamic>;
        return {
          'week': goto['week'] as int,
          'column': goto['column'] as int,
        };
      }
    }
    return {'week': 1, 'column': 1};
  }

  /// Route an exhaustion test result to next week/column or repeat
  Map<String, dynamic> routeExhaustionTest(String testId, int result) {
    final test = exhaustionTests.firstWhere((t) => t['id'] == testId);
    final routing = (test['routing'] as List).cast<Map<String, dynamic>>();
    for (final rule in routing) {
      if (result <= (rule['max'] as int)) {
        if (rule['action'] == 'repeat') {
          return {
            'action': 'repeat',
            'targetWeek': rule['targetWeek'] as int,
          };
        } else {
          final goto = rule['goto'] as Map<String, dynamic>;
          return {
            'action': 'advance',
            'week': goto['week'] as int,
            'column': goto['column'] as int,
          };
        }
      }
    }
    return {'action': 'repeat', 'targetWeek': test['afterWeek'] as int};
  }

  /// Human-readable routing rules of a test, e.g. "<16 repeat · 16–20 → Col 1 · …".
  String describeRouting(List<Map<String, dynamic>> routing) {
    final parts = <String>[];
    var lower = 0;
    for (final rule in routing) {
      final max = rule['max'] as int;
      final String range;
      if (max >= 99999) {
        range = '>${lower - 1}';
      } else if (lower == 0) {
        range = '≤$max';
      } else if (lower == max) {
        range = '$max';
      } else {
        range = '$lower–$max';
      }
      if (rule['action'] == 'repeat') {
        parts.add('$range repeat Week ${rule['targetWeek']}');
      } else {
        final goto = rule['goto'] as Map<String, dynamic>;
        parts.add('$range → Week ${goto['week']} Col ${goto['column']}');
      }
      lower = max + 1;
    }
    return parts.join(' · ');
  }

  int get totalWorkoutDays {
    return weeks.fold<int>(0, (sum, w) {
      final days = (w['days'] as List).length;
      return sum + days;
    });
  }
}
