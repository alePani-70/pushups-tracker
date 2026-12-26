import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan_repository.dart';
import 'package:pushups_tracker/domain/models/units.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/export_service.dart';
import 'package:pushups_tracker/services/import_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

const pushups = 'pushups_100';
const pullups = 'pullups_50';
const c25k = 'couch_to_5k';

final monday = DateTime(2026, 11, 2, 18);

/// One step seed: (unit, prescribed, performed, isPlus, pace, elapsedSec).
typedef StepSeed = (String unit, int prescribed, int? performed, bool isPlus, String? pace, int? elapsed);

/// Inserts a slot + a workout + its steps; returns the workout id.
Future<int> seedWorkout(
  AppDatabase db,
  String planId, {
  required DateTime at,
  required List<StepSeed> steps,
  String status = 'completed',
  DateTime? finishedAt,
  int week = 1,
  int day = 0,
  int column = 1,
  bool repeatFlag = false,
}) async {
  final slotId = await db.insertSlot(ScheduledSlotsCompanion(
    planId: Value(planId),
    dueAt: Value(at),
    week: Value(week),
    day: Value(day),
    kind: const Value('workout'),
    status: Value(status == 'completed' ? 'done' : 'rescheduled'),
  ));
  final workoutId = await db.insertWorkout(WorkoutsCompanion(
    scheduledSlotId: Value(slotId),
    planId: Value(planId),
    week: Value(week),
    day: Value(day),
    column: Value(column),
    status: Value(status),
    startedAt: Value(at),
    finishedAt: status == 'completed' ? Value(finishedAt ?? at.add(const Duration(minutes: 30))) : const Value(null),
    repeatFlag: Value(repeatFlag),
  ));
  for (var i = 0; i < steps.length; i++) {
    final (unit, prescribed, performed, isPlus, pace, elapsed) = steps[i];
    await db.insertStep(WorkoutStepsCompanion(
      workoutId: Value(workoutId),
      stepIndex: Value(i),
      unit: Value(unit),
      prescribed: Value(prescribed),
      performed: Value(performed),
      isPlus: Value(isPlus),
      pace: Value(pace),
      elapsedSec: Value(elapsed),
    ));
  }
  return workoutId;
}

/// A complete dataset across the three bundled plans: two profiles' worth of
/// data is overkill — one profile, three plan_states (one active, one paused,
/// one completed), workouts in each plan, steps of every unit, tests, slots.
Future<void> seedEverything(AppDatabase db) async {
  await db.createUser(const UsersCompanion(
    name: Value('Alejandro'),
    age: Value(41),
    weightKg: Value(74.5),
    sex: Value('male'),
    daysOfWeek: Value('[1,3,5]'),
    timeOfDay: Value('19:30'),
    notifEnabled: Value(true),
    notifDayBefore: Value(true),
    onboardingComplete: Value(true),
  ));
  await db.upsertPlanState(const PlanStatesCompanion(
    planId: Value(c25k),
    status: Value('active'),
    currentWeek: Value(3),
    currentDay: Value(1),
    startedAt: Value(null),
    pausedAt: Value(null),
  ));
  await db.upsertPlanState(const PlanStatesCompanion(
    planId: Value(pushups),
    status: Value('paused'),
    currentWeek: Value(5),
    currentDay: Value(0),
    currentColumn: Value(2),
    startedAt: Value(null),
    pausedAt: Value(null),
  ));
  await db.upsertPlanState(PlanStatesCompanion(
    planId: const Value(pullups),
    status: const Value('completed'),
    currentWeek: const Value(6),
    currentDay: const Value(2),
    currentColumn: const Value(3),
    completedAt: Value(DateTime(2026, 10, 30, 12)),
  ));

  await seedWorkout(db, pushups, at: monday, steps: const [
    ('reps', 10, 10, false, null, null),
    ('reps', 9, 15, true, null, null),
  ], week: 4, day: 0, column: 2);
  await seedWorkout(db, pullups, at: monday.add(const Duration(days: 1)), steps: const [
    ('reps', 3, 3, false, null, null),
    ('reps', 4, 6, true, null, null),
  ], week: 6, day: 2, column: 3, finishedAt: monday.add(const Duration(days: 1, hours: 1)));
  await seedWorkout(db, c25k, at: monday.add(const Duration(days: 2)), steps: const [
    ('seconds', 300, 300, false, 'walk', 301),
    ('meters', 5000, 5000, false, 'jog', 1980),
    ('seconds', 300, 300, false, 'walk', 300),
  ], week: 12, day: 2);
  await seedWorkout(db, c25k, at: monday.add(const Duration(days: 4)), status: 'incomplete', steps: const [
    ('seconds', 300, 300, false, 'walk', 300),
    ('meters', 4500, null, false, 'jog', null),
  ], week: 12, day: 1);

  await db.insertTest(const TestsCompanion(
      planId: Value(pushups), kind: Value('initial'), result: Value(14)));
  await db.insertTest(const TestsCompanion(
      planId: Value(pullups), kind: Value('exhaustion'), result: Value(5)));
  await db.insertTest(const TestsCompanion(
      planId: Value(c25k), kind: Value('initial'), result: Value(0)));
  await db.insertSlot(ScheduledSlotsCompanion(
    planId: const Value(c25k),
    dueAt: Value(monday.add(const Duration(days: 6))),
    week: const Value(3),
    day: const Value(2),
    kind: const Value('workout'),
    status: const Value('pending'),
  ));
}

