import 'dart:convert';

import '../data/database.dart';
import 'app_settings.dart';
import 'export_service.dart';

/// The file is not a usable Konatus backup. [message] is shown to the user.
class BackupFormatException implements Exception {
  final String message;
  const BackupFormatException(this.message);

  @override
  String toString() => message;
}

/// What a backup file contains, read before anything is touched. Drives the
/// confirmation dialog and the "imported" message.
class BackupContents {
  final DateTime? exportedAt;
  final int schemaVersion;
  final int users;
  final int planStates;
  final int slots;
  final int pendingSlots;
  final int workouts;
  final int steps;
  final int tests;
  final String? activePlanId;
  final List<String> planIds;

  const BackupContents({
    required this.exportedAt,
    required this.schemaVersion,
    required this.users,
    required this.planStates,
    required this.slots,
    required this.pendingSlots,
    required this.workouts,
    required this.steps,
    required this.tests,
    required this.activePlanId,
    required this.planIds,
  });

  /// "2 programs · 1 profile · 34 workouts · 128 steps · 12 tests"
  String get summaryLine {
    final parts = <String>[
      '$planStates ${planStates == 1 ? 'program' : 'programs'}',
      '$users ${users == 1 ? 'profile' : 'profiles'}',
      '$workouts ${workouts == 1 ? 'workout' : 'workouts'}',
      '$steps ${steps == 1 ? 'step' : 'steps'}',
      '$tests ${tests == 1 ? 'test' : 'tests'}',
    ];
    return parts.join(' · ');
  }
}

/// Restores a JSON backup produced by `ExportService.buildBackup` /
/// `ExportService.shareJsonBackup`.
///
/// The import replaces everything: all tables are cleared and rebuilt from
/// the backup inside one transaction, so a damaged file never leaves the
/// database half-written. The whole file is parsed and validated (JSON shape,
/// app id, schema version, unique ids, foreign keys) before the transaction
/// starts. Backups from before multi-plan support (schema v2, no `planId` /
/// `plan_states`) are accepted: their rows belong to `pushups_100`.
class ImportService {
  static const appId = 'pushups_tracker';

  final AppDatabase _db;
  final AppSettings? _settings;

  ImportService(this._db, {AppSettings? settings}) : _settings = settings;

  /// Parses and validates [source] without touching the database.
  BackupContents inspect(String source) => _parse(source).contents;

  /// Parses [source], replaces every table with its contents, then applies
  /// the backup's `settings` section (when present and [settings] was given).
  Future<BackupContents> importJson(String source) async {
    final parsed = _parse(source);

    await _db.transaction(() async {
      await _db.resetAll();

      for (final u in parsed.users) {
        await _db.into(_db.users).insert(u);
      }
      for (final s in parsed.planStates) {
        await _db.into(_db.planStates).insert(s);
      }
      for (final s in parsed.slots) {
        await _db.into(_db.scheduledSlots).insert(s);
      }
      for (final w in parsed.workouts) {
        await _db.into(_db.workouts).insert(w);
      }
      for (final s in parsed.steps) {
        await _db.into(_db.workoutSteps).insert(s);
      }
      for (final t in parsed.tests) {
        await _db.into(_db.tests).insert(t);
      }
    });

    final settingsJson = parsed.settingsJson;
    if (settingsJson != null && _settings != null) {
      await _settings.applyBackupJson(settingsJson);
    }
    return parsed.contents;
  }

  // ------------------------------------------------------------- parsing

