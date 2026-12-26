import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

// Re-export the drift symbols that callers need to build companions and
// ordering terms, so presentation code does not have to import drift directly.
export 'package:drift/drift.dart' show Value, OrderingTerm;

part 'database.g.dart';

class Users extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  // Profile (spec §3.1 step 2). Only `age` influences anything (rank band).
  TextColumn get name => text().withDefault(const Constant(''))();
  IntColumn get age => integer().nullable()();
  RealColumn get weightKg => real().nullable()();
  TextColumn get sex => text().withDefault(const Constant('unspecified'))(); // female | male | other | unspecified

  TextColumn get daysOfWeek => text()(); // JSON e.g. "[1,3,5]"
  TextColumn get timeOfDay => text()(); // "18:00"
  BoolColumn get notifEnabled => boolean().withDefault(const Constant(false))();

  /// Extra reminder the evening before each slot.
  BoolColumn get notifDayBefore => boolean().withDefault(const Constant(false))();
  BoolColumn get onboardingComplete => boolean().withDefault(const Constant(false))();
}

/// Per-plan progress position (multi-plan support, schema v3). Exactly one row
/// may be `active` at a time; `paused` rows keep their position for resume.
class PlanStates extends Table {
  TextColumn get planId => text()();
  TextColumn get status => text().withDefault(const Constant('not_started'))(); // not_started | active | paused | completed
  IntColumn get currentWeek => integer().nullable()();
  IntColumn get currentDay => integer().nullable()(); // 0-based
  IntColumn get currentColumn => integer().nullable()();

  /// Test that must be recorded before the next workout can start:
  /// `ET1` | `ET2` | `ET3` | `final`, or null when no test is due.
  TextColumn get pendingTest => text().nullable()();

  DateTimeColumn get startedAt => dateTime().nullable()();
  DateTimeColumn get pausedAt => dateTime().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {planId};
}

