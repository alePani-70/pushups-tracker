import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:sqlite3/sqlite3.dart';

/// v4 -> v5 migration (Konatus Watch F3): a v4-shaped database built by hand
/// gains `workouts.client_uuid` (unique index) and `workouts.source`
/// (default 'phone') without losing rows.
void main() {
  late Directory tmp;
  late File dbFile;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('migration_v5_test');
    dbFile = File('${tmp.path}/pushups_v4.db');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  void buildV4Fixture() {
    final raw = sqlite3.open(dbFile.path);
    const ddl = [
      '''CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s','now') AS INTEGER)),
        name TEXT NOT NULL DEFAULT '',
        age INTEGER NULL,
        weight_kg REAL NULL,
        sex TEXT NOT NULL DEFAULT 'unspecified',
        days_of_week TEXT NOT NULL,
        time_of_day TEXT NOT NULL,
        notif_enabled INTEGER NOT NULL DEFAULT 0,
        notif_day_before INTEGER NOT NULL DEFAULT 0,
        onboarding_complete INTEGER NOT NULL DEFAULT 0
      )''',
      '''CREATE TABLE plan_states (
        plan_id TEXT NOT NULL PRIMARY KEY,
        status TEXT NOT NULL DEFAULT 'not_started',
        current_week INTEGER NULL,
        current_day INTEGER NULL,
        current_column INTEGER NULL,
        pending_test TEXT NULL,
        started_at INTEGER NULL,
        paused_at INTEGER NULL,
        completed_at INTEGER NULL
      )''',
      '''CREATE TABLE scheduled_slots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        plan_id TEXT NOT NULL DEFAULT 'pushups_100',
        due_at INTEGER NOT NULL,
        week INTEGER NULL,
        day INTEGER NULL,
        kind TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        attempt_of_day INTEGER NOT NULL DEFAULT 1,
        backlog_count INTEGER NOT NULL DEFAULT 0,
        notes TEXT NULL,
        resume_workout_id INTEGER NULL
      )''',
      'CREATE INDEX scheduled_slots_status_due ON scheduled_slots (status, due_at)',
      '''CREATE TABLE workouts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        scheduled_slot_id INTEGER NOT NULL REFERENCES scheduled_slots(id),
        plan_id TEXT NOT NULL DEFAULT 'pushups_100',
        week INTEGER NOT NULL,
        day INTEGER NOT NULL,
        "column" INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT 'incomplete',
        started_at INTEGER NULL,
        finished_at INTEGER NULL,
        repeat_flag INTEGER NOT NULL DEFAULT 0
      )''',
      '''CREATE TABLE workout_steps (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        workout_id INTEGER NOT NULL REFERENCES workouts(id),
        step_index INTEGER NOT NULL,
        unit TEXT NOT NULL DEFAULT 'reps',
        prescribed INTEGER NOT NULL,
        is_plus INTEGER NOT NULL DEFAULT 0,
        pace TEXT NULL,
        performed INTEGER NULL,
        rest_extended_sec INTEGER NOT NULL DEFAULT 0,
        elapsed_sec INTEGER NULL
      )''',
      'CREATE INDEX workout_steps_workout ON workout_steps (workout_id)',
      '''CREATE TABLE tests (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        plan_id TEXT NOT NULL DEFAULT 'pushups_100',
        kind TEXT NOT NULL,
        scheduled_slot_id INTEGER NULL REFERENCES scheduled_slots(id),
        result INTEGER NOT NULL,
        taken_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s','now') AS INTEGER)),
        routing TEXT NULL
      )''',
      r"INSERT INTO users (days_of_week, time_of_day, onboarding_complete) VALUES ('[1,3,5]', '18:00', 1)",
      'INSERT INTO plan_states (plan_id, status, current_week, current_day, current_column)'
          r" VALUES ('couch_to_5k', 'active', 2, 1, NULL)",
      'INSERT INTO scheduled_slots (plan_id, due_at, week, day, kind, status)'
          r" VALUES ('couch_to_5k', 1899999999, 2, 0, 'workout', 'done')",
      r'INSERT INTO workouts (scheduled_slot_id, plan_id, week, day, "column", status, started_at, finished_at)'
          r" VALUES (1, 'couch_to_5k', 2, 0, 1, 'completed', 1899999900, 1899999960)",
      'INSERT INTO workout_steps (workout_id, step_index, unit, prescribed, pace, performed, elapsed_sec)'
          r" VALUES (1, 0, 'seconds', 300, 'walk', 300, 300)",
      'PRAGMA user_version = 4',
    ];
    for (final stmt in ddl) {
      raw.execute(stmt);
    }
    raw.close();
  }

  test('v4 fixture migrates to v5 adding client_uuid/source and keeping rows', () async {
    buildV4Fixture();

    final db = AppDatabase.withExecutor(NativeDatabase(dbFile));
    addTearDown(db.close);
    expect(db.schemaVersion, 5);

    final old = await db.getWorkout(1);
    expect(old, isNotNull);
    expect(old!.planId, 'couch_to_5k');
    expect(old.clientUuid, isNull);
    expect(old.source, 'phone'); // default backfilled
    expect((await db.getStepsForWorkout(1)).single.elapsedSec, 300);

    final cols = (await db.customSelect('PRAGMA table_info(workouts)').get())
        .map((r) => r.read<String>('name'))
        .toSet();
    expect(cols, containsAll(['client_uuid', 'source']));

    final index = await db.customSelect(
      "SELECT sql FROM sqlite_master WHERE type='index' AND name='workouts_client_uuid'",
    ).getSingle();
    expect(index.read<String>('sql'), contains('UNIQUE'));

    // New rows: a watch row and a second phone row (NULL uuids never collide).
    await db.insertWorkout(const WorkoutsCompanion(
      scheduledSlotId: Value(1),
      planId: Value('couch_to_5k'),
      week: Value(2),
      day: Value(1),
      column: Value(1),
      status: Value('completed'),
      clientUuid: Value('session-1'),
      source: Value('wear'),
    ));
    await db.insertWorkout(const WorkoutsCompanion(
      scheduledSlotId: Value(1),
      planId: Value('couch_to_5k'),
      week: Value(2),
      day: Value(2),
      column: Value(1),
    ));
    final wear = await db.getWorkoutByClientUuid('session-1');
    expect(wear!.source, 'wear');

    // The unique index rejects a second row with the same session id.
    expect(
      () => db.insertWorkout(const WorkoutsCompanion(
        scheduledSlotId: Value(1),
        planId: Value('couch_to_5k'),
        week: Value(2),
        day: Value(1),
        column: Value(1),
        clientUuid: Value('session-1'),
      )),
      throwsA(isA<SqliteException>()),
    );
  });

  test('v2 upgrades reach v5 too (workouts is never recreated before v5)', () async {
    final raw = sqlite3.open(dbFile.path);
    for (final stmt in [
      '''CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s','now') AS INTEGER)),
        name TEXT NOT NULL DEFAULT '', age INTEGER NULL, weight_kg REAL NULL,
        sex TEXT NOT NULL DEFAULT 'unspecified',
        days_of_week TEXT NOT NULL, time_of_day TEXT NOT NULL,
        notif_enabled INTEGER NOT NULL DEFAULT 0, notif_day_before INTEGER NOT NULL DEFAULT 0,
        onboarding_complete INTEGER NOT NULL DEFAULT 0,
        current_week INTEGER NULL, current_day INTEGER NULL, current_column INTEGER NULL,
        pending_test TEXT NULL, program_completed_at INTEGER NULL
      )''',
      '''CREATE TABLE scheduled_slots (
        id INTEGER PRIMARY KEY AUTOINCREMENT, due_at INTEGER NOT NULL,
        week INTEGER NULL, day INTEGER NULL, kind TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending', attempt_of_day INTEGER NOT NULL DEFAULT 1,
        backlog_count INTEGER NOT NULL DEFAULT 0, notes TEXT NULL, resume_workout_id INTEGER NULL
      )''',
      '''CREATE TABLE workouts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        scheduled_slot_id INTEGER NOT NULL REFERENCES scheduled_slots(id),
        week INTEGER NOT NULL, day INTEGER NOT NULL, "column" INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT 'incomplete', started_at INTEGER NULL,
        finished_at INTEGER NULL, repeat_flag INTEGER NOT NULL DEFAULT 0
      )''',
      '''CREATE TABLE workout_sets (
        id INTEGER PRIMARY KEY AUTOINCREMENT, workout_id INTEGER NOT NULL REFERENCES workouts(id),
        set_index INTEGER NOT NULL, prescribed INTEGER NOT NULL, is_plus INTEGER NOT NULL DEFAULT 0,
        performed INTEGER NULL, rest_extended_sec INTEGER NOT NULL DEFAULT 0
      )''',
      '''CREATE TABLE tests (
        id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL,
        scheduled_slot_id INTEGER NULL REFERENCES scheduled_slots(id), result INTEGER NOT NULL,
        taken_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s','now') AS INTEGER)), routing TEXT NULL
      )''',
      "INSERT INTO users (days_of_week, time_of_day, onboarding_complete) VALUES ('[1,3,5]', '18:00', 1)",
      "INSERT INTO scheduled_slots (due_at, week, day, kind) VALUES (1899999999, 1, 0, 'workout')",
      'INSERT INTO workouts (scheduled_slot_id, week, day, "column", status) VALUES (1, 1, 0, 1, \'completed\')',
      'PRAGMA user_version = 2',
    ]) {
      raw.execute(stmt);
    }
    raw.close();

    final db = AppDatabase.withExecutor(NativeDatabase(dbFile));
    addTearDown(db.close);
    final w = await db.getWorkout(1);
    expect(w!.source, 'phone');
    expect(w.clientUuid, isNull);
  });
}