  _ParsedBackup _parse(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const BackupFormatException('That file is not valid JSON.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupFormatException('That JSON file is not a Konatus backup.');
    }
    if (decoded['app'] != appId) {
      throw const BackupFormatException('That JSON file is not a Konatus backup.');
    }
    final version = decoded['schemaVersion'];
    if (version is! int || version < 1) {
      throw const BackupFormatException('The backup is damaged: missing schema version.');
    }
    if (version > _db.schemaVersion) {
      throw BackupFormatException(
          'This backup was made by a newer version of Konatus (data v$version). '
          'Update the app, then import it again.');
    }
    final tables = decoded['tables'];
    if (tables is! Map<String, dynamic>) {
      throw const BackupFormatException('The backup is damaged: no tables found.');
    }

    final userRows = _rows(tables, 'users');
    final stateRows = _rows(tables, 'plan_states');
    final slotRows = _rows(tables, 'scheduled_slots');
    final workoutRows = _rows(tables, 'workouts');
    final stepRows = _rows(tables, 'workout_steps');
    final testRows = _rows(tables, 'tests');

    final users = [for (var i = 0; i < userRows.length; i++) _user(userRows[i], i)];
    final planStates = [
      for (var i = 0; i < stateRows.length; i++) _planState(stateRows[i], i),
    ];
    // Pre-multi-plan backups have no plan_states table: rebuild the single
    // pushups position from the legacy columns the old `users` row carried.
    if (planStates.isEmpty && version < 3 && userRows.isNotEmpty) {
      final derived = _legacyPlanState(userRows.first);
      if (derived != null) planStates.add(derived);
    }
    final slots = [for (var i = 0; i < slotRows.length; i++) _slot(slotRows[i], i)];
    final workouts = [
      for (var i = 0; i < workoutRows.length; i++) _workout(workoutRows[i], i),
    ];
    final steps = [for (var i = 0; i < stepRows.length; i++) _step(stepRows[i], i)];
    final tests = [for (var i = 0; i < testRows.length; i++) _test(testRows[i], i)];

    _validate(
      users: users,
      planStates: planStates,
      slots: slots,
      workouts: workouts,
      steps: steps,
      tests: tests,
    );

    final rawSettings = decoded['settings'];
    final settingsJson =
        rawSettings is Map ? Map<String, Object?>.from(rawSettings) : null;

    String? activePlanId;
    for (final s in planStates) {
      if (s.status.value == 'active') {
        activePlanId = s.planId.value;
        break;
      }
    }
    final pending = slots.where((s) => s.status.value == 'pending').length;

    final contents = BackupContents(
      exportedAt: decoded['exportedAt'] is String
          ? DateTime.tryParse(decoded['exportedAt'] as String)
          : null,
      schemaVersion: version,
      users: users.length,
      planStates: planStates.length,
      slots: slots.length,
      pendingSlots: pending,
      workouts: workouts.length,
      steps: steps.length,
      tests: tests.length,
      activePlanId: activePlanId,
      planIds: [for (final s in planStates) s.planId.value],
    );

    return _ParsedBackup(
      contents: contents,
      users: users,
      planStates: planStates,
      slots: slots,
      workouts: workouts,
      steps: steps,
      tests: tests,
      settingsJson: settingsJson,
    );
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic> tables, String name) {
    final raw = tables[name];
    if (raw == null) return const [];
    if (raw is! List) {
      throw BackupFormatException('The backup is damaged: "$name" is not a list.');
    }
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < raw.length; i++) {
      final row = raw[i];
      if (row is! Map) {
        throw BackupFormatException('The backup is damaged: $name row ${i + 1} is not an object.');
      }
      out.add(Map<String, dynamic>.from(row));
    }
    return out;
  }

  // ------------------------------------------------------ row → companion

  UsersCompanion _user(Map<String, dynamic> r, int i) {
    final where = 'profile ${i + 1}';
    return UsersCompanion(
      id: Value(_int(r, 'id', where)),
      createdAt: Value(_optDate(r, 'createdAt', where) ?? DateTime.now()),
      name: Value(_optString(r, 'name', where) ?? ''),
      age: Value(_optInt(r, 'age', where)),
      weightKg: Value(_optDouble(r, 'weightKg', where)),
      sex: Value(_optString(r, 'sex', where) ?? 'unspecified'),
      daysOfWeek: Value(_optString(r, 'daysOfWeek', where) ?? '[]'),
      timeOfDay: Value(_optString(r, 'timeOfDay', where) ?? '18:00'),
      notifEnabled: Value(_bool(r, 'notifEnabled', where)),
      notifDayBefore: Value(_bool(r, 'notifDayBefore', where)),
      onboardingComplete: Value(_bool(r, 'onboardingComplete', where)),
    );
  }

  PlanStatesCompanion _planState(Map<String, dynamic> r, int i) {
    final where = 'program ${i + 1}';
    return PlanStatesCompanion(
      planId: Value(_string(r, 'planId', where)),
      status: Value(_optString(r, 'status', where) ?? 'not_started'),
      currentWeek: Value(_optInt(r, 'currentWeek', where)),
      currentDay: Value(_optInt(r, 'currentDay', where)),
      currentColumn: Value(_optInt(r, 'currentColumn', where)),
      pendingTest: Value(_optString(r, 'pendingTest', where)),
      startedAt: Value(_optDate(r, 'startedAt', where)),
      pausedAt: Value(_optDate(r, 'pausedAt', where)),
      completedAt: Value(_optDate(r, 'completedAt', where)),
    );
  }

  /// Pre-v3 backups kept the pushups position on the `users` row.
  PlanStatesCompanion? _legacyPlanState(Map<String, dynamic> userRow) {
    const keys = ['currentWeek', 'currentDay', 'currentColumn', 'pendingTest', 'programCompletedAt'];
    if (!keys.any(userRow.containsKey)) return null;
    final week = _optInt(userRow, 'currentWeek', 'profile 1');
    final completedAt = _optDate(userRow, 'programCompletedAt', 'profile 1');
    return PlanStatesCompanion(
      planId: const Value('pushups_100'),
      status: Value(completedAt != null
          ? 'completed'
          : week != null
              ? 'active'
              : 'not_started'),
      currentWeek: Value(week),
      currentDay: Value(_optInt(userRow, 'currentDay', 'profile 1')),
      currentColumn: Value(_optInt(userRow, 'currentColumn', 'profile 1')),
      pendingTest: Value(_optString(userRow, 'pendingTest', 'profile 1')),
      startedAt: Value(_optDate(userRow, 'createdAt', 'profile 1')),
      pausedAt: const Value(null),
      completedAt: Value(completedAt),
    );
  }

  ScheduledSlotsCompanion _slot(Map<String, dynamic> r, int i) {
    final where = 'schedule slot ${i + 1}';
    return ScheduledSlotsCompanion(
      id: Value(_int(r, 'id', where)),
      planId: Value(ExportService.planIdOf(r)),
      dueAt: Value(_date(r, 'dueAt', where)),
      week: Value(_optInt(r, 'week', where)),
      day: Value(_optInt(r, 'day', where)),
      kind: Value(_string(r, 'kind', where)),
      status: Value(_optString(r, 'status', where) ?? 'pending'),
      attemptOfDay: Value(_optInt(r, 'attemptOfDay', where) ?? 1),
      backlogCount: Value(_optInt(r, 'backlogCount', where) ?? 0),
      notes: Value(_optString(r, 'notes', where)),
      resumeWorkoutId: Value(_optInt(r, 'resumeWorkoutId', where)),
    );
  }

  WorkoutsCompanion _workout(Map<String, dynamic> r, int i) {
    final where = 'workout ${i + 1}';
    return WorkoutsCompanion(
      id: Value(_int(r, 'id', where)),
      scheduledSlotId: Value(_int(r, 'scheduledSlotId', where)),
      planId: Value(ExportService.planIdOf(r)),
      week: Value(_int(r, 'week', where)),
      day: Value(_int(r, 'day', where)),
      column: Value(_int(r, 'column', where)),
      status: Value(_optString(r, 'status', where) ?? 'incomplete'),
      startedAt: Value(_optDate(r, 'startedAt', where)),
      finishedAt: Value(_optDate(r, 'finishedAt', where)),
      repeatFlag: Value(_bool(r, 'repeatFlag', where)),
      // Schema v5 (Konatus Watch); absent in older backups.
      clientUuid: Value(_optString(r, 'clientUuid', where)),
      source: Value(_optString(r, 'source', where) ?? 'phone'),
    );
  }

  WorkoutStepsCompanion _step(Map<String, dynamic> r, int i) {
    final where = 'step ${i + 1}';
    // Pre-multi-plan exports used `setIndex`; current exports use `stepIndex`.
    final indexValue = r.containsKey('stepIndex') ? r['stepIndex'] : r['setIndex'];
    return WorkoutStepsCompanion(
      id: Value(_int(r, 'id', where)),
      workoutId: Value(_int(r, 'workoutId', where)),
      stepIndex: Value(_coerceInt(indexValue, 'stepIndex', where)),
      unit: Value(_optString(r, 'unit', where) ?? 'reps'),
      prescribed: Value(_int(r, 'prescribed', where)),
      isPlus: Value(_bool(r, 'isPlus', where)),
      pace: Value(_optString(r, 'pace', where)),
      performed: Value(_optInt(r, 'performed', where)),
      restExtendedSec: Value(_optInt(r, 'restExtendedSec', where) ?? 0),
      elapsedSec: Value(_optInt(r, 'elapsedSec', where)),
    );
  }

  TestsCompanion _test(Map<String, dynamic> r, int i) {
    final where = 'test ${i + 1}';
    return TestsCompanion(
      id: Value(_int(r, 'id', where)),
      planId: Value(ExportService.planIdOf(r)),
      kind: Value(_string(r, 'kind', where)),
      scheduledSlotId: Value(_optInt(r, 'scheduledSlotId', where)),
      result: Value(_int(r, 'result', where)),
      takenAt: Value(_optDate(r, 'takenAt', where) ?? DateTime.now()),
      routing: Value(_optString(r, 'routing', where)),
    );
  }

  // ------------------------------------------------------------ validation

  void _validate({
    required List<UsersCompanion> users,
    required List<PlanStatesCompanion> planStates,
    required List<ScheduledSlotsCompanion> slots,
    required List<WorkoutsCompanion> workouts,
    required List<WorkoutStepsCompanion> steps,
    required List<TestsCompanion> tests,
  }) {
    _unique(users.map((r) => r.id.value), 'profile');
    _unique(planStates.map((r) => r.planId.value), 'program');
    _unique(slots.map((r) => r.id.value), 'schedule slot');
    _unique(workouts.map((r) => r.id.value), 'workout');
    _unique(steps.map((r) => r.id.value), 'step');
    _unique(tests.map((r) => r.id.value), 'test');

    final active = planStates.where((s) => s.status.value == 'active').length;
    if (active > 1) {
      throw const BackupFormatException(
          'The backup is damaged: more than one program is marked active.');
    }

    final slotIds = slots.map((r) => r.id.value).toSet();
    final workoutIds = workouts.map((r) => r.id.value).toSet();
    for (final w in workouts) {
      if (!slotIds.contains(w.scheduledSlotId.value)) {
        throw BackupFormatException(
            'The backup is damaged: workout ${w.id.value} points to a missing schedule slot.');
      }
    }
    for (final s in steps) {
      if (!workoutIds.contains(s.workoutId.value)) {
        throw BackupFormatException(
            'The backup is damaged: step ${s.id.value} points to a missing workout.');
      }
    }
    for (final t in tests) {
      final slotId = t.scheduledSlotId.value;
      if (slotId != null && !slotIds.contains(slotId)) {
        throw BackupFormatException(
            'The backup is damaged: test ${t.id.value} points to a missing schedule slot.');
      }
    }
  }

  void _unique(Iterable<Object> ids, String label) {
    final seen = <Object>{};
    for (final id in ids) {
      if (!seen.add(id)) {
        throw BackupFormatException('The backup is damaged: duplicate $label id "$id".');
      }
    }
  }

  // ------------------------------------------------------- value coercion

  Never _invalid(String where, String key, [Object? value]) =>
      throw BackupFormatException(
          'The backup is damaged: $where has an invalid "$key"${value == null ? '' : ' ($value)'}.');

  int _coerceInt(Object? v, String key, String where) {
    if (v is int) return v;
    if (v is num && v == v.roundToDouble()) return v.toInt();
    if (v is String) {
      final parsed = int.tryParse(v);
      if (parsed != null) return parsed;
    }
    _invalid(where, key, v);
  }

  int _int(Map<String, dynamic> r, String key, String where) {
    if (!r.containsKey(key) || r[key] == null) _invalid(where, key);
    return _coerceInt(r[key], key, where);
  }

  int? _optInt(Map<String, dynamic> r, String key, String where) {
    final v = r[key];
    if (v == null || (v is String && v.isEmpty)) return null;
    return _coerceInt(v, key, where);
  }

  double? _optDouble(Map<String, dynamic> r, String key, String where) {
    final v = r[key];
    if (v == null || (v is String && v.isEmpty)) return null;
    if (v is num) return v.toDouble();
    if (v is String) {
      final parsed = double.tryParse(v);
      if (parsed != null) return parsed;
    }
    _invalid(where, key, v);
  }

  String _string(Map<String, dynamic> r, String key, String where) {
    final v = r[key];
    if (v is String) return v;
    _invalid(where, key, v);
  }

  String? _optString(Map<String, dynamic> r, String key, String where) {
    final v = r[key];
    if (v == null) return null;
    if (v is String) return v;
    _invalid(where, key, v);
  }

  bool _bool(Map<String, dynamic> r, String key, String where) {
    final v = r[key];
    if (v == null) return false;
    if (v is bool) return v;
    if (v is int) return v != 0;
    _invalid(where, key, v);
  }

  DateTime? _optDate(Map<String, dynamic> r, String key, String where) {
    final v = r[key];
    if (v == null || (v is String && v.isEmpty)) return null;
    if (v is String) {
      final parsed = DateTime.tryParse(v);
      if (parsed != null) return parsed;
    } else if (v is num) {
      // Drift's default DateTime serializer writes Unix seconds.
      return DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000);
    }
    _invalid(where, key, v);
  }

  DateTime _date(Map<String, dynamic> r, String key, String where) =>
      _optDate(r, key, where) ?? _invalid(where, key);
}

class _ParsedBackup {
  final BackupContents contents;
  final List<UsersCompanion> users;
  final List<PlanStatesCompanion> planStates;
  final List<ScheduledSlotsCompanion> slots;
  final List<WorkoutsCompanion> workouts;
  final List<WorkoutStepsCompanion> steps;
  final List<TestsCompanion> tests;
  final Map<String, Object?>? settingsJson;

  const _ParsedBackup({
    required this.contents,
    required this.users,
    required this.planStates,
    required this.slots,
    required this.workouts,
    required this.steps,
    required this.tests,
    required this.settingsJson,
  });
}