@TableIndex(name: 'scheduled_slots_status_due', columns: {#status, #dueAt})
class ScheduledSlots extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get planId => text().withDefault(const Constant('pushups_100'))();
  DateTimeColumn get dueAt => dateTime()();
  IntColumn get week => integer().nullable()();
  IntColumn get day => integer().nullable()(); // 0-based
  TextColumn get kind => text()(); // workout | exhaustion | final_test
  TextColumn get status => text().withDefault(const Constant('pending'))(); // pending | done | missed | rescheduled | skipped
  IntColumn get attemptOfDay => integer().withDefault(const Constant(1))();
  IntColumn get backlogCount => integer().withDefault(const Constant(0))();
  TextColumn get notes => text().nullable()();

  /// When set, this slot resumes an existing incomplete workout.
  IntColumn get resumeWorkoutId => integer().nullable()();
}

/// `client_uuid` is unique through an index rather than a column constraint:
/// SQLite cannot `ADD COLUMN … UNIQUE`, and the index works the same for an
/// upgraded and a freshly created database (NULLs never collide).
@TableIndex(name: 'workouts_client_uuid', columns: {#clientUuid}, unique: true)
class Workouts extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get scheduledSlotId => integer().references(ScheduledSlots, #id)();
  TextColumn get planId => text().withDefault(const Constant('pushups_100'))();
  IntColumn get week => integer()();
  IntColumn get day => integer()(); // 0-based
  IntColumn get column => integer()();
  TextColumn get status => text().withDefault(const Constant('incomplete'))(); // completed | incomplete | abandoned
  DateTimeColumn get startedAt => dateTime().nullable()();
  DateTimeColumn get finishedAt => dateTime().nullable()();
  BoolColumn get repeatFlag => boolean().withDefault(const Constant(false))();

  /// Idempotency key of a workout recorded elsewhere (schema v5): the watch
  /// `sessionId`. Null for phone sessions.
  TextColumn get clientUuid => text().nullable()();

  /// Where the session was performed (schema v5): `phone` | `wear`.
  TextColumn get source => text().withDefault(const Constant('phone'))();
}

@TableIndex(name: 'workout_steps_workout', columns: {#workoutId})
class WorkoutSteps extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get workoutId => integer().references(Workouts, #id)();
  IntColumn get stepIndex => integer()();

  /// Unit of `prescribed`/`performed`: reps | seconds | meters.
  TextColumn get unit => text().withDefault(const Constant('reps'))();
  IntColumn get prescribed => integer()();
  BoolColumn get isPlus => boolean().withDefault(const Constant(false))();

  /// Pace label for run segments (walk | jog | run); null for strength sets.
  TextColumn get pace => text().nullable()();
  IntColumn get performed => integer().nullable()(); // null = not attempted
  IntColumn get restExtendedSec => integer().withDefault(const Constant(0))();

  /// Seconds actually spent on a run segment (schema v4). Null for strength
  /// sets, segments never started, and every row recorded before v4.
  IntColumn get elapsedSec => integer().nullable()();
}

class Tests extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get planId => text().withDefault(const Constant('pushups_100'))();
  TextColumn get kind => text()(); // initial | exhaustion | final
  IntColumn get scheduledSlotId => integer().nullable().references(ScheduledSlots, #id)();
  IntColumn get result => integer()();
  DateTimeColumn get takenAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get routing => text().nullable()(); // JSON: computed next week/column or repeat
}

/// Read model for the history timeline (one row per workout with set counts).
class WorkoutSummary {
  final int id;
  final int week;
  final int day;
  final int column;
  final String status;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final int totalSets;
  final int doneSets;
  final int totalReps;
  final bool repeatFlag;

  /// Seconds recorded on timed run segments (0 for strength workouts).
  final int timedSeconds;

  /// Seconds spent on distance run segments (schema v4 `elapsed_sec`; 0 for
  /// rows recorded before v4). A run's total time is
  /// [timedSeconds] + [elapsedSeconds] — see [totalSeconds].
  final int elapsedSeconds;

  /// Meters recorded on distance run segments (self-reported).
  final int meters;

  /// The workout's steps are run segments (seconds / meters), not reps.
  final bool isRun;

  const WorkoutSummary({
    required this.id,
    required this.week,
    required this.day,
    required this.column,
    required this.status,
    required this.startedAt,
    required this.finishedAt,
    required this.totalSets,
    required this.doneSets,
    required this.totalReps,
    required this.repeatFlag,
    this.timedSeconds = 0,
    this.elapsedSeconds = 0,
    this.meters = 0,
    this.isRun = false,
  });

  DateTime? get date => finishedAt ?? startedAt;

  /// Total time of a run workout: timed segments plus distance segments.
  int get totalSeconds => timedSeconds + elapsedSeconds;
}

/// Best `+` set of one workout, for the progress chart's secondary dots.
class PlusSetPoint {
  final int workoutId;
  final int week;
  final int day;
  final DateTime date;
  final int best;
  final int prescribed;

  const PlusSetPoint({
    required this.workoutId,
    required this.week,
    required this.day,
    required this.date,
    required this.best,
    required this.prescribed,
  });
}

/// Aggregates of a run (interval) plan for the Progress tab. Since schema v4
/// every started segment stores the seconds actually spent on it
/// (`elapsed_sec`), so distance segments count towards the total time too;
/// distance segments recorded before v4 have no stored duration.
class RunTotals {
  /// Seconds recorded on timed segments (their `performed` value).
  final int timedSeconds;

  /// Total time over every segment: `elapsed_sec` when recorded, else the
  /// recorded seconds of a timed segment (pre-v4 rows).
  final int totalSeconds;

  /// Meters prescribed on distance segments of the plan's workouts.
  final int plannedMeters;

  /// Meters recorded (marked done) on distance segments.
  final int doneMeters;

  /// Completed run sessions.
  final int sessions;

  const RunTotals({
    required this.timedSeconds,
    this.totalSeconds = 0,
    required this.plannedMeters,
    required this.doneMeters,
    required this.sessions,
  });

  static const empty = RunTotals(timedSeconds: 0, totalSeconds: 0, plannedMeters: 0, doneMeters: 0, sessions: 0);
}

@DriftDatabase(tables: [Users, PlanStates, ScheduledSlots, Workouts, WorkoutSteps, Tests])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// For tests: run against an in-memory or custom executor.
  AppDatabase.withExecutor(super.executor);

  /// v1: initial schema. v2: profile columns on `users`. v3: multi-plan —
  /// `plan_states` (position per plan, moved off `users`), `plan_id` on
  /// slots/workouts/tests, `workout_sets` becomes `workout_steps` (+unit/pace).
  /// v4: `workout_steps.elapsed_sec` (time actually spent on a run segment).
  /// v5: `workouts.client_uuid` (unique) + `workouts.source` (Konatus Watch).
  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(users, users.name);
            await m.addColumn(users, users.age);
            await m.addColumn(users, users.weightKg);
            await m.addColumn(users, users.sex);
          }
          if (from < 3) {
            await m.createTable(planStates);
            // Move the single-program position into a pushups row.
            await customStatement('''
              INSERT INTO plan_states (plan_id, status, current_week, current_day, current_column,
                                       pending_test, started_at, completed_at)
              SELECT 'pushups_100',
                     CASE WHEN program_completed_at IS NOT NULL THEN 'completed'
                          WHEN current_week IS NOT NULL THEN 'active'
                          ELSE 'not_started' END,
                     current_week, current_day, current_column, pending_test,
                     created_at, program_completed_at
              FROM users
            ''');
            await m.addColumn(scheduledSlots, scheduledSlots.planId);
            await m.addColumn(workouts, workouts.planId);
            await m.addColumn(tests, tests.planId);
            // workout_sets -> workout_steps (rename + unit/pace)
            await m.createTable(workoutSteps);
            await customStatement('''
              INSERT INTO workout_steps (id, workout_id, step_index, unit, prescribed, is_plus,
                                         pace, performed, rest_extended_sec)
              SELECT id, workout_id, set_index, 'reps', prescribed, is_plus,
                     NULL, performed, rest_extended_sec
              FROM workout_sets
            ''');
            await customStatement('DROP TABLE workout_sets');
            // users loses the position columns (drift rebuilds the table)
            await m.alterTable(TableMigration(users));
          }
          if (from < 4) {
            // A v1/v2 upgrade already created workout_steps above from the
            // current definition (elapsed_sec included): only a v3 table
            // lacks the column.
            if (from >= 3) await m.addColumn(workoutSteps, workoutSteps.elapsedSec);
          }
          if (from < 5) {
            // `workouts` is never recreated by the earlier steps (v3 only adds
            // plan_id), so every older version lacks both columns.
            await m.addColumn(workouts, workouts.clientUuid);
            await m.addColumn(workouts, workouts.source);
            await m.createIndex(workoutsClientUuid);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  static QueryExecutor _openConnection() {
    return LazyDatabase(() async {
      final dbFolder = await getApplicationDocumentsDirectory();
      final file = File(p.join(dbFolder.path, 'pushups.db'));
      return NativeDatabase.createInBackground(file);
    });
  }

  // ---------------------------------------------------------------- Users

  Future<User?> getUser() async {
    final results = await (select(users)..limit(1)).get();
    return results.isNotEmpty ? results.first : null;
  }

  Future<int> createUser(UsersCompanion user) => into(users).insert(user);

  /// Updates the row identified by `user.id`. The companion must carry an id.
  Future<int> updateUser(UsersCompanion user) {
    assert(user.id.present, 'updateUser requires an id');
    return (update(users)..where((u) => u.id.equals(user.id.value))).write(user);
  }

  // ------------------------------------------------------------ Plan states

  Future<PlanState?> getPlanState(String planId) {
    return (select(planStates)..where((p) => p.planId.equals(planId))).getSingleOrNull();
  }

  Future<PlanState?> getActivePlanState() {
    return (select(planStates)..where((p) => p.status.equals('active'))).getSingleOrNull();
  }

  Future<List<PlanState>> getAllPlanStates() => select(planStates).get();

  /// Creates the row if absent; otherwise writes the given fields.
  Future<void> upsertPlanState(PlanStatesCompanion state) {
    return into(planStates).insertOnConflictUpdate(state);
  }

  /// Pause the active plan (position preserved, pending slots skipped) and
  /// activate [newPlanId]. The new plan keeps its stored position; if it has
  /// no row yet, one is created as active with a null position (the caller
  /// runs the plan's start flow and then writes the position).
  Future<void> switchActivePlan(String newPlanId) {
    return transaction(() async {
      final active = await getActivePlanState();
      if (active != null && active.planId != newPlanId) {
        await (update(planStates)..where((p) => p.planId.equals(active.planId))).write(
          PlanStatesCompanion(status: const Value('paused'), pausedAt: Value(DateTime.now())),
        );
        await (update(scheduledSlots)
              ..where((s) => s.planId.equals(active.planId) & s.status.equals('pending')))
            .write(const ScheduledSlotsCompanion(status: Value('skipped')));
      }
      await into(planStates).insertOnConflictUpdate(PlanStatesCompanion(
        planId: Value(newPlanId),
        status: const Value('active'),
        pausedAt: const Value(null),
      ));
    });
  }

  // ------------------------------------------------------- Scheduled slots

  Future<List<ScheduledSlot>> getPendingSlots({int? limit}) {
    final q = select(scheduledSlots)
      ..where((s) => s.status.equals('pending'))
      ..orderBy([(s) => OrderingTerm.asc(s.dueAt), (s) => OrderingTerm.asc(s.id)]);
    if (limit != null) q.limit(limit);
    return q.get();
  }

  Future<ScheduledSlot?> getSlot(int id) {
    return (select(scheduledSlots)..where((s) => s.id.equals(id))).getSingleOrNull();
  }

  /// Pending slots whose due time is earlier than [before].
  Future<List<ScheduledSlot>> getOverdueSlots(DateTime before) {
    return (select(scheduledSlots)
          ..where((s) => s.status.equals('pending') & s.dueAt.isSmallerThanValue(before))
          ..orderBy([(s) => OrderingTerm.asc(s.dueAt)]))
        .get();
  }

  /// Missed and skipped slots, newest first (for the history timeline),
  /// optionally only one plan's.
  Future<List<ScheduledSlot>> getSlotHistory({String? planId}) {
    return (select(scheduledSlots)
          ..where((s) =>
              s.status.isIn(['missed', 'skipped']) &
              (planId == null ? const Constant(true) : s.planId.equals(planId)))
          ..orderBy([(s) => OrderingTerm.desc(s.dueAt)]))
        .get();
  }

  Future<int> insertSlot(ScheduledSlotsCompanion slot) => into(scheduledSlots).insert(slot);

  Future<int> updateSlotStatus(int id, String status) {
    return (update(scheduledSlots)..where((s) => s.id.equals(id)))
        .write(ScheduledSlotsCompanion(status: Value(status)));
  }

  /// Removes every slot that has not been acted on yet (optionally only one
  /// plan's). Slots with history (done / missed / rescheduled / skipped) are
  /// never touched.
  Future<int> clearPendingSlots({String? planId}) {
    return (delete(scheduledSlots)
          ..where((s) =>
              s.status.equals('pending') &
              (planId == null ? const Constant(true) : s.planId.equals(planId))))
        .go();
  }

  // -------------------------------------------------------------- Workouts

  Future<int> insertWorkout(WorkoutsCompanion workout) => into(workouts).insert(workout);

  /// The workout recorded with idempotency key [clientUuid] (schema v5).
  Future<Workout?> getWorkoutByClientUuid(String clientUuid) {
    return (select(workouts)..where((w) => w.clientUuid.equals(clientUuid))).getSingleOrNull();
  }

  Future<Workout?> getWorkout(int id) {
    return (select(workouts)..where((w) => w.id.equals(id))).getSingleOrNull();
  }

  Future<int> updateWorkoutStatus(int id, String status, {DateTime? finishedAt}) {
    return (update(workouts)..where((w) => w.id.equals(id))).write(WorkoutsCompanion(
      status: Value(status),
      finishedAt: finishedAt == null ? const Value.absent() : Value(finishedAt),
    ));
  }

  Future<List<Workout>> getIncompleteWorkouts({String? planId}) {
    return (select(workouts)
          ..where((w) =>
              w.status.equals('incomplete') &
              (planId == null ? const Constant(true) : w.planId.equals(planId)))
          ..orderBy([(w) => OrderingTerm.asc(w.startedAt), (w) => OrderingTerm.asc(w.id)]))
        .get();
  }

  /// Most recently finished completed workout of [planId] (used by
  /// "repeat last workout" on Home).
  Future<Workout?> getLastCompletedWorkout({String? planId}) {
    return (select(workouts)
          ..where((w) =>
              w.status.equals('completed') &
              (planId == null ? const Constant(true) : w.planId.equals(planId)))
          ..orderBy([(w) => OrderingTerm.desc(w.finishedAt), (w) => OrderingTerm.desc(w.id)])
          ..limit(1))
        .getSingleOrNull();
  }

  /// `"week:day"` keys of every completed workout (for program-browser marks),
  /// optionally only one plan's.
  Future<Set<String>> getCompletedDayKeys({String? planId}) async {
    final rows = await customSelect(
      "SELECT DISTINCT week || ':' || day AS k FROM workouts WHERE status = 'completed'"
      '${planId == null ? '' : ' AND plan_id = ?'}',
      variables: [if (planId != null) Variable.withString(planId)],
    ).get();
    return rows.map((r) => r.read<String>('k')).toSet();
  }

  /// Marks every completed workout of [week] (of [planId], when given) as part
  /// of a repeated attempt.
  Future<int> flagRepeatWeek(int week, {String? planId}) {
    return (update(workouts)
          ..where((w) =>
              w.week.equals(week) &
              w.status.equals('completed') &
              (planId == null ? const Constant(true) : w.planId.equals(planId))))
        .write(const WorkoutsCompanion(repeatFlag: Value(true)));
  }

  /// Incomplete workouts of [planId] become `abandoned` (used when a plan is
  /// restarted, so no stale resume slots are generated).
  Future<int> abandonIncompleteWorkouts(String planId) {
    return (update(workouts)..where((w) => w.planId.equals(planId) & w.status.equals('incomplete')))
        .write(const WorkoutsCompanion(status: Value('abandoned')));
  }

  Future<DateTime?> getLastCompletedWorkoutDate({String? planId}) async {
    final row = await (select(workouts)
          ..where((w) =>
              w.status.equals('completed') &
              (planId == null ? const Constant(true) : w.planId.equals(planId)))
          ..orderBy([(w) => OrderingTerm.desc(w.finishedAt)])
          ..limit(1))
        .getSingleOrNull();
    return row?.finishedAt ?? row?.startedAt;
  }

  // ---------------------------------------------------------- Workout steps

  Future<int> insertStep(WorkoutStepsCompanion step) => into(workoutSteps).insert(step);

  Future<List<WorkoutStep>> getStepsForWorkout(int workoutId) {
    return (select(workoutSteps)
          ..where((s) => s.workoutId.equals(workoutId))
          ..orderBy([(s) => OrderingTerm.asc(s.stepIndex)]))
        .get();
  }

  Future<int> updateStepResult(
    int stepId, {
    required int? performed,
    required int restExtendedSec,
    int? elapsedSec,
  }) {
    return (update(workoutSteps)..where((s) => s.id.equals(stepId))).write(WorkoutStepsCompanion(
      performed: Value(performed),
      restExtendedSec: Value(restExtendedSec),
      elapsedSec: Value(elapsedSec),
    ));
  }

  // ----------------------------------------------------------------- Tests

  Future<int> insertTest(TestsCompanion test) => into(tests).insert(test);

  Future<List<Test>> getAllTests({String? planId}) {
    return (select(tests)
          ..where((t) => planId == null ? const Constant(true) : t.planId.equals(planId))
          ..orderBy([(t) => OrderingTerm.asc(t.takenAt)]))
        .get();
  }

  Future<Test?> getLatestTest() {
    return (select(tests)
          ..orderBy([(t) => OrderingTerm.desc(t.takenAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  // ----------------------------------------------------------------- Stats
  //
  // Every aggregate takes an optional [planId]; when given, only that plan's
  // rows count (the Progress tab never mixes plans). Rep aggregates only
  // count `unit = 'reps'` steps so run seconds/meters never leak into them.

  static String _planFilter(String? planId, String column) => planId == null ? '' : ' AND $column = ?';

  static List<Variable<Object>> _planVars(String? planId) => [if (planId != null) Variable.withString(planId)];

  Future<int> getTotalPushups({String? planId}) async {
    final result = await customSelect(
      'SELECT COALESCE(SUM(ws.performed), 0) AS total FROM workout_steps ws '
      'JOIN workouts w ON w.id = ws.workout_id '
      "WHERE ws.performed IS NOT NULL AND ws.unit = 'reps'${_planFilter(planId, 'w.plan_id')}",
      variables: _planVars(planId),
    ).getSingle();
    return result.read<int>('total');
  }

  Future<int> getBestSet({String? planId}) async {
    final result = await customSelect(
      'SELECT COALESCE(MAX(ws.performed), 0) AS best FROM workout_steps ws '
      'JOIN workouts w ON w.id = ws.workout_id '
      "WHERE ws.performed IS NOT NULL AND ws.unit = 'reps'${_planFilter(planId, 'w.plan_id')}",
      variables: _planVars(planId),
    ).getSingle();
    return result.read<int>('best');
  }

  Future<int> getBestTest({String? planId}) async {
    final result = await customSelect(
      'SELECT COALESCE(MAX(result), 0) AS best FROM tests WHERE 1 = 1${_planFilter(planId, 'plan_id')}',
      variables: _planVars(planId),
    ).getSingle();
    return result.read<int>('best');
  }

  Future<int> getCompletedWorkoutCount({String? planId}) async {
    final result = await customSelect(
      "SELECT COUNT(*) AS cnt FROM workouts WHERE status = 'completed'"
      '${planId == null ? '' : ' AND plan_id = ?'}',
      variables: [if (planId != null) Variable.withString(planId)],
    ).getSingle();
    return result.read<int>('cnt');
  }

  /// Total reps per week ("YYYY-WW"), from every set actually performed.
  /// Drift stores DateTime as Unix seconds, hence the 'unixepoch' modifier.
  Future<List<Map<String, dynamic>>> getWeeklyVolume({String? planId}) async {
    final results = await customSelect(
      "SELECT strftime('%Y-%W', w.started_at, 'unixepoch', 'localtime') AS week, "
      'COALESCE(SUM(ws.performed), 0) AS total '
      'FROM workouts w '
      'JOIN workout_steps ws ON ws.workout_id = w.id '
      "WHERE ws.performed IS NOT NULL AND w.started_at IS NOT NULL AND ws.unit = 'reps'"
      '${_planFilter(planId, 'w.plan_id')} '
      'GROUP BY week '
      'ORDER BY week',
      variables: _planVars(planId),
    ).get();
    return results
        .map((r) => {
              'week': r.read<String>('week'),
              'total': r.read<int>('total'),
            })
        .toList();
  }

  /// Completed sessions per calendar week ("YYYY-WW"), oldest first. `total`
  /// is the session count (same map shape as [getWeeklyVolume]).
  Future<List<Map<String, dynamic>>> getWeeklySessions({String? planId}) async {
    final results = await customSelect(
      "SELECT strftime('%Y-%W', COALESCE(finished_at, started_at), 'unixepoch', 'localtime') AS week, "
      'COUNT(*) AS total '
      'FROM workouts '
      "WHERE status = 'completed' AND COALESCE(finished_at, started_at) IS NOT NULL"
      '${_planFilter(planId, 'plan_id')} '
      'GROUP BY week '
      'ORDER BY week',
      variables: _planVars(planId),
    ).get();
    return results
        .map((r) => {
              'week': r.read<String>('week'),
              'total': r.read<int>('total'),
            })
        .toList();
  }

  /// Time and distance totals of run segments (completed or not).
  Future<RunTotals> getRunTotals({String? planId}) async {
    final row = await customSelect(
      "SELECT COALESCE(SUM(CASE WHEN ws.unit = 'seconds' THEN ws.performed END), 0) AS secs, "
      "COALESCE(SUM(COALESCE(ws.elapsed_sec, CASE WHEN ws.unit = 'seconds' THEN ws.performed END)), 0) AS total_secs, "
      "COALESCE(SUM(CASE WHEN ws.unit = 'meters' THEN ws.prescribed END), 0) AS planned_m, "
      "COALESCE(SUM(CASE WHEN ws.unit = 'meters' THEN ws.performed END), 0) AS done_m "
      'FROM workout_steps ws '
      'JOIN workouts w ON w.id = ws.workout_id '
      "WHERE ws.unit IN ('seconds', 'meters')${_planFilter(planId, 'w.plan_id')}",
      variables: _planVars(planId),
    ).getSingle();
    return RunTotals(
      timedSeconds: row.read<int>('secs'),
      totalSeconds: row.read<int>('total_secs'),
      plannedMeters: row.read<int>('planned_m'),
      doneMeters: row.read<int>('done_m'),
      sessions: await getCompletedWorkoutCount(planId: planId),
    );
  }

  /// Every workout (any status) with set counts, newest first.
  Future<List<WorkoutSummary>> getWorkoutSummaries({String? planId}) async {
    final rows = await customSelect(
      'SELECT w.id, w.week, w.day, w."column" AS col, w.status, w.started_at, w.finished_at, w.repeat_flag, '
      'COUNT(ws.id) AS total_sets, '
      'COUNT(ws.performed) AS done_sets, '
      "COALESCE(SUM(CASE WHEN ws.unit = 'reps' THEN ws.performed END), 0) AS total_reps, "
      "COALESCE(SUM(CASE WHEN ws.unit = 'seconds' THEN ws.performed END), 0) AS secs, "
      "COALESCE(SUM(CASE WHEN ws.unit = 'meters' THEN ws.elapsed_sec END), 0) AS elapsed_secs, "
      "COALESCE(SUM(CASE WHEN ws.unit = 'meters' THEN ws.performed END), 0) AS meters, "
      "COALESCE(MAX(CASE WHEN ws.unit IN ('seconds', 'meters') THEN 1 ELSE 0 END), 0) AS is_run "
      'FROM workouts w '
      'LEFT JOIN workout_steps ws ON ws.workout_id = w.id '
      'WHERE 1 = 1${_planFilter(planId, 'w.plan_id')} '
      'GROUP BY w.id '
      'ORDER BY COALESCE(w.finished_at, w.started_at) DESC, w.id DESC',
      variables: _planVars(planId),
    ).get();
    return rows
        .map((r) => WorkoutSummary(
              id: r.read<int>('id'),
              week: r.read<int>('week'),
              day: r.read<int>('day'),
              column: r.read<int>('col'),
              status: r.read<String>('status'),
              startedAt: r.readNullable<DateTime>('started_at'),
              finishedAt: r.readNullable<DateTime>('finished_at'),
              totalSets: r.read<int>('total_sets'),
              doneSets: r.read<int>('done_sets'),
              totalReps: r.read<int>('total_reps'),
              repeatFlag: r.read<bool>('repeat_flag'),
              timedSeconds: r.read<int>('secs'),
              elapsedSeconds: r.read<int>('elapsed_secs'),
              meters: r.read<int>('meters'),
              isRun: r.read<int>('is_run') == 1,
            ))
        .toList();
  }

  /// Best performed `+` set per workout, oldest first.
  Future<List<PlusSetPoint>> getPlusSetHistory({String? planId}) async {
    final rows = await customSelect(
      'SELECT w.id, w.week, w.day, COALESCE(w.finished_at, w.started_at) AS at, '
      'MAX(ws.performed) AS best, ws.prescribed AS prescribed '
      'FROM workouts w '
      'JOIN workout_steps ws ON ws.workout_id = w.id '
      'WHERE ws.is_plus = 1 AND ws.performed IS NOT NULL AND COALESCE(w.finished_at, w.started_at) IS NOT NULL'
      '${_planFilter(planId, 'w.plan_id')} '
      'GROUP BY w.id '
      'ORDER BY at',
      variables: _planVars(planId),
    ).get();
    return rows
        .map((r) => PlusSetPoint(
              workoutId: r.read<int>('id'),
              week: r.read<int>('week'),
              day: r.read<int>('day'),
              date: r.read<DateTime>('at'),
              best: r.read<int>('best'),
              prescribed: r.read<int>('prescribed'),
            ))
        .toList();
  }

  // ---------------------------------------------------------------- Admin

  /// Deletes every row in every table (child tables first for FK safety).
  Future<void> resetAll() => transaction(() async {
        await delete(tests).go();
        await delete(workoutSteps).go();
        await delete(workouts).go();
        await delete(scheduledSlots).go();
        await delete(planStates).go();
        await delete(users).go();
      });
}
