import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/data/plan_repository.dart';
import 'package:pushups_tracker/presentation/dashboard/dashboard_screen.dart';
import 'package:pushups_tracker/presentation/preview/workout_preview_screen.dart';
import 'package:pushups_tracker/presentation/progress/progress_screen.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/presentation/workout_session/bloc/workout_bloc.dart';
import 'package:pushups_tracker/presentation/workout_session/workout_session_screen.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/export_service.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';
import 'package:pushups_tracker/services/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

const pushups = 'pushups_100';
const pullups = 'pullups_50';
const c25k = 'couch_to_5k';

/// One step row to seed: (unit, prescribed, performed, isPlus, pace).
typedef StepSeed = (String unit, int prescribed, int? performed, bool isPlus, String? pace);

/// Inserts a slot + workout + its steps for [planId]; returns the workout id.
Future<int> seedWorkout(
  AppDatabase db,
  String planId, {
  required DateTime at,
  required List<StepSeed> steps,
  String status = 'completed',
  int week = 1,
  int day = 0,
  int column = 1,
}) async {
  final slotId = await db.insertSlot(ScheduledSlotsCompanion(
    planId: Value(planId),
    dueAt: Value(at),
    week: Value(week),
    day: Value(day),
    kind: const Value('workout'),
    status: const Value('done'),
  ));
  final workoutId = await db.insertWorkout(WorkoutsCompanion(
    scheduledSlotId: Value(slotId),
    planId: Value(planId),
    week: Value(week),
    day: Value(day),
    column: Value(column),
    status: Value(status),
    startedAt: Value(at),
    finishedAt: Value(at.add(const Duration(minutes: 30))),
  ));
  for (var i = 0; i < steps.length; i++) {
    final (unit, prescribed, performed, isPlus, pace) = steps[i];
    await db.insertStep(WorkoutStepsCompanion(
      workoutId: Value(workoutId),
      stepIndex: Value(i),
      unit: Value(unit),
      prescribed: Value(prescribed),
      performed: Value(performed),
      isPlus: Value(isPlus),
      pace: Value(pace),
    ));
  }
  return workoutId;
}