Future<void> seedOtherData(AppDatabase db) async {
  await db.createUser(const UsersCompanion(
    name: Value('Someone else'),
    daysOfWeek: Value('[2,4]'),
    timeOfDay: Value('07:00'),
    onboardingComplete: Value(true),
  ));
  await seedWorkout(db, pushups, at: DateTime(2025, 1, 1), steps: const [
    ('reps', 1, 1, false, null, null),
  ]);
}

/// Same tables, rows sorted by their identifying key (select order can differ).
Map<String, dynamic> canonical(Map<String, List<Map<String, dynamic>>> tables) {
  return {
    for (final e in tables.entries) e.key: [...e.value.map((r) => r.toString())]..sort(),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PlanRepository repo;
  late String Function(String) planName;

  setUpAll(() async {
    mockNotificationsChannel();
    repo = await loadPlanRepo();
    planName = (id) => repo.planOrNull(id)?.name ?? '';
  });

  group('ImportService', () {
    late AppDatabase db;
    late ExportService export;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = memoryDb();
      export = ExportService(db, planName: planName);
    });
    tearDown(() => db.close());

    test('round trip: every row of every plan comes back identical', () async {
      await seedEverything(db);
      final before = await export.dumpTables();
      final backup = jsonEncode(await export.buildBackup(exportedAt: DateTime(2026, 12, 19)));

      // Into a fresh database.
      final restored = memoryDb();
      addTearDown(restored.close);
      final service = ImportService(restored);
      final contents = await service.importJson(backup);

      final after = await ExportService(restored, planName: planName).dumpTables();
      expect(canonical(after), canonical(before));

      // Progress per program survived: active plan, paused position, completed row.
      final active = await restored.getActivePlanState();
      expect(active?.planId, c25k);
      expect((active?.currentWeek, active?.currentDay), (3, 1));
      final paused = await restored.getPlanState(pushups);
      expect((paused?.status, paused?.currentWeek, paused?.currentColumn), ('paused', 5, 2));
      final completed = await restored.getPlanState(pullups);
      expect((completed?.status, completed?.completedAt != null), ('completed', true));

      // History, run totals and the pending reminder slot are all there.
      expect(await restored.getCompletedWorkoutCount(), 3);
      expect(await restored.getTotalPushups(planId: pushups), 10 + 15);
      expect((await restored.getRunTotals(planId: c25k)).doneMeters, 5000);
      final pending = await restored.getPendingSlots();
      expect(pending.single.planId, c25k);
      expect(contents.activePlanId, c25k);
      expect(contents.workouts, 4);
      expect(contents.tests, 3);
    });

    test('replaces existing data instead of merging', () async {
      await seedEverything(db);
      final backup = jsonEncode(await export.buildBackup());

      final target = memoryDb();
      addTearDown(target.close);
      await seedOtherData(target);

      await ImportService(target).importJson(backup);

      expect((await target.getUser())?.name, 'Alejandro');
      expect(await target.getCompletedWorkoutCount(), 3);
      final workouts = await target.select(target.workouts).get();
      expect(workouts, hasLength(4));
      expect(workouts.any((w) => w.planId == pushups && w.week == 1 && w.day == 0), isFalse,
          reason: 'the pre-existing pushups workout must be gone');
      expect(await target.getAllTests(), hasLength(3));
    });

    test('several imports of the same backup are idempotent', () async {
      await seedEverything(db);
      final backup = jsonEncode(await export.buildBackup());
      final target = memoryDb();
      addTearDown(target.close);
      final service = ImportService(target);
      await service.importJson(backup);
      final first = canonical(await ExportService(target, planName: planName).dumpTables());
      await service.importJson(backup);
      final second = canonical(await ExportService(target, planName: planName).dumpTables());
      expect(second, first);
    });

    test('inspect reports what the file contains and leaves the DB untouched', () async {
      await seedEverything(db);
      final backup = jsonEncode(await export.buildBackup(exportedAt: DateTime(2026, 12, 19, 10, 30)));
      final target = memoryDb();
      addTearDown(target.close);

      final contents = ImportService(target).inspect(backup);
      expect(contents.exportedAt, DateTime(2026, 12, 19, 10, 30));
      expect(contents.schemaVersion, db.schemaVersion);
      expect(contents.users, 1);
      expect(contents.planStates, 3);
      expect(contents.pendingSlots, 1);
      expect(contents.workouts, 4);
      expect(contents.steps, 9);
      expect(contents.tests, 3);
      expect(contents.planIds, [c25k, pushups, pullups]);
      expect(contents.activePlanId, c25k);
      expect(contents.summaryLine, '3 programs · 1 profile · 4 workouts · 9 steps · 3 tests');
      expect(await target.getUser(), isNull);
    });

    test('rejects files that are not Konatus backups', () async {
      final service = ImportService(db);
      for (final (source, message) in [
        ('not json at all', 'not valid JSON'),
        ('[1, 2, 3]', 'not a Konatus backup'),
        (jsonEncode({'app': 'something_else', 'schemaVersion': 4, 'tables': {}}), 'not a Konatus backup'),
        (jsonEncode({'app': 'pushups_tracker', 'schemaVersion': 4}), 'no tables'),
        (jsonEncode({'app': 'pushups_tracker'}), 'missing schema version'),
      ]) {
        await expectLater(
          service.importJson(source),
          throwsA(isA<BackupFormatException>().having((e) => e.message, 'message', contains(message))),
          reason: source.length < 40 ? source : null,
        );
      }
    });

    test('rejects a backup from a newer schema without touching current data', () async {
      await seedOtherData(db);
      final doc = {'app': 'pushups_tracker', 'schemaVersion': db.schemaVersion + 1, 'tables': <String, dynamic>{}};
      await expectLater(
        ImportService(db).importJson(jsonEncode(doc)),
        throwsA(isA<BackupFormatException>()
            .having((e) => e.message, 'message', contains('newer version of Konatus'))),
      );
      expect((await db.getUser())?.name, 'Someone else');
    });

    test('a damaged row rolls nothing back into the DB (validated before writing)', () async {
      await seedOtherData(db);
      await seedWorkout(db, pushups, at: monday, steps: const [
        ('reps', 10, 10, false, null, null),
      ]);
      final backup = jsonDecode(jsonEncode(await export.buildBackup())) as Map<String, dynamic>;
      // Break a foreign key: point every workout at a slot that does not exist.
      final tables = backup['tables'] as Map<String, dynamic>;
      for (final w in tables['workouts'] as List) {
        (w as Map<String, dynamic>)['scheduledSlotId'] = 99999;
      }
      await expectLater(
        ImportService(db).importJson(jsonEncode(backup)),
        throwsA(isA<BackupFormatException>()
            .having((e) => e.message, 'message', contains('missing schedule slot'))),
      );
      // Original data is intact.
      expect((await db.getUser())?.name, 'Someone else');
      expect(await db.getCompletedWorkoutCount(), 2);
    });

    test('damaged values get a clear message', () async {
      await seedEverything(db);
      final backup = jsonDecode(jsonEncode(await export.buildBackup())) as Map<String, dynamic>;

      final badDate = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
      ((badDate['tables'] as Map<String, dynamic>)['scheduled_slots'] as List).first['dueAt'] = 'yesterday';
      await expectLater(
        ImportService(db).importJson(jsonEncode(badDate)),
        throwsA(isA<BackupFormatException>().having((e) => e.message, 'message', contains('dueAt'))),
      );

      final duplicate = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
      final workouts = (duplicate['tables'] as Map<String, dynamic>)['workouts'] as List;
      (workouts[1] as Map<String, dynamic>)['id'] = (workouts[0] as Map<String, dynamic>)['id'];
      await expectLater(
        ImportService(db).importJson(jsonEncode(duplicate)),
        throwsA(isA<BackupFormatException>().having((e) => e.message, 'message', contains('duplicate workout'))),
      );

      final twoActive = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
      final states = (twoActive['tables'] as Map<String, dynamic>)['plan_states'] as List;
      (states[1] as Map<String, dynamic>)['status'] = 'active';
      await expectLater(
        ImportService(db).importJson(jsonEncode(twoActive)),
        throwsA(isA<BackupFormatException>().having((e) => e.message, 'message', contains('more than one program'))),
      );
    });

    test('a pre-multi-plan (v2) backup imports as pushups_100 with the legacy position', () async {
      final target = memoryDb();
      addTearDown(target.close);
      // Shape of a backup from before schema v3: no plan_states, no planId,
      // no unit/pace/elapsedSec, and the position columns on the users row.
      final legacy = {
        'app': 'pushups_tracker',
        'exportedAt': '2026-10-01T09:00:00.000',
        'schemaVersion': 2,
        'tables': {
          'users': [
            {
              'id': 1,
              'createdAt': '2026-09-01T09:00:00.000',
              'name': 'Ale',
              'age': 41,
              'weightKg': 75.0,
              'sex': 'male',
              'daysOfWeek': '[1,3,5]',
              'timeOfDay': '18:00',
              'notifEnabled': false,
              'notifDayBefore': false,
              'onboardingComplete': true,
              // legacy position columns
              'currentWeek': 4,
              'currentDay': 1,
              'currentColumn': 2,
              'pendingTest': null,
              'programCompletedAt': null,
            }
          ],
          'scheduled_slots': [
            {
              'id': 7,
              'dueAt': '2026-09-03T18:00:00.000',
              'week': 4,
              'day': 1,
              'kind': 'workout',
              'status': 'done',
              'attemptOfDay': 1,
              'backlogCount': 0,
              'notes': null,
              'resumeWorkoutId': null,
            }
          ],
          'workouts': [
            {
              'id': 3,
              'scheduledSlotId': 7,
              'week': 4,
              'day': 1,
              'column': 2,
              'status': 'completed',
              'startedAt': '2026-09-03T18:00:00.000',
              'finishedAt': '2026-09-03T18:20:00.000',
              'repeatFlag': false,
            }
          ],
          'workout_steps': [
            {
              'id': 10,
              'workoutId': 3,
              'setIndex': 0,
              'prescribed': 12,
              'isPlus': false,
              'performed': 12,
              'restExtendedSec': 0,
            },
            {
              'id': 11,
              'workoutId': 3,
              'setIndex': 1,
              'prescribed': 10,
              'isPlus': true,
              'performed': 14,
              'restExtendedSec': 30,
            },
          ],
          'tests': [
            {
              'id': 2,
              'kind': 'initial',
              'scheduledSlotId': null,
              'result': 13,
              'takenAt': '2026-09-01T09:00:00.000',
              'routing': null,
            }
          ],
        },
      };

      final contents = await ImportService(target).importJson(jsonEncode(legacy));
      expect(contents.schemaVersion, 2);
      expect(contents.activePlanId, pushups);

      final state = await target.getActivePlanState();
      expect(state?.planId, pushups);
      expect((state?.currentWeek, state?.currentDay, state?.currentColumn), (4, 1, 2));
      expect(state?.status, 'active');

      expect((await target.getWorkout(3))?.planId, pushups);
      final steps = await target.getStepsForWorkout(3);
      expect(steps.map((s) => (s.stepIndex, s.unit, s.performed, s.elapsedSec)), [
        (0, 'reps', 12, null),
        (1, 'reps', 14, null),
      ]);
      expect(steps[1].restExtendedSec, 30);
      expect((await target.getAllTests()).single.planId, pushups);
      expect(await target.getCompletedWorkoutCount(), 1);

      // Works only once: a current-format backup of the imported data is normal.
      final again = await ExportService(target, planName: planName).buildBackup();
      expect((again['tables'] as Map)['workouts'], hasLength(1));
    });

    test('settings: a backup with settings restores preferences; one without leaves them alone', () async {
      final settings = AppSettings();
      await settings.load();
      await settings.setUnits(UnitSystem.imperial);
      await settings.setTheme(ThemeSetting.dark);
      await settings.setHaptics(false);
      await settings.setSound(false);
      await settings.setTimerAlerts(false);
      await settings.setVoiceAnnouncements(false);
      await settings.setKeepAwake(false);

      await seedEverything(db);
      final exporter = ExportService(db, planName: planName, settings: settings);
      final backup = jsonEncode(await exporter.buildBackup());
      expect(jsonDecode(backup)['settings'], settings.toBackupJson());

      // Fresh phone: defaults, then imports the backup.
      SharedPreferences.setMockInitialValues({});
      final restored = AppSettings();
      await restored.load();
      expect((restored.units, restored.theme, restored.haptics), (UnitSystem.metric, ThemeSetting.system, true));

      final target = memoryDb();
      addTearDown(target.close);
      await ImportService(target, settings: restored).importJson(backup);
      expect((restored.units, restored.theme, restored.haptics), (UnitSystem.imperial, ThemeSetting.dark, false));
      expect((restored.sound, restored.keepAwake, restored.timerAlerts, restored.voiceAnnouncements),
          (false, false, false, false));
      // Persisted, not just in memory.
      final reloaded = AppSettings();
      await reloaded.load();
      expect((reloaded.units, reloaded.theme), (UnitSystem.imperial, ThemeSetting.dark));

      // A backup without a settings section (older export) keeps current prefs.
      await reloaded.setTheme(ThemeSetting.light);
      final oldBackup = jsonEncode(await ExportService(target, planName: planName).buildBackup());
      expect(jsonDecode(oldBackup).containsKey('settings'), isFalse);
      await ImportService(target, settings: reloaded).importJson(oldBackup);
      expect((reloaded.units, reloaded.theme), (UnitSystem.imperial, ThemeSetting.light));
    });

    test('unknown settings keys and values are ignored', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings();
      await settings.load();
      await settings.applyBackupJson({'theme': 'neon', 'units': 42, 'haptics': 'yes', 'futureKey': true});
      expect((settings.theme, settings.units, settings.haptics), (ThemeSetting.system, UnitSystem.metric, true));
    });
  });

  group('ExportService JSON backup', () {
    late AppDatabase db;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = memoryDb();
    });
    tearDown(() => db.close());

    test('includes the settings section only when AppSettings is wired in', () async {
      await seedEverything(db);
      final plain = await ExportService(db, planName: planName).buildBackup();
      expect(plain.keys.toList(), ['app', 'exportedAt', 'schemaVersion', 'tables', 'activePlanId', 'plans']);

      final settings = AppSettings();
      await settings.load();
      final withSettings = await ExportService(db, planName: planName, settings: settings).buildBackup();
      expect(withSettings.keys.last, 'settings');
      expect(withSettings['settings'], isA<Map<String, Object?>>());
    });
  });
}
