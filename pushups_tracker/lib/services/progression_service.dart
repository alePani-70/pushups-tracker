import 'dart:convert';

import '../data/database.dart';
import '../data/plan.dart';
import '../domain/routing/routing_engine.dart';
import 'reschedule_engine.dart';

/// Applies program progression rules to the persisted position of the active
/// plan and keeps the schedule in sync. This is the only place that mutates
/// `plan_states.currentWeek / currentDay / currentColumn / pendingTest`
/// during training (plan activation lives in `PlanActivationService`).
///
/// Plan content is resolved per call through [PlanLookup] from the plan id of
/// the active `plan_states` row, so the same service drives every plan.
class ProgressionService {
  final AppDatabase _db;
  final PlanLookup _planFor;
  final RescheduleEngine _schedule;

  ProgressionService(this._db, this._planFor, this._schedule);

  RoutingEngine _routingFor(String planId) => RoutingEngine(_planFor(planId));

  Future<PlanState> _activeState() async {
    final state = await _db.getActivePlanState();
    if (state == null) throw StateError('No active plan');
    return state;
  }

  Future<void> _writePosition(
    PlanState state, {
    Value<int?>? week,
    Value<int?>? day,
    Value<int?>? column,
    Value<String?>? pendingTest,
    Value<DateTime?>? completedAt,
  }) {
    // An explicit completedAt decides the status (null re-opens a completed plan).
    final status = completedAt == null ? state.status : (completedAt.value != null ? 'completed' : 'active');
    return _db.upsertPlanState(PlanStatesCompanion(
      planId: Value(state.planId),
      status: Value(status),
      currentWeek: week ?? const Value.absent(),
      currentDay: day ?? const Value.absent(),
      currentColumn: column ?? const Value.absent(),
      pendingTest: pendingTest ?? const Value.absent(),
      completedAt: completedAt ?? const Value.absent(),
    ));
  }

  // ------------------------------------------------------------ workouts