/// Phase 6: per-plan progress, exports with plan identity, polish (segment
/// wording, timer-alerts rename, run-mode pause / resume).
void main() {
  late PlanRepository repo;
  late PlanLookup planFor;

  setUpAll(() async {
    mockNotificationsChannel();
    repo = await loadPlanRepo();
    planFor = lookupWith(repo);
  });

  // Seeds three plans' history in one DB: pushups (2 workouts + tests),
  // pullups (1 workout + test), 5K (2 completed + 1 incomplete runs).
  final monday = DateTime(2026, 11, 2, 18);
  Future<void> seedAllPlans(AppDatabase db) async {
    await seedWorkout(db, pushups, at: monday, steps: [
      ('reps', 10, 10, false, null),
      ('reps', 12, 12, false, null),
      ('reps', 9, 15, true, null),
    ]);
    await seedWorkout(db, pushups, at: monday.add(const Duration(days: 2)), day: 1, steps: [
      ('reps', 11, 11, false, null),
      ('reps', 10, 20, true, null),
    ]);
    await seedWorkout(db, pullups, at: monday.add(const Duration(days: 1)), steps: [
      ('reps', 3, 3, false, null),
      ('reps', 4, 6, true, null),
    ]);
    await seedWorkout(db, c25k, at: monday, steps: [
      ('seconds', 300, 300, false, 'walk'),
      ('seconds', 60, 60, false, 'jog'),
      ('seconds', 300, 300, false, 'walk'),
    ]);
    await seedWorkout(db, c25k, at: monday.add(const Duration(days: 7)), week: 12, day: 2, steps: [
      ('seconds', 300, 300, false, 'walk'),
      ('meters', 5000, 5000, false, 'jog'),
      ('seconds', 300, 300, false, 'walk'),
    ]);
    await seedWorkout(db, c25k, at: monday.add(const Duration(days: 9)), week: 12, day: 1, status: 'incomplete',
        steps: [
          ('seconds', 300, 300, false, 'walk'),
          ('meters', 4500, null, false, 'jog'),
          ('seconds', 300, null, false, 'walk'),
        ]);
    await db.insertTest(TestsCompanion(planId: const Value(pushups), kind: const Value('initial'),
        result: const Value(14), takenAt: Value(monday.subtract(const Duration(days: 1)))));
    await db.insertTest(TestsCompanion(planId: const Value(pullups), kind: const Value('initial'),
        result: const Value(5), takenAt: Value(monday.subtract(const Duration(days: 1)))));
    await db.insertSlot(ScheduledSlotsCompanion(
      planId: const Value(c25k),
      dueAt: Value(monday.add(const Duration(days: 4))),
      week: const Value(1),
      day: const Value(1),
      kind: const Value('workout'),
      status: const Value('missed'),
    ));
  }

  group('per-plan metrics (in-memory DB)', () {
    late AppDatabase db;
    setUp(() async {
      db = memoryDb();
      await seedAllPlans(db);
    });
    tearDown(() => db.close());

    test('strength aggregates only count their own plan', () async {
      expect(await db.getTotalPushups(planId: pushups), 10 + 12 + 15 + 11 + 20);
      expect(await db.getTotalPushups(planId: pullups), 9);
      expect(await db.getBestSet(planId: pushups), 20);
      expect(await db.getBestSet(planId: pullups), 6);
      expect(await db.getBestTest(planId: pushups), 14);
      expect(await db.getBestTest(planId: pullups), 5);
      expect((await db.getAllTests(planId: pullups)).map((t) => t.result), [5]);
      expect(await db.getCompletedWorkoutCount(planId: pushups), 2);

      final plus = await db.getPlusSetHistory(planId: pushups);
      expect(plus.map((p) => (p.prescribed, p.best)), [(9, 15), (10, 20)]);
      expect((await db.getPlusSetHistory(planId: pullups)).map((p) => p.best), [6]);
      expect(await db.getPlusSetHistory(planId: c25k), isEmpty);

      final weekly = await db.getWeeklyVolume(planId: pushups);
      expect(weekly.fold<int>(0, (s, w) => s + (w['total'] as int)), 68);
    });

    test('run seconds and meters never leak into rep totals', () async {
      expect(await db.getTotalPushups(planId: c25k), 0);
      expect(await db.getBestSet(planId: c25k), 0);
      expect(await db.getWeeklyVolume(planId: c25k), isEmpty);
      // Unfiltered totals (legacy callers) also only count reps.
      expect(await db.getTotalPushups(), 68 + 9);
      expect(await db.getBestSet(), 20);
    });

    test('run plan: time, planned/done distance and sessions per week', () async {
      final run = await db.getRunTotals(planId: c25k);
      expect(run.timedSeconds, (300 + 60 + 300) + (300 + 300) + 300); // incl. the incomplete run
      expect(run.plannedMeters, 5000 + 4500);
      expect(run.doneMeters, 5000);
      expect(run.sessions, 2);

      final weekly = await db.getWeeklySessions(planId: c25k);
      expect(weekly.map((w) => w['total']), [1, 1]);
      expect(await db.getWeeklySessions(planId: pushups), hasLength(1)); // both in one week
      expect((await db.getWeeklySessions(planId: pushups)).single['total'], 2);

      final strengthRun = await db.getRunTotals(planId: pushups);
      expect((strengthRun.timedSeconds, strengthRun.plannedMeters, strengthRun.doneMeters), (0, 0, 0));
    });

    test('history rows are filtered by plan and carry run metrics', () async {
      final runs = await db.getWorkoutSummaries(planId: c25k);
      expect(runs, hasLength(3));
      expect(runs.every((w) => w.isRun), isTrue);
      final incomplete = runs.firstWhere((w) => w.status == 'incomplete');
      expect((incomplete.doneSets, incomplete.totalSets, incomplete.timedSeconds, incomplete.meters), (1, 3, 300, 0));
      final fiveK = runs.firstWhere((w) => w.week == 12 && w.status == 'completed');
      expect((fiveK.timedSeconds, fiveK.meters, fiveK.totalReps), (600, 5000, 0));

      final strength = await db.getWorkoutSummaries(planId: pullups);
      expect(strength.single.isRun, isFalse);
      expect(strength.single.totalReps, 9);

      expect((await db.getSlotHistory(planId: c25k)), hasLength(1));
      expect(await db.getSlotHistory(planId: pushups), isEmpty);
      expect(await db.getWorkoutSummaries(), hasLength(6));
    });
  });

  group('Progress screen', () {
    late AppDatabase db;
    setUp(() async {
      db = memoryDb();
      await seedAllPlans(db);
    });
    tearDown(() => db.close());

    /// Lets the DB queries (real async) finish until the History section shows.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
        if (find.text('History').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
    }

    Future<void> pump(WidgetTester tester, String planId) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: ProgressScreen(db: db, plans: repo.plans, initialPlanId: planId),
      ));
      await settle(tester);
    }

    testWidgets('run plan shows its name, time, distance and sessions only', (tester) async {
      await pump(tester, c25k);
      expect(find.descendant(of: find.byKey(const ValueKey('progress-plan-name')), matching: find.text('Couch to 5K'), matchRoot: true),
          findsOneWidget);
      expect(find.text('Total Time'), findsOneWidget);
      expect(find.text('26:00'), findsOneWidget); // 1560 s of timed segments (all 5K workouts)
      expect(find.text('5.00 km / 9.50 km'), findsOneWidget);
      expect(find.text('Sessions per Week'), findsOneWidget);
      expect(find.text('Total Reps'), findsNothing);
      expect(find.text('Max Reps Over Time'), findsNothing);
      expect(find.textContaining('Incomplete — 1/3 segments'), findsOneWidget);
      expect(find.textContaining('sets'), findsNothing);
      await tester.runAsync(() => db.close());
    });

    testWidgets('switching to a strength plan reloads its own metrics', (tester) async {
      await pump(tester, c25k);
      await tester.tap(find.byKey(const ValueKey('progress-plan-$pullups')));
      await settle(tester);

      final pullupsName = repo.plan(pullups).name;
      expect(find.descendant(of: find.byKey(const ValueKey('progress-plan-name')), matching: find.text(pullupsName), matchRoot: true),
          findsOneWidget);
      expect(find.text('Total Reps'), findsOneWidget);
      // Pull-up reps only: not the 68 push-ups, nor 77 for both plans.
      final totalCard = find.ancestor(of: find.text('Total Reps'), matching: find.byType(Column)).first;
      expect(find.descendant(of: totalCard, matching: find.text('9')), findsOneWidget);
      expect(find.text('68'), findsNothing);
      expect(find.text('77'), findsNothing);
      expect(find.text('Total Time'), findsNothing);
      expect(find.text('Pull-ups per Week'), findsOneWidget);
      await tester.runAsync(() => db.close());
    });
  });

  group('export', () {
    late AppDatabase db;
    late ExportService export;
    setUp(() async {
      db = memoryDb();
      await seedUser(db);
      await seedAllPlans(db);
      await db.upsertPlanState(const PlanStatesCompanion(planId: Value(c25k), status: Value('active')));
      export = ExportService(db, planName: (id) => repo.planOrNull(id)?.name);
    });
    tearDown(() => db.close());

    test('every plan-scoped row ends with planId and planName; legacy columns keep their order', () async {
      final tables = await export.dumpTables();

      final workouts = tables['workouts']!;
      expect(workouts.first.keys.toList(), [
        'id', 'scheduledSlotId', 'week', 'day', 'column', 'status', 'startedAt', 'finishedAt', 'repeatFlag',
        'clientUuid', 'source', 'planId', 'planName', // schema v5 columns after the legacy ones
      ]);
      expect(workouts.map((w) => (w['planId'], w['planName'])).toSet(), {
        (pushups, repo.plan(pushups).name),
        (pullups, repo.plan(pullups).name),
        (c25k, 'Couch to 5K'),
      });

      final slots = tables['scheduled_slots']!.first.keys.toList();
      expect(slots.sublist(0, 10), [
        'id', 'dueAt', 'week', 'day', 'kind', 'status', 'attemptOfDay', 'backlogCount', 'notes', 'resumeWorkoutId'
      ]);
      expect(slots.sublist(slots.length - 2), ['planId', 'planName']);

      expect(tables['tests']!.first.keys.toList(),
          ['id', 'kind', 'scheduledSlotId', 'result', 'takenAt', 'routing', 'planId', 'planName']);

      // Steps have no planId column: it is resolved through their workout.
      final steps = tables['workout_steps']!;
      expect(steps.first.keys.toList(), [
        'id', 'workoutId', 'stepIndex', 'prescribed', 'isPlus', 'performed', 'restExtendedSec', 'unit', 'pace',
        'elapsedSec', 'planId', 'planName',
      ]);
      final meters = steps.firstWhere((s) => s['unit'] == 'meters');
      expect((meters['planId'], meters['planName']), (c25k, 'Couch to 5K'));

      final states = tables['plan_states']!.single;
      expect(states.keys.first, 'planId');
      expect((states.keys.last, states['planName']), ('planName', 'Couch to 5K'));

      expect(tables['users']!.single.containsKey('planId'), isFalse);
    });

    test('CSV header ends with the plan columns', () async {
      final csv = ExportService.toCsv((await export.dumpTables())['workouts']!);
      expect(csv.split('\n').first, endsWith(',planId,planName'));
      expect(csv, contains(',$c25k,Couch to 5K'));
    });

    test('JSON backup lists the plans and the active one; unknown plans get an empty name', () async {
      await seedWorkout(db, 'retired_plan', at: monday, steps: [('reps', 1, 1, false, null)]);
      final doc = await export.buildBackup(exportedAt: DateTime(2026, 11, 26));
      expect(doc.keys.toList(), ['app', 'exportedAt', 'schemaVersion', 'tables', 'activePlanId', 'plans']);
      expect(doc['activePlanId'], c25k);
      expect(doc['plans'], [
        {'id': c25k, 'name': 'Couch to 5K'},
        {'id': pullups, 'name': repo.plan(pullups).name},
        {'id': pushups, 'name': repo.plan(pushups).name},
        {'id': 'retired_plan', 'name': ''},
      ]);
    });

    test('rows from an old export (no planId) are read as pushups', () {
      expect(ExportService.planIdOf({'id': 1, 'week': 1, 'day': 0}), pushups);
      expect(ExportService.planIdOf({'id': 1, 'planId': c25k}), c25k);
    });
  });

  group('segment wording', () {
    test('resume / history / next-up texts say segments on run plans and sets on strength', () {
      expect(resumeProgressLine(2, 5, isRun: false), 'Resume incomplete workout — 2 of 5 sets done');
      expect(resumeProgressLine(3, 18, isRun: true), 'Resume incomplete workout — 3 of 18 segments done');

      final runDay = repo.plan(c25k).planFor(week: 1, day: 0)!;
      final strengthDay = repo.plan(pushups).planFor(week: 1, day: 0, column: 1)!;
      expect(nextUpDetailLine(runDay), '18 segments · ~${runDay.estimatedMinutes} min');
      expect(nextUpDetailLine(strengthDay), contains('min ${strengthDay.totalMinReps} reps'));
      expect(nextUpDetailLine(runDay), isNot(contains('reps')));

      expect(resumePreviewLine(4, runDay), '4 of 18 segments already done. Resuming continues from segment 5.');
      expect(resumePreviewLine(2, strengthDay), '2 of 5 sets already done. Resuming continues from set 3.');

      const run = WorkoutSummary(id: 1, week: 1, day: 0, column: 1, status: 'incomplete', startedAt: null,
          finishedAt: null, totalSets: 18, doneSets: 4, totalReps: 0, repeatFlag: false, timedSeconds: 600,
          isRun: true);
      expect(workoutHistoryLine(run, isRun: true), 'Incomplete — 4/18 segments · 10:00 total');
      const lift = WorkoutSummary(id: 2, week: 1, day: 0, column: 2, status: 'incomplete', startedAt: null,
          finishedAt: null, totalSets: 5, doneSets: 2, totalReps: 22, repeatFlag: false);
      expect(workoutHistoryLine(lift, isRun: false), 'Incomplete — 2/5 sets · 22 reps');
      expect(formatRunDuration(3930), '1:05:30');
    });

    testWidgets('run-day preview lists segments, not a reps table', (tester) async {
      // Tall viewport: the detail screen now has an overview strip and coach
      // note above the segment list, and a ListView only builds what is visible.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final day = repo.plan(c25k).planFor(week: 12, day: 2)!;
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: WorkoutPreviewScreen(plan: day, performed: const [300, null, null]),
      ));
      expect(find.text('SEGMENT'), findsOneWidget);
      expect(find.text('REPS'), findsNothing);
      expect(find.text('5.00 km jog'), findsOneWidget);
      expect(find.text('3 segments'), findsOneWidget);
      expect(find.text('1 of 3 segments already done. Resuming continues from segment 2.'), findsOneWidget);
      expect(find.textContaining('"+" set'), findsNothing);
    });
  });

  group('timer alerts setting (renamed from restEndAlert)', () {
    test('a stored legacy restEndAlert=false survives and is migrated to the new key', () async {
      SharedPreferences.setMockInitialValues({AppSettings.legacyRestEndAlertKey: false});
      final settings = AppSettings();
      await settings.load();
      expect(settings.timerAlerts, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings.timerAlerts'), isFalse);
      expect(prefs.containsKey(AppSettings.legacyRestEndAlertKey), isFalse);

      // A second launch reads the migrated value.
      final again = AppSettings();
      await again.load();
      expect(again.timerAlerts, isFalse);
    });

    test('the new key wins over a stale legacy value; default is on', () async {
      SharedPreferences.setMockInitialValues({'settings.timerAlerts': true, AppSettings.legacyRestEndAlertKey: false});
      final settings = AppSettings();
      await settings.load();
      expect(settings.timerAlerts, isTrue);

      SharedPreferences.setMockInitialValues({});
      final fresh = AppSettings();
      await fresh.load();
      expect(fresh.timerAlerts, isTrue);
      await fresh.setTimerAlerts(false);
      expect((await SharedPreferences.getInstance()).getBool('settings.timerAlerts'), isFalse);
    });
  });

  group('run mode pause / resume', () {
    late AppDatabase db;
    late ProgressionService progression;
    late AppSettings settings;
    final t0 = DateTime(2026, 11, 26, 7);
    late DateTime now;
    DateTime clock() => now;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'settings.timerAlerts': false,
        'settings.keepAwake': false,
        'settings.haptics': false,
        'settings.sound': false,
      });
      settings = AppSettings();
      await settings.load();
      db = memoryDb();
      progression = ProgressionService(db, planFor, RescheduleEngine(db, NotificationService(), planFor));
      now = t0;
    });
    tearDown(() => db.close());

    WorkoutBloc newBloc() =>
        WorkoutBloc(db, planFor(c25k), progression, SessionStore(), NotificationService(), settings, clock: clock);

    Future<WorkoutBlocState> send(WorkoutBloc bloc, WorkoutEvent event) async {
      bloc.add(event);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      return bloc.state;
    }

    Future<WorkoutBlocState> at(WorkoutBloc bloc, Duration sinceT0, [WorkoutEvent event = const SegmentTicked()]) {
      now = t0.add(sinceT0);
      return send(bloc, event);
    }

    test('pause freezes the countdown; resume continues from the same second', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);
      await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
      await send(bloc, const SegmentStarted()); // 5:00 warm-up walk

      var s = await at(bloc, const Duration(seconds: 100), const SegmentPaused());
      expect(s.workout!.isSegmentPaused, isTrue);
      expect(s.workout!.segmentSecondsRemaining, 200);

      // Ten minutes paused: ticks do nothing, nothing expires.
      s = await at(bloc, const Duration(minutes: 10));
      expect((s.workout!.currentSetIndex, s.workout!.segmentSecondsRemaining, s.segmentCue), (0, 200, 0));
      expect(s.workout!.sets[0].performed, isNull);

      s = await at(bloc, const Duration(minutes: 10), const SegmentResumed());
      final ws = s.workout!;
      expect(ws.isSegmentPaused, isFalse);
      expect(ws.segmentSecondsRemaining, 200);
      expect(ws.segmentEndsAt, t0.add(const Duration(minutes: 10, seconds: 200)));
      expect(ws.segmentStartedAt, t0.add(const Duration(minutes: 10, seconds: -100)));

      // The segment now ends 200 s after the resume, and the chain continues.
      s = await at(bloc, const Duration(minutes: 10, seconds: 199));
      expect(s.workout!.currentSetIndex, 0);
      s = await at(bloc, const Duration(minutes: 10, seconds: 200));
      expect((s.workout!.currentSetIndex, s.workout!.sets[0].performed, s.segmentCue), (1, 300, 1));
      expect(s.workout!.segmentSecondsRemaining, 60);
    });

    test('pausing after time in the background first applies the expired segments', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);
      await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
      await send(bloc, const SegmentStarted());

      // No ticks for 370 s (warm-up 300 + jog 60 + 10 s of the 2:00 walk), then pause.
      final s = await at(bloc, const Duration(seconds: 370), const SegmentPaused());
      final ws = s.workout!;
      expect(ws.sets.take(2).map((x) => x.performed), [300, 60]);
      expect((ws.currentSetIndex, ws.currentSet!.pace), (2, 'walk'));
      expect((ws.isSegmentPaused, ws.segmentSecondsRemaining, ws.segmentSecondsElapsed), (true, 110, 10));
      expect(s.segmentCue, 1);
    });

    test('a paused distance segment freezes its elapsed clock', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);
      await send(bloc, const WorkoutStarted(week: 12, day: 2, column: 1));
      await send(bloc, const StepSelected(1));
      await send(bloc, const SegmentStarted());
      await at(bloc, const Duration(minutes: 10), const SegmentPaused());
      var s = await at(bloc, const Duration(minutes: 25));
      expect(s.workout!.segmentSecondsElapsed, 600);
      s = await at(bloc, const Duration(minutes: 25), const SegmentResumed());
      s = await at(bloc, const Duration(minutes: 26));
      expect(s.workout!.segmentSecondsElapsed, 660);
    });

    test('a paused snapshot restores paused; Done while paused starts the next segment', () async {
      final first = newBloc();
      await send(first, const WorkoutStarted(week: 1, day: 0, column: 1));
      await send(first, const SegmentStarted());
      await at(first, const Duration(seconds: 30), const SegmentPaused());
      final snapshot = {'planId': c25k, 'workout': first.state.workout!.toJson(), 'slotId': null};
      await first.close();

      now = t0.add(const Duration(hours: 1));
      final bloc = newBloc();
      addTearDown(bloc.close);
      var s = await send(bloc, WorkoutRestored(snapshot));
      expect(s.status, WorkoutBlocStatus.active);
      expect((s.workout!.currentSetIndex, s.workout!.isSegmentPaused, s.workout!.segmentSecondsRemaining), (0, true, 270));

      s = await send(bloc, StepCompleted(performed: s.workout!.segmentSecondsElapsed));
      final ws = s.workout!;
      expect(ws.sets[0].performed, 30);
      expect((ws.currentSetIndex, ws.isSegmentPaused, ws.segmentStartedAt), (1, false, now));
      s = await at(bloc, const Duration(hours: 1, seconds: 60));
      expect(s.workout!.currentSetIndex, 2, reason: 'the clock runs again after Done');
    });

    group('UI', () {
      setUpAll(() {
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (call) async => false);
        for (final api in ['toggle', 'isEnabled']) {
          messenger.setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$api',
            (_) async => const StandardMessageCodec().encodeMessage(<Object?>[false]),
          );
        }
      });

      testWidgets('PAUSE freezes the countdown on screen; RESUME continues', (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        final bloc = newBloc();
        await tester.pumpWidget(MaterialApp(
          theme: buildLightTheme(),
          home: BlocProvider.value(
            value: bloc,
            child: WorkoutSessionScreen(settings: settings, plan: planFor(c25k)),
          ),
        ));
        bloc.add(const WorkoutStarted(week: 1, day: 0, column: 1));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('run-start')));
        await tester.pump();
        expect(find.byKey(const ValueKey('run-pause')), findsOneWidget);
        expect(find.byKey(const ValueKey('run-end-early')), findsOneWidget);

        now = t0.add(const Duration(seconds: 60));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.text('4:00'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('run-pause')));
        await tester.pump();
        expect(find.byKey(const ValueKey('run-paused')), findsOneWidget);
        expect(find.byKey(const ValueKey('run-resume')), findsOneWidget);

        now = t0.add(const Duration(minutes: 5));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.text('4:00'), findsOneWidget);
        expect(find.text('Segment 1 of 18'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('run-resume')));
        await tester.pump();
        expect(find.byKey(const ValueKey('run-paused')), findsNothing);
        now = t0.add(const Duration(minutes: 5, seconds: 30));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.text('3:30'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        unawaited(bloc.close());
        await tester.pump();
      });
    });
  });
}
