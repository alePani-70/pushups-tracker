/// Konatus Watch wire protocol, phone side (spec §5).
///
/// Mirrors `wear/core/.../model/{Protocol,WorkoutPayload,SessionResult,AckPayload}.kt`
/// field for field. Every document is UTF-8 JSON with `schema: 1`; unknown
/// keys are ignored on read so newer watches can add fields.
library;

class WearProtocol {
  static const int schema = 1;

  static const String pathWorkout = '/konatus/v1/workout';
  static const String pathAck = '/konatus/v1/ack';
  static const String pathResultPrefix = '/konatus/v1/result/';
  static const String pathSyncRequest = '/konatus/v1/sync-request';

  static const String capabilityPhone = 'konatus_phone_v1';
  static const String capabilityWatch = 'konatus_watch_v1';

  static const String kindInterval = 'interval_workout';
  static const String kindGate = 'gate';
  static const String kindNone = 'none';

  static const String unitSeconds = 'seconds';
  static const String unitMeters = 'meters';

  static const String statusCompleted = 'completed';
}

/// One step of a [WearWorkoutPayload] (exactly one of duration / distance).
class WearWorkoutStep {
  final int index;
  final String type;
  final String pace;
  final int? durationSec;
  final int? distanceM;
  final String? voiceKey;
  final String? notes;

  const WearWorkoutStep({
    required this.index,
    this.type = 'segment',
    required this.pace,
    this.durationSec,
    this.distanceM,
    this.voiceKey,
    this.notes,
  });

  Map<String, dynamic> toJson() => {
        'index': index,
        'type': type,
        'pace': pace,
        'durationSec': durationSec,
        'distanceM': distanceM,
        'voiceKey': voiceKey,
        'notes': notes,
      };
}

/// Phone -> watch: the single workout the watch may run (spec §5.1).
class WearWorkoutPayload {
  final int schema;
  final int rev;
  final String workoutId;
  final String kind;
  final String? planId;
  final int? week;

  /// 1-based (display) day, like the spec example; voice keys use day − 1.
  final int? day;
  final int? column;
  final int? slotId;
  final String? title;
  final String? subtitle;
  final String? summary;
  final List<WearWorkoutStep> steps;

  const WearWorkoutPayload({
    this.schema = WearProtocol.schema,
    required this.rev,
    this.workoutId = '',
    required this.kind,
    this.planId,
    this.week,
    this.day,
    this.column,
    this.slotId,
    this.title,
    this.subtitle,
    this.summary,
    this.steps = const [],
  });

  bool get isRunnable => kind == WearProtocol.kindInterval && steps.isNotEmpty;

  WearWorkoutPayload withRev(int newRev) => WearWorkoutPayload(
        schema: schema,
        rev: newRev,
        workoutId: workoutId,
        kind: kind,
        planId: planId,
        week: week,
        day: day,
        column: column,
        slotId: slotId,
        title: title,
        subtitle: subtitle,
        summary: summary,
        steps: steps,
      );

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'rev': rev,
        'workoutId': workoutId,
        'kind': kind,
        'planId': planId,
        'week': week,
        'day': day,
        'column': column,
        'slotId': slotId,
        'title': title,
        'subtitle': subtitle,
        'summary': summary,
        'steps': [for (final s in steps) s.toJson()],
      };

  /// What makes two payloads "the same workout" for the watch: everything but
  /// `rev` and `slotId` (slot ids change on every schedule rebuild while the
  /// workout itself does not).
  Map<String, dynamic> contentJson() => toJson()
    ..remove('rev')
    ..remove('slotId');
}

/// `base` of a [WearSessionResult]: the payload the watch ran.
class WearResultBase {
  final int rev;
  final int? week;
  final int? day; // 1-based, as published
  final int? column;
  final int? slotId;

  const WearResultBase({required this.rev, this.week, this.day, this.column, this.slotId});
}

class WearStepResult {
  final int index;
  final String unit;
  final int prescribed;
  final int? performed;
  final int? elapsedSec;
  final bool skipped;
  final int repeatCount;