  /// Called after a workout is saved as completed. Advances the position and
  /// regenerates the schedule starting tomorrow.
  Future<RoutingResult> onWorkoutCompleted({
    required int week,
    required int day,
    required int column,
  }) async {
    final state = await _activeState();
    final plan = _planFor(state.planId);

    final route = RoutingEngine(plan).routeWorkoutCompletion(week, day, column);

    switch (route.action) {
      case 'next_day':
        await _writePosition(state, week: Value(week), day: Value(route.day!));
        break;
      case 'next_week':
        await _writePosition(state, week: Value(route.week!), day: const Value(0));
        break;
      case 'exhaustion_test':
        await _writePosition(state,
            week: Value(route.week!), day: const Value(0), pendingTest: Value(route.testId));
        break;
      case 'final_test':
        await _writePosition(state,
            week: Value(plan.lastWeek + 1), day: const Value(0), pendingTest: const Value('final'));
        break;
      case 'completed':
        await _writePosition(state,
            week: Value(plan.lastWeek + 1),
            day: const Value(0),
            pendingTest: const Value(null),
            completedAt: Value(DateTime.now()));
        break;
      default:
        break;
    }

    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow(), planId: state.planId);
    return route;
  }

  /// Called after a workout is saved as incomplete. The slot is marked
  /// `rescheduled`; the rebuilt schedule puts a resume slot first.
  Future<void> onWorkoutIncomplete({required int slotId}) async {
    await _db.updateSlotStatus(slotId, 'rescheduled');
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow());
  }

  /// Schedule the same workout day again instead of advancing. Used when the
  /// session was hard (repeat a completed workout) or saved incomplete (redo it
  /// from scratch). Any resumable incomplete row for that day becomes
  /// `abandoned`, so the rebuilt schedule emits a fresh workout, not a resume
  /// slot. The position does not move, so skip/repeat stay complements: skip
  /// pushes the same day one slot later, repeat keeps it there after doing it.
  Future<void> repeatWorkout({required int week, required int day}) async {
    final state = await _activeState();

    for (final workout in await _db.getIncompleteWorkouts(planId: state.planId)) {
      if (workout.week != week || workout.day != day) continue;
      await _db.updateWorkoutStatus(workout.id, 'abandoned');
      // A pending slot referenced by the workout cannot be deleted by the
      // rebuild (FK), so retire it first. The save path already does this;
      // repeating straight from the service keeps the same guarantee.
      final slot = await _db.getSlot(workout.scheduledSlotId);
      if (slot != null && slot.status == 'pending') {
        await _db.updateSlotStatus(slot.id, 'rescheduled');
      }
    }

    await _writePosition(
      state,
      week: Value(week),
      day: Value(day),
      pendingTest: const Value(null),
      completedAt: const Value(null),
    );
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow(), planId: state.planId);
  }

  /// Bring the most recently completed workout of the active plan back as the
  /// next slot (Home → Next Up → "Repeat last workout"). Unlike [repeatWorkout]
  /// this looks the workout up from history, so it works from the next day too.
  /// Returns the repeated workout, or null when there is none.
  Future<Workout?> repeatLastWorkout() async {
    final state = await _activeState();
    final workout = await _db.getLastCompletedWorkout(planId: state.planId);
    if (workout == null) return null;

    await _writePosition(
      state,
      week: Value(workout.week),
      day: Value(workout.day),
      pendingTest: const Value(null),
      completedAt: const Value(null),
    );
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow(), planId: state.planId);
    return workout;
  }

  /// Which exhaustion test is due for this plan (`ET1`..`ET3`), or null when
  /// none is due. Deliberately strict (spec §7): a test can only be taken
  /// once the preceding week has been completed.
  String? pendingExhaustionTestId(PlanState state) {
    final pending = state.pendingTest;
    if (pending != null && pending != 'final') return pending;
    return null;
  }

  Map<String, dynamic>? exhaustionTestData(String planId, String testId) {
    for (final t in _planFor(planId).exhaustionTests) {
      if (t['id'] == testId) return t;
    }
    return null;
  }

  RoutingResult previewExhaustionRouting(String planId, String testId, int result) =>
      _routingFor(planId).routeExhaustionTest(testId, result);

  bool finalTestPassed(String planId, int result) => _routingFor(planId).finalTestPassed(result);

  /// Records an exhaustion test, applies its routing, and rebuilds the plan.
  Future<RoutingResult> recordExhaustionTest({
    required String testId,
    required int result,
    int? slotId,
  }) async {
    final state = await _activeState();

    final route = _routingFor(state.planId).routeExhaustionTest(testId, result);

    await _db.insertTest(TestsCompanion(
      planId: Value(state.planId),
      kind: const Value('exhaustion'),
      scheduledSlotId: Value(slotId),
      result: Value(result),
      takenAt: Value(DateTime.now()),
      routing: Value(json.encode({
        'testId': testId,
        'action': route.action,
        'week': route.week ?? route.targetWeek,
        'column': route.column,
      })),
    ));
    if (slotId != null) await _db.updateSlotStatus(slotId, 'done');

    if (route.isRepeat) {
      await _db.flagRepeatWeek(route.targetWeek!, planId: state.planId);
      await _writePosition(state,
          week: Value(route.targetWeek!), day: const Value(0), pendingTest: const Value(null));
    } else {
      await _writePosition(state,
          week: Value(route.week!),
          day: const Value(0),
          column: Value(route.column!),
          pendingTest: const Value(null));
    }
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow(), planId: state.planId);
    return route;
  }

  /// Records the final test. Returns true when the goal was reached, in which
  /// case the program is marked complete and all pending slots are removed.
  /// On failure the caller decides via [repeatWeek] or [deferFinalTest].
  Future<bool> recordFinalTest({required int result, int? slotId}) async {
    final state = await _activeState();

    final passed = _routingFor(state.planId).finalTestPassed(result);
    await _db.insertTest(TestsCompanion(
      planId: Value(state.planId),
      kind: const Value('final'),
      scheduledSlotId: Value(slotId),
      result: Value(result),
      takenAt: Value(DateTime.now()),
      routing: Value(json.encode({'passed': passed})),
    ));
    if (slotId != null) await _db.updateSlotStatus(slotId, 'done');

    if (passed) {
      await _writePosition(state, pendingTest: const Value(null), completedAt: Value(DateTime.now()));
      await _schedule.rebuildSchedule(planId: state.planId); // clears pending slots + notifications
    }
    return passed;
  }

  /// Restart at Day 1 of [week] with the current column (used after a failed
  /// gate or final test, or when the user chooses to repeat a week).
  Future<void> repeatWeek(int week) async {
    final state = await _db.getActivePlanState();
    if (state == null) return;
    await _db.flagRepeatWeek(week, planId: state.planId);
    await _writePosition(state,
        week: Value(week),
        day: const Value(0),
        pendingTest: const Value(null),
        completedAt: const Value(null));
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow(), planId: state.planId);
  }

  /// Keep the final test pending and move it to the next slot.
  Future<void> deferFinalTest() async {
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow());
  }

  // ------------------------------------------------------------ settings

  /// Manual column override (spec §3.7, advanced). Applies to the next
  /// workout; the schedule itself does not change.
  Future<void> overrideColumn(int column) async {
    final state = await _db.getActivePlanState();
    if (state == null) return;
    final nCols = _planFor(state.planId).columnCount(state.currentWeek ?? 1);
    if (nCols == 0) return; // column-less plan
    await _writePosition(state, column: Value(column.clamp(1, nCols)));
  }
}
