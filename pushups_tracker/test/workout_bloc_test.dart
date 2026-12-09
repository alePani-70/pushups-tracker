import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/domain/models/workout_state.dart';
import 'package:pushups_tracker/presentation/workout_session/bloc/workout_bloc.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';
import 'package:pushups_tracker/services/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

/// Phase 3: the session bloc runs on PlanSteps. Strength keeps the
/// rep → set → rest flow; segments advance by StepCompleted / StepSelected.
void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late ProgressionService progression;
  late PlanActivationService activation;
  late AppSettings settings;

  setUpAll(() async {
    mockNotificationsChannel();
    planFor = lookupWith(await loadPlanRepo(), [columnlessTestPlan()]);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'settings.restEndAlert': false});
    settings = AppSettings();
    await settings.load();
    db = memoryDb();
    final schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
    activation = PlanActivationService(db, planFor, schedule);
    await seedUser(db);
  });

  tearDown(() => db.close());

  WorkoutBloc blocFor(String planId) =>
      WorkoutBloc(db, planFor(planId), progression, SessionStore(), NotificationService(), settings);

  Future<WorkoutBlocState> send(WorkoutBloc bloc, WorkoutEvent event) async {
    bloc.add(event);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    return bloc.state;
  }

  test('strength: starts from the v2 plan and keeps the rep/rest flow', () async {
    await activation.startPlan('pushups_100', week: 1, column: 3);
    final bloc = blocFor('pushups_100');
    addTearDown(bloc.close);

    var s = await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 3));
    expect(s.status, WorkoutBlocStatus.active);
    final ws = s.workout!;
    expect(ws.sets.map((x) => x.prescribed), [10, 12, 7, 7, 9]);
    expect(ws.sets.last.isPlus, isTrue);
    expect(ws.sets.every((x) => x.isReps && x.pace == null), isTrue);
    expect(ws.restDurationSeconds, 60);

    for (var i = 0; i < 10; i++) {
      s = await send(bloc, const RepAdded());
    }
    expect(s.workout!.currentSet!.performed, 10);
    s = await send(bloc, const SetCompleted());
    expect(s.status, WorkoutBlocStatus.resting);
    expect(s.workout!.restEndsAt, isNotNull);

    s = await send(bloc, const RestSkipped());
    expect((s.status, s.workout!.currentSetIndex), (WorkoutBlocStatus.active, 1));

    // Step-by-index path does not break strength: jump to the plus set.
    s = await send(bloc, const StepSelected(4));
    expect((s.status, s.workout!.currentSetIndex), (WorkoutBlocStatus.active, 4));
    s = await send(bloc, const StepCompleted(performed: 15));
    expect(s.status, WorkoutBlocStatus.complete);
    expect(s.workout!.sets[4].performed, 15);

    s = await send(bloc, const StepSelected(99)); // out of range / not active: ignored
    expect(s.status, WorkoutBlocStatus.complete);
  });

  test('segments: no reps, no rest, advance by StepCompleted and StepSelected; saved with unit/pace/planId', () async {
    await activation.startPlan('columnless_test', week: 1);
    final bloc = blocFor('columnless_test');
    addTearDown(bloc.close);

    var s = await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
    final steps = s.workout!.steps;
    expect(steps.map((x) => (x.unit, x.prescribed, x.pace)),
        [('seconds', 60, 'jog'), ('seconds', 90, 'walk'), ('seconds', 60, 'jog'), ('seconds', 90, 'walk')]);
    expect(steps.first.label, '1:00 jog');

    s = await send(bloc, const RepAdded()); // rep events are ignored on segments
    expect(s.workout!.currentStep!.performed, isNull);

    s = await send(bloc, const StepCompleted());
    expect((s.status, s.workout!.currentSetIndex), (WorkoutBlocStatus.active, 1));
    expect(s.workout!.sets[0].performed, 60);
    expect(s.workout!.restEndsAt, isNull);

    s = await send(bloc, const SetCompleted()); // legacy event routes to the segment path
    expect((s.status, s.workout!.currentSetIndex), (WorkoutBlocStatus.active, 2));

    s = await send(bloc, const StepSelected(3));
    s = await send(bloc, const StepCompleted(performed: 80));
    expect(s.status, WorkoutBlocStatus.complete);

    bloc.add(const WorkoutSaved());
    s = await bloc.stream.firstWhere((x) => x.status == WorkoutBlocStatus.saved);
    final workout = (await db.select(db.workouts).get()).single;
    expect((workout.planId, workout.status), ('columnless_test', 'completed'));
    final rows = await db.getStepsForWorkout(workout.id);
    expect(rows.map((r) => (r.unit, r.pace, r.performed)),
        [('seconds', 'jog', 60), ('seconds', 'walk', 90), ('seconds', 'jog', null), ('seconds', 'walk', 80)]);
    final state = (await db.getActivePlanState())!;
    expect((state.currentWeek, state.currentDay), (1, 1));
  });

  test('ad-hoc strength save tags slot and workout with the plan id', () async {
    await activation.startPlan('pullups_50', week: 1, column: 2);
    final bloc = blocFor('pullups_50');
    addTearDown(bloc.close);

    await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 2));
    await send(bloc, const StepCompleted(performed: 2));
    bloc.add(const WorkoutSaved());
    await bloc.stream.firstWhere((x) => x.status == WorkoutBlocStatus.saved);

    final workout = (await db.select(db.workouts).get()).single;
    expect((workout.planId, workout.status), ('pullups_50', 'incomplete'));
    final slot = await db.getSlot(workout.scheduledSlotId);
    expect(slot!.planId, 'pullups_50');
    expect((await db.getStepsForWorkout(workout.id)).map((r) => r.unit).toSet(), {'reps'});
  });

  test('repeat: saving a completed workout keeps the same day as the next slot', () async {
    await activation.startPlan('pullups_50', week: 1, column: 2);
    final bloc = blocFor('pullups_50');
    addTearDown(bloc.close);

    var s = await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 2));
    final total = s.workout!.totalSets;
    for (var i = 0; i < total; i++) {
      s = await send(bloc, const StepCompleted(performed: 3));
      if (s.status == WorkoutBlocStatus.resting) s = await send(bloc, const RestSkipped());
    }
    expect(s.status, WorkoutBlocStatus.complete);

    bloc.add(const WorkoutSaved(repeat: true));
    s = await bloc.stream.firstWhere((x) => x.status == WorkoutBlocStatus.saved);

    final state = (await db.getActivePlanState())!;
    expect((state.currentWeek, state.currentDay, state.pendingTest), (1, 0, null));
    expect(s.message, contains('will repeat'));
    final pending = (await db.getPendingSlots()).where((x) => x.planId == 'pullups_50').first;
    expect((pending.kind, pending.week, pending.day, pending.resumeWorkoutId),
        ('workout', 1, 0, null), reason: 'the same day comes back, no advance');
    expect((await db.select(db.workouts).get()).single.status, 'completed');
  });

  test('repeat from an incomplete session abandons it and schedules a fresh workout', () async {
    await activation.startPlan('pullups_50', week: 1, column: 2);
    final bloc = blocFor('pullups_50');
    addTearDown(bloc.close);

    await send(bloc, const WorkoutStarted(week: 1, day: 0, column: 2));
    await send(bloc, const StepCompleted(performed: 2)); // one set done, resting
    bloc.add(const WorkoutSaved(repeat: true));
    final s = await bloc.stream.firstWhere((x) => x.status == WorkoutBlocStatus.saved);

    expect(s.message, contains('start fresh'));
    final workout = (await db.select(db.workouts).get()).single;
    expect(workout.status, 'abandoned', reason: 'partial attempt stays in history but is not resumable');
    final pending = (await db.getPendingSlots()).where((x) => x.planId == 'pullups_50').first;
    expect((pending.kind, pending.week, pending.day, pending.resumeWorkoutId),
        ('workout', 1, 0, null), reason: 'fresh copy of the same day, not a resume slot');
  });

  test('snapshots from before multi-plan restore as rep steps', () {
    final old = SetState.fromJson(const {'index': 0, 'prescribed': 5, 'isPlus': false, 'performed': 3});
    expect((old.unit, old.pace, old.isReps), ('reps', null, true));
    final seg = SetState.fromJson(
        const SetState(index: 1, prescribed: 400, isPlus: false, unit: 'meters', pace: 'run').toJson());
    expect((seg.isDistance, seg.label), (true, '400 m run'));
  });
}
