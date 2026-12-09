import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';

import 'helpers.dart';

/// Progression, scheduling and plan activation against an in-memory DB, for
/// a plan with columns + tests (pushups, pullups) and one without (test plan).
void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late RescheduleEngine schedule;
  late ProgressionService progression;
  late PlanActivationService activation;

  setUpAll(() async {
    mockNotificationsChannel();
    planFor = lookupWith(await loadPlanRepo(), [columnlessTestPlan()]);
  });

  setUp(() async {
    db = memoryDb();
    schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
    activation = PlanActivationService(db, planFor, schedule);
    await seedUser(db);
  });

  tearDown(() => db.close());

  Future<PlanState> active() async => (await db.getActivePlanState())!;

  Future<List<ScheduledSlot>> pendingOf(String planId) async =>
      (await db.getPendingSlots()).where((s) => s.planId == planId).toList();

  /// Drives the active plan to the end: workouts complete, tests pass with
  /// [testResult]/[finalResult]. Returns the number of workouts done.
  Future<int> runToEnd({int testResult = 999, int? finalResult}) async {
    var workouts = 0;
    for (var guard = 0; guard < 100; guard++) {
      // Single-plan scenario: the one row is either active or completed.
      final state = (await db.getAllPlanStates()).single;
      if (state.status == 'completed') return workouts;
      final pending = state.pendingTest;
      if (pending == 'final') {
        expect(await progression.recordFinalTest(result: finalResult!), isTrue);
      } else if (pending != null) {
        await progression.recordExhaustionTest(testId: pending, result: testResult);
      } else {
        await progression.onWorkoutCompleted(
            week: state.currentWeek!, day: state.currentDay!, column: state.currentColumn ?? 1);
        workouts++;
      }
    }
    fail('plan did not complete');
  }

  group('plan with columns', () {
    test('pushups: week gate → exhaustion test → column from the pushups table', () async {
      await activation.startPlan('pushups_100', week: 1, column: 2, initialTestResult: 8);
      for (var i = 0; i < 6; i++) {
        final s = await active();
        await progression.onWorkoutCompleted(week: s.currentWeek!, day: s.currentDay!, column: s.currentColumn!);
      }
      var s = await active();
      expect((s.currentWeek, s.currentDay, s.pendingTest), (3, 0, 'ET1'));
      expect((await pendingOf('pushups_100')).first.kind, 'exhaustion');

      await progression.recordExhaustionTest(testId: 'ET1', result: 21);
      s = await active();
      expect((s.currentWeek, s.currentColumn, s.pendingTest), (3, 2, null));
      final tests = await db.getAllTests();
      expect(tests.map((t) => (t.planId, t.kind)), [('pushups_100', 'initial'), ('pushups_100', 'exhaustion')]);
    });

    test('repeatWorkout keeps the same day and pushes the week gate behind it', () async {
      await activation.startPlan('pushups_100', week: 1, column: 2, initialTestResult: 8);
      // Reach Week 2 · Day 3 — completing it normally would queue ET1.
      for (var day = 0; day < 3; day++) {
        await progression.onWorkoutCompleted(week: 1, day: day, column: 2);
      }
      for (var day = 0; day < 2; day++) {
        await progression.onWorkoutCompleted(week: 2, day: day, column: 2);
      }
      await progression.repeatWorkout(week: 2, day: 2);

      final s = await active();
      expect((s.currentWeek, s.currentDay, s.pendingTest), (2, 2, null));
      final slots = await pendingOf('pushups_100');
      expect((slots.first.kind, slots.first.week, slots.first.day), ('workout', 2, 2));
      expect(slots[1].kind, 'exhaustion', reason: 'the gate waits until after the repeated workout');
    });

    test('repeatWorkout abandons resumable work for that day', () async {
      await activation.startPlan('pushups_100', week: 1, column: 2, initialTestResult: 8);
      final slotId = await db.insertSlot(ScheduledSlotsCompanion(
        planId: const Value('pushups_100'),
        dueAt: Value(DateTime.now()),
        week: const Value(1),
        day: const Value(0),
        kind: const Value('workout'),
        status: const Value('pending'),
      ));
      final workoutId = await db.insertWorkout(WorkoutsCompanion(
        scheduledSlotId: Value(slotId),
        planId: const Value('pushups_100'),
        week: const Value(1),
        day: const Value(0),
        column: const Value(2),
        status: const Value('incomplete'),
      ));
      expect(await db.getIncompleteWorkouts(planId: 'pushups_100'), hasLength(1));

      await progression.repeatWorkout(week: 1, day: 0);
      expect(await db.getIncompleteWorkouts(planId: 'pushups_100'), isEmpty);
      expect((await db.getWorkout(workoutId))!.status, 'abandoned');
      final slots = await pendingOf('pushups_100');
      expect((slots.first.week, slots.first.day, slots.first.resumeWorkoutId), (1, 0, null));
    });

    test('repeatLastWorkout brings the last completed workout back from history', () async {
      await activation.startPlan('pushups_100', week: 1, column: 2, initialTestResult: 8);
      final slotId = await db.insertSlot(ScheduledSlotsCompanion(
        planId: const Value('pushups_100'),
        dueAt: Value(DateTime.now().subtract(const Duration(days: 2))),
        week: const Value(1),
        day: const Value(0),
        kind: const Value('workout'),
        status: const Value('done'),
      ));
      await db.insertWorkout(WorkoutsCompanion(
        scheduledSlotId: Value(slotId),
        planId: const Value('pushups_100'),
        week: const Value(1),
        day: const Value(0),
        column: const Value(2),
        status: const Value('completed'),
        startedAt: Value(DateTime.now().subtract(const Duration(days: 2, hours: 1))),
        finishedAt: Value(DateTime.now().subtract(const Duration(days: 2))),
      ));
      await progression.onWorkoutCompleted(week: 1, day: 0, column: 2);

      final repeated = await progression.repeatLastWorkout();
      expect((repeated!.week, repeated.day), (1, 0));
      final s = await active();
      expect((s.currentWeek, s.currentDay, s.pendingTest), (1, 0, null));
      final slots = await pendingOf('pushups_100');
      expect((slots.first.kind, slots.first.week, slots.first.day), ('workout', 1, 0));
    });

    test('repeatLastWorkout on a pending gate re-queues the workout before the test', () async {
      await activation.startPlan('pushups_100', week: 1, column: 2, initialTestResult: 8);
      for (var day = 0; day < 3; day++) {
        await progression.onWorkoutCompleted(week: 1, day: day, column: 2);
      }
      for (var day = 0; day < 2; day++) {
        await progression.onWorkoutCompleted(week: 2, day: day, column: 2);
      }
      final slotId = await db.insertSlot(ScheduledSlotsCompanion(
        planId: const Value('pushups_100'),
        dueAt: Value(DateTime.now().subtract(const Duration(days: 2))),
        week: const Value(2),
        day: const Value(2),
        kind: const Value('workout'),
        status: const Value('done'),
      ));
      await db.insertWorkout(WorkoutsCompanion(
        scheduledSlotId: Value(slotId),
        planId: const Value('pushups_100'),
        week: const Value(2),
        day: const Value(2),
        column: const Value(2),
        status: const Value('completed'),
        startedAt: Value(DateTime.now().subtract(const Duration(days: 2, hours: 1))),
        finishedAt: Value(DateTime.now().subtract(const Duration(days: 2))),
      ));
      await progression.onWorkoutCompleted(week: 2, day: 2, column: 2);
      expect((await active()).pendingTest, isNotNull);

      final repeated = await progression.repeatLastWorkout();
      expect((repeated!.week, repeated.day), (2, 2));
      final s = await active();
      expect((s.currentWeek, s.currentDay, s.pendingTest), (2, 2, null));
      final slots = await pendingOf('pushups_100');
      expect((slots.first.kind, slots.first.week, slots.first.day), ('workout', 2, 2));
      expect(slots[1].kind, 'exhaustion');
    });

    test('pullups: runs through columns and tests to completed', () async {
      await activation.startPlan('pullups_50', week: 1, column: 1, initialTestResult: 1);
      expect((await pendingOf('pullups_50')).first.kind, 'workout');

      final workouts = await runToEnd(testResult: 40, finalResult: 50);
      expect(workouts, 18);
      final s = (await db.getPlanState('pullups_50'))!;
      expect(s.status, 'completed');
      expect(s.completedAt, isNotNull);
      expect(await db.getPendingSlots(), isEmpty);
      final kinds = (await db.getAllTests()).map((t) => t.kind).toList();
      expect(kinds, ['initial', 'exhaustion', 'exhaustion', 'exhaustion', 'final']);
    });

    test('pullups: final test below 50 does not complete; per-plan goal lookups', () async {
      await activation.startPlan('pullups_50', week: 6, column: 3);
      for (var d = 0; d < 3; d++) {
        await progression.onWorkoutCompleted(week: 6, day: d, column: 3);
      }
      final s = await active();
      expect((s.currentWeek, s.pendingTest), (7, 'final'));
      expect((await pendingOf('pullups_50')).first.kind, 'final_test');
      expect(await progression.recordFinalTest(result: 49), isFalse);
      expect((await active()).status, 'active');
      expect(progression.finalTestPassed('pullups_50', 50), isTrue);
      expect(progression.finalTestPassed('pushups_100', 50), isFalse);
      expect(progression.exhaustionTestData('pullups_50', 'ET1')?['afterWeek'], 2);
    });
  });

  group('plan without columns', () {
    test('schedules workouts only and completes after the last day', () async {
      await activation.startPlan('columnless_test', week: 1);
      final s = await active();
      expect((s.planId, s.currentWeek, s.currentDay, s.currentColumn), ('columnless_test', 1, 0, null));
      final slots = await pendingOf('columnless_test');
      expect(slots.map((x) => (x.kind, x.week, x.day)), [('workout', 1, 0), ('workout', 1, 1), ('workout', 2, 0)]);

      final r1 = await progression.onWorkoutCompleted(week: 1, day: 0, column: 1);
      expect(r1.action, 'next_day');
      final r2 = await progression.onWorkoutCompleted(week: 1, day: 1, column: 1);
      expect(r2.action, 'next_week');
      final r3 = await progression.onWorkoutCompleted(week: 2, day: 0, column: 1);
      expect(r3.action, 'completed');

      final done = (await db.getPlanState('columnless_test'))!;
      expect((done.status, done.pendingTest), ('completed', null));
      expect(done.completedAt, isNotNull);
      expect(await db.getPendingSlots(), isEmpty);
    });

    test('column override is a no-op', () async {
      await activation.startPlan('columnless_test', week: 1);
      await progression.overrideColumn(2);
      expect((await active()).currentColumn, isNull);
    });
  });

  group('one active plan with pause / resume', () {
    test('switching pauses the old plan and skips its pending slots; resume restores it', () async {
      await activation.startPlan('pushups_100', week: 1, column: 3, initialTestResult: 15);
      await progression.onWorkoutCompleted(week: 1, day: 0, column: 3);
      await progression.onWorkoutCompleted(week: 1, day: 1, column: 3);
      expect(await pendingOf('pushups_100'), isNotEmpty);

      await activation.startPlan('pullups_50', week: 1, column: 2, initialTestResult: 4);

      final paused = (await db.getPlanState('pushups_100'))!;
      expect((paused.status, paused.currentWeek, paused.currentDay, paused.currentColumn), ('paused', 1, 2, 3));
      expect(paused.pausedAt, isNotNull);
      expect(await pendingOf('pushups_100'), isEmpty);
      final skipped = (await db.getSlotHistory()).where((s) => s.planId == 'pushups_100' && s.status == 'skipped');
      expect(skipped, isNotEmpty);
      expect((await active()).planId, 'pullups_50');
      expect((await db.getPendingSlots()).every((s) => s.planId == 'pullups_50'), isTrue);

      expect(PlanActivationService.entryFor(paused), PlanEntry.resumable);
      expect(PlanActivationService.positionLabel(paused), 'Week 1 Day 3');
      expect(PlanActivationService.entryFor(await db.getPlanState('pullups_50')), PlanEntry.active);
      expect(PlanActivationService.entryFor(null), PlanEntry.start);

      await activation.resumePlan('pushups_100');

      final resumed = await active();
      expect(
          (resumed.planId, resumed.currentWeek, resumed.currentDay, resumed.currentColumn), ('pushups_100', 1, 2, 3));
      expect((await db.getPlanState('pullups_50'))!.status, 'paused');
      final next = (await db.getPendingSlots()).first;
      expect((next.planId, next.kind, next.week, next.day), ('pushups_100', 'workout', 1, 2));
      expect((await db.getPendingSlots()).every((s) => s.planId == 'pushups_100'), isTrue);
    });

    test('restart resets the position and abandons incomplete workouts', () async {
      await activation.startPlan('pushups_100', week: 3, column: 2);
      final slot = (await db.getPendingSlots()).first;
      await db.updateSlotStatus(slot.id, 'rescheduled'); // as onWorkoutIncomplete does
      await db.insertWorkout(WorkoutsCompanion(
        scheduledSlotId: Value(slot.id),
        planId: const Value('pushups_100'),
        week: const Value(3),
        day: const Value(0),
        column: const Value(2),
        status: const Value('incomplete'),
      ));
      await activation.startPlan('pushups_100', week: 1, column: 1);
      final s = await active();
      expect((s.currentWeek, s.currentDay, s.currentColumn), (1, 0, 1));
      expect(await db.getIncompleteWorkouts(planId: 'pushups_100'), isEmpty);
      expect((await db.getPendingSlots()).first.resumeWorkoutId, isNull);
    });

    test('resume without a stored position is rejected', () async {
      expect(() => activation.resumePlan('pullups_50'), throwsStateError);
    });
  });
}
