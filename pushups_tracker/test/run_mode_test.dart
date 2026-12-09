import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/domain/models/plan_day.dart';
import 'package:pushups_tracker/domain/models/workout_state.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/presentation/workout_session/bloc/workout_bloc.dart';
import 'package:pushups_tracker/presentation/workout_session/run_session_view.dart';
import 'package:pushups_tracker/presentation/workout_session/workout_session_screen.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';
import 'package:pushups_tracker/services/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

const c25k = 'couch_to_5k';

/// Phase 5: run execution mode (segments driven by the wall clock) and the
/// bundled Couch to 5K plan.
void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late ProgressionService progression;
  late PlanActivationService activation;
  late AppSettings settings;

  // Injected wall clock: tests move time explicitly.
  final t0 = DateTime(2026, 11, 26, 7);
  late DateTime now;
  DateTime clock() => now;

  setUpAll(() async {
    mockNotificationsChannel();
    planFor = lookupWith(await loadPlanRepo());
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'settings.restEndAlert': false,
      'settings.keepAwake': false,
      'settings.haptics': false,
      'settings.sound': false,
    });
    settings = AppSettings();
    await settings.load();
    db = memoryDb();
    final schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
    activation = PlanActivationService(db, planFor, schedule);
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

  Future<WorkoutBlocState> at(WorkoutBloc bloc, Duration sinceT0) {
    now = t0.add(sinceT0);
    return send(bloc, const SegmentTicked());
  }

  group('Couch to 5K plan content', () {
    test('loads from the manifest and validates as a column-less, test-less interval plan', () async {
      final repo = await loadPlanRepo();
      expect(repo.planIds, containsAll(['pushups_100', 'pullups_50', c25k]));
      final plan = repo.plan(c25k);
      expect((plan.kind, plan.version, plan.name), (PlanKind.runIntervals, 2, 'Couch to 5K'));
      expect(plan.initialTest, isNull);
      expect(plan.exhaustionTests, isEmpty);
      expect(plan.finalTest, isNull);
      expect(plan.hasColumns, isFalse);
      expect(plan.weekNumbers, List.generate(12, (i) => i + 1));
      expect(plan.totalWorkoutDays, 36);
      expect(plan.description, isNotEmpty);

      for (final w in plan.weekNumbers) {
        for (var d = 0; d < plan.daysInWeek(w); d++) {
          final day = plan.planFor(week: w, day: d)!;
          expect(day.isRunDay, isTrue, reason: 'W$w D$d');
          expect(day.column, isNull);
          // Every session is framed by a 5-minute warm-up and cool-down walk.
          for (final s in [day.segments.first, day.segments.last]) {
            expect((s.durationSec, s.pace), (300, 'walk'), reason: 'W$w D$d');
          }
        }
      }

      // Weeks 1-2: 1 min jog / 2 min walk ×8.
      final w1 = plan.planFor(week: 1, day: 0)!;
      final core = w1.segments.sublist(1, w1.segments.length - 1);
      expect(core.length, 16);
      expect(core.map((s) => s.label).toSet(), {'1:00 jog', '2:00 walk'});
      expect(w1.notes, isNotEmpty);

      // Week 12: distance days, ending with the 5K.
      final w12 = [for (var d = 0; d < 3; d++) plan.planFor(week: 12, day: d)!];
      expect(w12.map((d) => d.segments[1].distanceM), [4000, 4500, 5000]);
      expect(w12.last.segments[1].label, '5 km jog');
      expect(w12.every((d) => d.segments[1].isDistance && d.segments[1].notes != null), isTrue);
    });

    test('starts at week 1 day 0 and finishing the last day marks the plan completed', () async {
      await seedUser(db);
      await activation.startPlan(c25k, week: 1);
      var s = (await db.getPlanState(c25k))!;
      expect((s.status, s.currentWeek, s.currentDay, s.currentColumn), ('active', 1, 0, null));

      await progression.onWorkoutCompleted(week: 1, day: 2, column: 1);
      s = (await db.getPlanState(c25k))!;
      expect((s.currentWeek, s.currentDay), (2, 0));

      await progression.onWorkoutCompleted(week: 12, day: 2, column: 1);
      s = (await db.getPlanState(c25k))!;
      expect(s.status, 'completed');
      expect(s.completedAt, isNotNull);
    });
  });

  group('run mode bloc', () {
    test('timed segments auto-advance on the wall clock; next segment starts at the previous end', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);

      var s = await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
      expect(s.workout!.isRunSession, isTrue);
      expect(s.workout!.isSegmentRunning, isFalse, reason: 'waits for Start');

      s = await at(bloc, Duration.zero); // a tick before Start does nothing
      expect(s.workout!.currentSetIndex, 0);

      s = await send(bloc, const SegmentStarted());
      expect(s.workout!.segmentStartedAt, t0);
      expect(s.workout!.segmentEndsAt, t0.add(const Duration(seconds: 300)));
      expect(s.workout!.segmentSecondsRemaining, 300);

      s = await at(bloc, const Duration(seconds: 299, milliseconds: 500));
      expect((s.workout!.currentSetIndex, s.workout!.segmentSecondsRemaining, s.segmentCue), (0, 1, 0));

      s = await at(bloc, const Duration(seconds: 300));
      final ws = s.workout!;
      expect(ws.currentSetIndex, 1);
      expect(ws.sets[0].performed, 300);
      expect((ws.currentSet!.pace, ws.segmentStartedAt), ('jog', t0.add(const Duration(seconds: 300))));
      expect(ws.segmentSecondsRemaining, 60);
      expect(s.segmentCue, 1);

      // Repeated ticks at the same instant neither advance nor re-cue.
      s = await at(bloc, const Duration(seconds: 300));
      s = await at(bloc, const Duration(seconds: 301));
      expect((s.workout!.currentSetIndex, s.segmentCue), (1, 1));
      expect(s.workout!.segmentSecondsRemaining, 59);
    });

    test('distance segment never auto-advances; it needs Done', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);

      await send(bloc, const WorkoutStarted(week: 12, day: 0, column: 1));
      await send(bloc, const SegmentStarted());
      var s = await at(bloc, const Duration(seconds: 300));
      expect((s.workout!.currentSetIndex, s.workout!.currentSet!.isDistance, s.segmentCue), (1, true, 1));
      expect(s.workout!.segmentEndsAt, isNull);

      s = await at(bloc, const Duration(hours: 3));
      expect((s.workout!.currentSetIndex, s.segmentCue), (1, 1));
      expect(s.workout!.segmentSecondsElapsed, 3 * 3600 - 300);
      expect(s.workout!.sets[1].performed, isNull);

      s = await send(bloc, const StepCompleted());
      final ws = s.workout!;
      expect(ws.sets[1].performed, 4000);
      expect(ws.currentSetIndex, 2);
      // The cool-down starts right away at "now" (manual Done is not an auto-advance cue).
      expect((ws.segmentStartedAt, ws.segmentSecondsRemaining, s.segmentCue), (now, 300, 1));
    });

    test('backgrounded session catches up on resume: missed segments complete with one cue', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);

      await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
      await send(bloc, const SegmentStarted());

      // No ticks for 300 + 60 + 120 + 25 s (screen off), then the app resumes.
      final s = await at(bloc, const Duration(seconds: 505));
      final ws = s.workout!;
      expect(ws.currentSetIndex, 3);
      expect(ws.sets.take(3).map((x) => x.performed), [300, 60, 120]);
      expect(ws.segmentStartedAt, t0.add(const Duration(seconds: 480)));
      expect((ws.segmentSecondsElapsed, ws.segmentSecondsRemaining), (25, 35));
      expect(s.segmentCue, 1);
    });

    test('session restored from a snapshot derives its position from the wall clock', () async {
      final first = newBloc();
      await send(first, const WorkoutStarted(week: 1, day: 0, column: 1));
      await send(first, const SegmentStarted());
      final snapshot = {'planId': c25k, 'workout': first.state.workout!.toJson(), 'slotId': null};
      await first.close(); // app killed

      now = t0.add(const Duration(seconds: 400)); // 300 warm-up + 60 jog + 40 s into the walk
      final second = newBloc();
      addTearDown(second.close);
      final s = await send(second, WorkoutRestored(snapshot));
      expect(s.status, WorkoutBlocStatus.active);
      final ws = s.workout!;
      expect((ws.currentSetIndex, ws.currentSet!.pace), (2, 'walk'));
      expect((ws.segmentSecondsElapsed, ws.segmentSecondsRemaining), (40, 80));
      expect(ws.isSegmentRunning, isTrue);

      // Restoring long after the last segment ended completes the session.
      now = t0.add(const Duration(hours: 2));
      final third = newBloc();
      addTearDown(third.close);
      final done = await send(third, WorkoutRestored(snapshot));
      expect(done.status, WorkoutBlocStatus.complete);
      expect(done.workout!.sets.every((x) => x.performed == x.prescribed), isTrue);
    });

    test('a full run session saves the workout with planId couch_to_5k and time/distance metrics', () async {
      await seedUser(db);
      await activation.startPlan(c25k, week: 12, day: 2);
      final bloc = newBloc();
      addTearDown(bloc.close);

      await send(bloc, const WorkoutStarted(week: 12, day: 2, column: 1));
      await send(bloc, const SegmentStarted());
      await at(bloc, const Duration(seconds: 300)); // warm-up → 5 km
      now = t0.add(const Duration(minutes: 37));
      await send(bloc, const StepCompleted()); // 5 km done → cool-down
      final s = await at(bloc, const Duration(minutes: 42));
      expect(s.status, WorkoutBlocStatus.complete);
      expect((s.workout!.totalSegmentSeconds, s.workout!.totalSegmentMeters), (600, 5000));
      // The distance segment's real duration is recorded next to its meters.
      expect(s.workout!.sets[1].elapsedSec, 37 * 60 - 5 * 60);

      bloc.add(const WorkoutSaved());
      final saved = await bloc.stream.firstWhere((x) => x.status == WorkoutBlocStatus.saved);
      expect(saved.message, isNotNull);

      final workout = (await db.select(db.workouts).get()).single;
      expect((workout.planId, workout.status, workout.week, workout.day), (c25k, 'completed', 12, 2));
      expect(workout.startedAt, t0);
      expect(workout.finishedAt!.difference(workout.startedAt!), const Duration(minutes: 42));
      final slot = await db.getSlot(workout.scheduledSlotId);
      expect(slot!.planId, c25k);

      final rows = await db.getStepsForWorkout(workout.id);
      expect(rows.map((r) => (r.unit, r.pace, r.prescribed, r.performed)), [
        ('seconds', 'walk', 300, 300),
        ('meters', 'jog', 5000, 5000),
        ('seconds', 'walk', 300, 300),
      ]);
      // Timed segments store their own seconds; the distance one its elapsed.
      expect(rows[1].elapsedSec, 37 * 60 - 5 * 60);
      final totals = await db.getRunTotals(planId: c25k);
      expect(totals.timedSeconds, 600);
      expect(totals.totalSeconds, 600 + rows[1].elapsedSec!); // total time includes the 5 km
      expect((await db.getPlanState(c25k))!.status, 'completed');
    });

    test('ending a timed segment early records the time spent; StepSelected stops the clock', () async {
      final bloc = newBloc();
      addTearDown(bloc.close);
      await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
      await send(bloc, const SegmentStarted());
      var s = await at(bloc, const Duration(seconds: 120));
      s = await send(bloc, StepCompleted(performed: s.workout!.segmentSecondsElapsed));
      expect(s.workout!.sets[0].performed, 120);
      expect((s.workout!.currentSetIndex, s.workout!.segmentStartedAt), (1, now));

      s = await send(bloc, const StepSelected(5));
      expect((s.workout!.currentSetIndex, s.workout!.isSegmentRunning), (5, false));
      s = await at(bloc, const Duration(hours: 1));
      expect(s.workout!.currentSetIndex, 5, reason: 'not running → no auto-advance');
    });
  });

  group('run mode UI', () {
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

    /// A phone-sized viewport (the default 800×600 test surface is landscape).
    void phoneView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    Future<(WorkoutBloc, List<SegmentCue>)> pumpSession(WidgetTester tester, {required int week, required int day}) async {
      phoneView(tester);
      final cues = <SegmentCue>[];
      final bloc = newBloc();
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: BlocProvider.value(
          value: bloc,
          child: WorkoutSessionScreen(settings: settings, plan: planFor(c25k), onCue: cues.add),
        ),
      ));
      bloc.add(WorkoutStarted(week: week, day: day, column: 1));
      await tester.pump();
      await tester.pump();
      return (bloc, cues);
    }

    Future<void> finish(WidgetTester tester, WorkoutBloc bloc) async {
      await tester.pumpWidget(const SizedBox());
      unawaited(bloc.close());
      await tester.pump();
    }

    testWidgets('overview with notes → Start → countdown, auto-advance with a single cue', (tester) async {
      final (bloc, cues) = await pumpSession(tester, week: 1, day: 0);

      expect(find.byKey(const ValueKey('run-overview')), findsOneWidget);
      expect(find.textContaining('conversation'), findsOneWidget); // day note shown up front
      expect(find.text('Warm-up: brisk walk.'), findsOneWidget); // per-segment note
      expect(find.text('TAP FOR REP'), findsNothing);
      expect(find.text('Segment 1 of 18'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('run-start')));
      await tester.pump();
      expect(find.text('WALK'), findsOneWidget);
      expect(find.text('5:00'), findsOneWidget);
      expect(find.text('Next: 1:00 jog'), findsOneWidget);

      now = t0.add(const Duration(seconds: 297));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('0:03'), findsOneWidget);
      expect(cues, [SegmentCue.countdown]);

      now = t0.add(const Duration(seconds: 300));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('JOG'), findsOneWidget);
      expect(find.text('1:00'), findsOneWidget);
      expect(find.text('Segment 2 of 18'), findsOneWidget);
      expect(cues.where((c) => c == SegmentCue.advance).length, 1);

      // More ticks / rebuilds at the same time: the cue does not repeat.
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(cues.where((c) => c == SegmentCue.advance).length, 1);

      await finish(tester, bloc);
    });

    testWidgets('distance segment shows target + elapsed and waits for DONE', (tester) async {
      final (bloc, cues) = await pumpSession(tester, week: 12, day: 2);

      bloc.add(const StepSelected(1));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('run-start')));
      await tester.pump();
      expect(find.text('5.00 km'), findsOneWidget);
      expect(find.text('Elapsed 0:00'), findsOneWidget);
      expect(find.text('5 km at an easy pace: your first 5K!'), findsOneWidget);
      expect(find.byKey(const ValueKey('run-end-early')), findsNothing);

      now = t0.add(const Duration(minutes: 40));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('Elapsed 40:00'), findsOneWidget);
      expect(find.text('Segment 2 of 3'), findsOneWidget);
      expect(cues, isEmpty);

      await tester.tap(find.byKey(const ValueKey('run-done')));
      await tester.pump();
      expect(find.text('Segment 3 of 3'), findsOneWidget);
      expect(find.text('5:00'), findsOneWidget);
      expect(bloc.state.workout!.sets[1].performed, 5000);

      await finish(tester, bloc);
    });

    testWidgets('strength sessions keep the rep counter UI', (tester) async {
      phoneView(tester);
      final bloc = WorkoutBloc(
          db, planFor('pushups_100'), progression, SessionStore(), NotificationService(), settings,
          clock: clock);
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: BlocProvider.value(value: bloc, child: WorkoutSessionScreen(settings: settings)),
      ));
      bloc.add(const WorkoutStarted(week: 1, day: 0, column: 1));
      await tester.pump();
      await tester.pump();
      expect(find.text('TAP FOR REP'), findsOneWidget);
      expect(find.text('Set 1 / 5'), findsOneWidget);
      expect(find.byKey(const ValueKey('run-segment-card')), findsNothing);
      expect(find.byKey(const ValueKey('run-start')), findsNothing);
      await finish(tester, bloc);
    });
  });

  test('SetState labels distances like the plan does', () {
    const s = SetState(index: 0, prescribed: 4500, isPlus: false, unit: 'meters', pace: 'jog');
    expect(s.label, '4.5 km jog');
    expect(RunSegmentStep.formatDistance(400), '400 m');
  });
}