  const WearStepResult({
    required this.index,
    required this.unit,
    required this.prescribed,
    required this.performed,
    required this.elapsedSec,
    required this.skipped,
    this.repeatCount = 0,
  });
}

/// Watch -> phone: the outcome of one finished session (spec §5.2).
class WearSessionResult {
  final int schema;
  final String sessionId;
  final String workoutId;
  final String? planId;
  final String watchAppVersion;
  final WearResultBase base;
  final String status;
  final DateTime startedAt;
  final DateTime finishedAt;
  final List<WearStepResult> steps;

  const WearSessionResult({
    this.schema = WearProtocol.schema,
    required this.sessionId,
    required this.workoutId,
    required this.planId,
    required this.watchAppVersion,
    required this.base,
    this.status = WearProtocol.statusCompleted,
    required this.startedAt,
    required this.finishedAt,
    required this.steps,
  });

  /// Parses a result document; throws [FormatException] naming the broken
  /// field (the caller turns that into a `rejected` ack).
  factory WearSessionResult.fromJson(Map<String, dynamic> j) {
    T req<T>(Map<String, dynamic> m, String key, String where) {
      final v = m[key];
      if (v is T) return v;
      throw FormatException('$where: "$key" missing or not ${T.toString()}');
    }

    T? opt<T>(Map<String, dynamic> m, String key, String where) {
      final v = m[key];
      if (v == null || v is T) return v as T?;
      throw FormatException('$where: "$key" is not ${T.toString()}');
    }

    DateTime date(String key) {
      final raw = req<String>(j, key, 'result');
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) throw FormatException('result: "$key" is not an ISO-8601 date ($raw)');
      return parsed.toLocal();
    }

    final baseRaw = j['base'];
    if (baseRaw is! Map) throw const FormatException('result: "base" missing');
    final b = baseRaw.cast<String, dynamic>();
    final stepsRaw = j['steps'];
    if (stepsRaw is! List) throw const FormatException('result: "steps" missing');

    return WearSessionResult(
      schema: opt<int>(j, 'schema', 'result') ?? WearProtocol.schema,
      sessionId: req<String>(j, 'sessionId', 'result'),
      workoutId: opt<String>(j, 'workoutId', 'result') ?? '',
      planId: opt<String>(j, 'planId', 'result'),
      watchAppVersion: opt<String>(j, 'watchAppVersion', 'result') ?? '',
      base: WearResultBase(
        rev: req<int>(b, 'rev', 'base'),
        week: opt<int>(b, 'week', 'base'),
        day: opt<int>(b, 'day', 'base'),
        column: opt<int>(b, 'column', 'base'),
        slotId: opt<int>(b, 'slotId', 'base'),
      ),
      status: opt<String>(j, 'status', 'result') ?? WearProtocol.statusCompleted,
      startedAt: date('startedAt'),
      finishedAt: date('finishedAt'),
      steps: [
        for (var i = 0; i < stepsRaw.length; i++)
          () {
            final s = stepsRaw[i];
            if (s is! Map) throw FormatException('step $i is not an object');
            final m = s.cast<String, dynamic>();
            final where = 'step $i';
            return WearStepResult(
              index: req<int>(m, 'index', where),
              unit: req<String>(m, 'unit', where),
              prescribed: req<int>(m, 'prescribed', where),
              performed: opt<int>(m, 'performed', where),
              elapsedSec: opt<int>(m, 'elapsedSec', where),
              skipped: opt<bool>(m, 'skipped', where) ?? false,
              repeatCount: opt<int>(m, 'repeatCount', where) ?? 0,
            );
          }(),
      ],
    );
  }
}

/// Phone verdict on one watch result, sent back in the `/ack` DataItem.
enum WatchOutcome {
  applied('applied'),
  duplicate('duplicate'),
  recordedOnly('recorded_only'),
  rejected('rejected');

  final String wire;
  const WatchOutcome(this.wire);
}
