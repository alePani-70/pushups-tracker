import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show ValueSerializer;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database.dart';
import 'app_settings.dart';

/// Exports the whole local database as one CSV per table plus a single JSON
/// backup, then hands the files to the OS share sheet (spec §10.1). The JSON
/// backup is also the format `ImportService` restores from.
///
/// Format compatibility: columns that existed before multi-plan support keep
/// their original order; columns added since (`unit`, `pace`) and the plan
/// identity (`planId`, `planName`) are appended at the end of each row, so
/// position-based consumers of older exports keep working.
class ExportService {
  final AppDatabase _db;
  final String Function(String planId) _planName;
  final AppSettings? _settings;

  /// Plan id of rows exported before multi-plan support (no `planId` field).
  static const legacyPlanId = 'pushups_100';

  /// [planName] resolves a plan id to its display name (unknown ids → '').
  /// [settings] adds the preferences (`settings` section) to the JSON backup.
  ExportService(this._db, {String? Function(String planId)? planName, AppSettings? settings})
      : _planName = ((id) => planName?.call(id) ?? ''),
        _settings = settings;

  /// Pre-multi-plan column order per table (renamed `workout_sets` →
  /// `workout_steps`: `setIndex` became `stepIndex` in the same position).
  static const _legacyColumns = {
    'scheduled_slots': [
      'id', 'dueAt', 'week', 'day', 'kind', 'status', 'attemptOfDay', 'backlogCount', 'notes', 'resumeWorkoutId'
    ],
    'workouts': ['id', 'scheduledSlotId', 'week', 'day', 'column', 'status', 'startedAt', 'finishedAt', 'repeatFlag'],
    'workout_steps': ['id', 'workoutId', 'stepIndex', 'prescribed', 'isPlus', 'performed', 'restExtendedSec'],
    'tests': ['id', 'kind', 'scheduledSlotId', 'result', 'takenAt', 'routing'],
  };

  Future<Map<String, List<Map<String, dynamic>>>> dumpTables() async {
    const serializer = ValueSerializer.defaults(serializeDateTimeValuesAsString: true);
    final workouts = await _db.select(_db.workouts).get();
    final workoutPlan = {for (final w in workouts) w.id: w.planId};

    List<Map<String, dynamic>> planRows(String table, Iterable<Map<String, dynamic>> rows,
        {String? Function(Map<String, dynamic> row)? planIdOf}) {
      return [
        for (final row in rows)
          _withPlan(table, row, planIdOf == null ? row['planId'] as String? : planIdOf(row)),
      ];
    }

    return {
      'users': [for (final r in await _db.select(_db.users).get()) r.toJson(serializer: serializer)],
      'scheduled_slots': planRows('scheduled_slots', [
        for (final r in await _db.select(_db.scheduledSlots).get()) r.toJson(serializer: serializer)
      ]),
      'workouts': planRows('workouts', [for (final r in workouts) r.toJson(serializer: serializer)]),
      'plan_states': planRows('plan_states', [
        for (final r in await _db.select(_db.planStates).get()) r.toJson(serializer: serializer)
      ]),
      'workout_steps': planRows(
        'workout_steps',
        [for (final r in await _db.select(_db.workoutSteps).get()) r.toJson(serializer: serializer)],
        planIdOf: (row) => workoutPlan[row['workoutId']],
      ),
      'tests': planRows('tests', [for (final r in await _db.select(_db.tests).get()) r.toJson(serializer: serializer)]),
    };
  }

  /// Legacy columns first (original order), then any newer columns, then
  /// `planId` / `planName`. `plan_states` keeps `planId` first (its key).
  Map<String, dynamic> _withPlan(String table, Map<String, dynamic> row, String? planId) {
    final legacy = _legacyColumns[table] ?? const <String>[];
    final keepPlanIdInPlace = table == 'plan_states';
    final out = <String, dynamic>{
      for (final k in legacy)
        if (row.containsKey(k)) k: row[k],
    };
    for (final e in row.entries) {
      if (out.containsKey(e.key) || (e.key == 'planId' && !keepPlanIdInPlace)) continue;
      out[e.key] = e.value;
    }
    if (!keepPlanIdInPlace) out['planId'] = planId;
    out['planName'] = planId == null ? '' : _planName(planId);
    return out;
  }

  /// The JSON backup document (everything [shareExport] writes to the .json).
  Future<Map<String, dynamic>> buildBackup({DateTime? exportedAt}) async {
    final tables = await dumpTables();
    final planIds = <String>{
      for (final s in await _db.getAllPlanStates()) s.planId,
      for (final rows in tables.values)
        for (final r in rows)
          if (r['planId'] is String) r['planId'] as String,
    };
    final active = await _db.getActivePlanState();
    return {
      'app': 'pushups_tracker',
      'exportedAt': (exportedAt ?? DateTime.now()).toIso8601String(),
      'schemaVersion': _db.schemaVersion,
      'tables': tables,
      // Added with multi-plan support (absent in older backups).
      'activePlanId': active?.planId,
      'plans': [
        for (final id in planIds.toList()..sort()) {'id': id, 'name': _planName(id)},
      ],
      if (_settings != null) 'settings': _settings.toBackupJson(),
    };
  }

  /// Plan of an exported row; rows from pre-multi-plan exports have no
  /// `planId` and belong to the pushups plan.
  static String planIdOf(Map<String, dynamic> row) => row['planId'] as String? ?? legacyPlanId;

  /// Writes the export files to a temp folder and opens the share sheet.
  /// Returns the number of files shared.
  Future<int> shareExport() async {
    final backupDoc = await buildBackup();
    final tables = backupDoc['tables'] as Map<String, List<Map<String, dynamic>>>;
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'pushups_export_$stamp'));
    await dir.create(recursive: true);

    final files = <XFile>[];
    for (final entry in tables.entries) {
      final file = File(p.join(dir.path, '${entry.key}.csv'));
      await file.writeAsString(toCsv(entry.value));
      files.add(XFile(file.path, mimeType: 'text/csv', name: '${entry.key}.csv'));
    }

    final backup = File(p.join(dir.path, 'pushups_backup_$stamp.json'));
    await backup.writeAsString(json.encode(backupDoc));
    files.add(XFile(backup.path, mimeType: 'application/json', name: p.basename(backup.path)));

    await SharePlus.instance.share(ShareParams(
      files: files,
      subject: 'Training plans — data export $stamp',
      text: 'Workout history export (CSV per table + JSON backup).',
    ));
    return files.length;
  }

  /// Shares a single JSON backup file (profile, settings and progress in
  /// every program) — the file `ImportService` restores from. Returns its path.
  Future<String> shareJsonBackup() async {
    final backupDoc = await buildBackup();
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final name = 'konatus_backup_$stamp.json';
    final file = File(p.join((await getTemporaryDirectory()).path, name));
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(backupDoc));
    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: 'application/json', name: name)],
      subject: 'Konatus backup $stamp',
      text: 'Konatus backup: profile, settings and progress in every program.',
    ));
    return file.path;
  }

  /// Minimal RFC 4180 encoder. Column order follows the first row's keys.
  static String toCsv(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return '';
    final columns = rows.first.keys.toList();
    final buffer = StringBuffer()..writeln(columns.map(_escape).join(','));
    for (final row in rows) {
      buffer.writeln(columns.map((c) => _escape(row[c])).join(','));
    }
    return buffer.toString();
  }

  static String _escape(Object? value) {
    if (value == null) return '';
    final s = value.toString();
    if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }
}
