import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:sqlite3/sqlite3.dart';

/// v2 -> v3 migration: builds a v2-shaped database by hand (fixture SQL below),
/// opens it with the current AppDatabase, and checks that position data lands
/// in plan_states and workout_sets becomes workout_steps.
void main() {
  late Directory tmp;
  late File dbFile;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('migration_test');
    dbFile = File('${tmp.path}/pushups_v2.db');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> buildV2Fixture() async {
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
        onboarding_complete INTEGER NOT NULL DEFAULT 0,
        current_week INTEGER NULL,
        current_day INTEGER NULL,
        current_column INTEGER NULL,
        pending_test TEXT NULL,
        program_completed_at INTEGER NULL
      )''',
      '''CREATE TABLE scheduled_slots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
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
        week INTEGER NOT NULL,
        day INTEGER NOT NULL,
        "column" INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT 'incomplete',
        started_at INTEGER NULL,
        finished_at INTEGER NULL,
        repeat_flag INTEGER NOT NULL DEFAULT 0
      )''',
      '''CREATE TABLE workout_sets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        workout_id INTEGER NOT NULL REFERENCES workouts(id),
        set_index INTEGER NOT NULL,
        prescribed INTEGER NOT NULL,
        is_plus INTEGER NOT NULL DEFAULT 0,
        performed INTEGER NULL,
        rest_extended_sec INTEGER NOT NULL DEFAULT 0
      )''',
      'CREATE INDEX workout_sets_workout ON workout_sets (workout_id)',
      '''CREATE TABLE tests (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        scheduled_slot_id INTEGER NULL REFERENCES scheduled_slots(id),
        result INTEGER NOT NULL,
        taken_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s','now') AS INTEGER)),
        routing TEXT NULL
      )''',
      'INSERT INTO users (days_of_week, time_of_day, onboarding_complete, current_week, current_day, current_column)'
          " VALUES ('[1,3,5]', '18:00', 1, 3, 1, 2)",
      "INSERT INTO scheduled_slots (due_at, week, day, kind) VALUES (1899999999, 3, 1, 'workout')",
      'INSERT INTO workouts (scheduled_slot_id, week, day, "column", status, started_at)'
          " VALUES (1, 3, 0, 2, 'completed', 1899999900)",
      'INSERT INTO workout_sets (workout_id, set_index, prescribed, is_plus, performed)'
          ' VALUES (1, 0, 10, 0, 12), (1, 1, 12, 1, 15)',
      "INSERT INTO tests (kind, result) VALUES ('initial', 14)",
      'PRAGMA user_version = 2',
    ];
    for (final stmt in ddl) {
      raw.execute(stmt);
    }
    raw.close();
  }

  test('v2 fixture migrates to v3 preserving position, steps and history', () async {
    await buildV2Fixture();

    final db = AppDatabase.withExecutor(NativeDatabase(dbFile));
    addTearDown(db.close);

    // position moved to plan_states
    final state = await db.getActivePlanState();
    expect(state, isNotNull);
    expect(state!.planId, 'pushups_100');
    expect(state.status, 'active');
    expect(state.currentWeek, 3);
    expect(state.currentDay, 1);
    expect(state.currentColumn, 2);
    expect(state.pendingTest, isNull);

    // planId defaulted everywhere
    final slot = await db.getSlot(1);
    expect(slot!.planId, 'pushups_100');
    final workout = await db.getWorkout(1);
    expect(workout!.planId, 'pushups_100');
    final tests = await db.getAllTests();
    expect(tests.single.planId, 'pushups_100');

    // workout_sets -> workout_steps with unit/pace
    final steps = await db.getStepsForWorkout(1);
    expect(steps.length, 2);
    expect(steps[0].stepIndex, 0);
    expect(steps[0].unit, 'reps');
    expect(steps[0].pace, isNull);
    expect(steps[1].isPlus, isTrue);
    expect(steps[1].performed, 15);

    // old table is gone; users lost the position columns
    final oldTable = await db.customSelect(
      "SELECT COUNT(*) AS c FROM sqlite_master WHERE type='table' AND name='workout_sets'",
    ).getSingle();
    expect(oldTable.read<int>('c'), 0);
    final userCols = (await db.customSelect('PRAGMA table_info(users)').get())
        .map((r) => r.read<String>('name'))
        .toSet();
    expect(userCols.contains('current_week'), isFalse);
    expect(userCols.contains('pending_test'), isFalse);
    expect(userCols.contains('program_completed_at'), isFalse);
    expect(userCols.contains('days_of_week'), isTrue); // profile columns survive

    // stats queries still work against the renamed table
    expect(await db.getTotalPushups(), 27);
    expect(await db.getBestSet(), 15);
  });

  test('v2 fixture with completed program migrates as completed', () async {
    await buildV2Fixture();
    final raw = sqlite3.open(dbFile.path);
    raw.execute('UPDATE users SET program_completed_at = 1899999999');
    raw.close();

    final db = AppDatabase.withExecutor(NativeDatabase(dbFile));
    addTearDown(db.close);

    final state = await db.getActivePlanState();
    expect(state, isNull); // completed, not active
    final all = await db.getAllPlanStates();
    expect(all.single.status, 'completed');
    expect(all.single.completedAt, isNotNull);
  });

  /// v3 shape: workout_steps without `elapsed_sec`, plan_states present.
  Future<void> buildV3Fixture() async {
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
        rest_extended_sec INTEGER NOT NULL DEFAULT 0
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
          r" VALUES ('couch_to_5k', 'active', 4, 1, NULL)",
      'INSERT INTO scheduled_slots (plan_id, due_at, week, day, kind, status)'
          r" VALUES ('couch_to_5k', 1899999999, 4, 1, 'workout', 'done')",
      r'INSERT INTO workouts (scheduled_slot_id, plan_id, week, day, "column", status, started_at, finished_at)'
          r" VALUES (1, 'couch_to_5k', 4, 1, 0, 'completed', 1899999900, 1899999960)",
      'INSERT INTO workout_steps (workout_id, step_index, unit, prescribed, pace, performed)'
          r" VALUES (1, 0, 'seconds', 300, 'walk', 300), (1, 1, 'meters', 800, 'jog', 800)",
      'PRAGMA user_version = 3',
    ];
    for (final stmt in ddl) {
      raw.execute(stmt);
    }
    raw.close();
  }

  test('v3 fixture migrates to v4 adding elapsed_sec and keeping every row', () async {
    await buildV3Fixture();

    final db = AppDatabase.withExecutor(NativeDatabase(dbFile));
    addTearDown(db.close);

    // v3 upgrades run every later step too (v5 today).
    expect(db.schemaVersion, greaterThanOrEqualTo(4));

    // Position, workout and both steps survived the upgrade.
    final state = await db.getActivePlanState();
    expect(state!.planId, 'couch_to_5k');
    expect(state.currentWeek, 4);
    final steps = await db.getStepsForWorkout(1);
    expect(steps, hasLength(2));
    expect(steps[0].unit, 'seconds');
    expect(steps[1].unit, 'meters');
    expect(steps[1].performed, 800);
    expect(steps[0].elapsedSec, isNull); // new column, nothing recorded yet
    expect(steps[1].elapsedSec, isNull);

    // The new column is writable on a migrated row.
    await db.updateStepResult(steps[1].id, performed: 800, restExtendedSec: 0, elapsedSec: 612);
    final updated = await db.getStepsForWorkout(1);
    expect(updated[1].elapsedSec, 612);

    // Run totals count the distance segment's recorded time too.
    final totals = await db.getRunTotals(planId: 'couch_to_5k');
    expect(totals.timedSeconds, 300);
    expect(totals.totalSeconds, 300 + 612);
    expect(totals.doneMeters, 800);
  });

  test('fresh install creates the v3 schema directly', () async {
    final db = AppDatabase.withExecutor(NativeDatabase.memory());
    addTearDown(db.close);
    await db.upsertPlanState(const PlanStatesCompanion(
      planId: Value('pushups_100'),
      status: Value('active'),
      currentWeek: Value(1),
      currentDay: Value(0),
      currentColumn: Value(1),
    ));
    final state = await db.getActivePlanState();
    expect(state!.currentWeek, 1);

    // switchActivePlan pauses and keeps position
    await db.switchActivePlan('c25k');
    final push = await db.getPlanState('pushups_100');
    expect(push!.status, 'paused');
    expect(push.currentWeek, 1);
    final active = await db.getActivePlanState();
    expect(active!.planId, 'c25k');
    expect(active.currentWeek, isNull); // start flow decides later

    // resume: activate again, position still there
    await db.switchActivePlan('pushups_100');
    final resumed = await db.getActivePlanState();
    expect(resumed!.planId, 'pushups_100');
    expect(resumed.currentWeek, 1);
  });
}