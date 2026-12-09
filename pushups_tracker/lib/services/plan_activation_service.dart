import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../data/plan.dart';
import '../data/plan_repository.dart';
import 'reschedule_engine.dart';

/// The plan the app is currently showing/training (the single `active`
/// `plan_states` row). Route builders read [plan] when a screen is pushed, so
/// after a switch the next `/dashboard` push renders the new plan.
class ActivePlan extends ChangeNotifier {
  final PlanRepository _repo;
  String _id;

  ActivePlan(this._repo, [String? initialId])
      : _id = (initialId != null && _repo.planOrNull(initialId) != null) ? initialId : PlanRepository.defaultPlanId;

  String get id => _id;
  Plan get plan => _repo.plan(_id);
  List<Plan> get all => _repo.plans;

  /// Per-plan accessor handed to services (`Plan planFor(planId)`).
  Plan planFor(String planId) => _repo.plan(planId);

  void select(String planId) {
    if (planId == _id || _repo.planOrNull(planId) == null) return;
    _id = planId;
    notifyListeners();
  }

  /// Re-reads the active row (e.g. on launch). With no active plan (the last
  /// one was completed) the most recently completed plan stays on screen.
  Future<void> syncFrom(AppDatabase db) async {
    final state = await db.getActivePlanState();
    if (state != null) return select(state.planId);
    final completed = (await db.getAllPlanStates()).where((s) => s.completedAt != null).toList()
      ..sort((a, b) => b.completedAt!.compareTo(a.completedAt!));
    select(completed.isNotEmpty ? completed.first.planId : PlanRepository.defaultPlanId);
  }
}

/// How a plan can be (re)activated from the picker.
enum PlanEntry {
  /// Already the active plan.
  active,

  /// Never started (or completed): run the start flow.
  start,

  /// Paused with a stored position: resume (default) or restart.
  resumable,
}

/// One-active-plan semantics with pause/resume (spec §4.2):
/// - switching pauses the current plan (position kept, pending slots `skipped`);
/// - a paused plan resumes where it left off, or restarts from its start flow;
/// - resuming/starting regenerates slots with the global schedule prefs.
class PlanActivationService {
  final AppDatabase _db;
  final PlanLookup _planFor;
  final RescheduleEngine _schedule;

  PlanActivationService(this._db, this._planFor, this._schedule);

  /// Classifies [state] (null = never touched) for the picker.
  static PlanEntry entryFor(PlanState? state) {
    if (state == null) return PlanEntry.start;
    switch (state.status) {
      case 'active':
        return PlanEntry.active;
      case 'paused':
        return state.currentWeek == null ? PlanEntry.start : PlanEntry.resumable;
      default: // not_started | completed
        return PlanEntry.start;
    }
  }

  /// "Week X Day Y" (or the pending test) of a stored position.
  static String positionLabel(PlanState state) {
    final week = state.currentWeek ?? 1;
    if (state.pendingTest == 'final') return 'Final test (after Week ${week - 1})';
    if (state.pendingTest != null) return 'Exhaustion test (after Week ${week - 1})';
    return 'Week $week Day ${(state.currentDay ?? 0) + 1}';
  }

  /// Resume a paused plan at its stored position; the previously active plan
  /// is paused. Slots are rebuilt from tomorrow.
  Future<void> resumePlan(String planId) async {
    final state = await _db.getPlanState(planId);
    if (state == null || state.currentWeek == null) {
      throw StateError('Plan "$planId" has no stored position to resume');
    }
    await _db.switchActivePlan(planId);
    await _schedule.rebuildSchedule(from: RescheduleEngine.startOfTomorrow());
  }

  /// Start (or restart) [planId] at a position decided by its start flow:
  /// the initial-test routing for strength plans, week 1 day 0 otherwise.
  /// Pauses whichever plan was active, records the initial test when given,
  /// and schedules the first workout from [scheduleFrom] (default: tomorrow).
  Future<void> startPlan(
    String planId, {
    required int week,
    int day = 0,
    int? column,
    int? initialTestResult,
    DateTime? scheduleFrom,
  }) async {
    final plan = _planFor(planId);
    await _db.transaction(() async {
      await _db.switchActivePlan(planId);
      await _db.abandonIncompleteWorkouts(planId);
      await _db.upsertPlanState(PlanStatesCompanion(
        planId: Value(planId),
        status: const Value('active'),
        currentWeek: Value(week),
        currentDay: Value(day),
        currentColumn: Value(plan.hasColumns ? (column ?? 1) : null),
        pendingTest: const Value(null),
        startedAt: Value(DateTime.now()),
        pausedAt: const Value(null),
        completedAt: const Value(null),
      ));
      if (initialTestResult != null) {
        await _db.insertTest(TestsCompanion(
          planId: Value(planId),
          kind: const Value('initial'),
          result: Value(initialTestResult),
          takenAt: Value(DateTime.now()),
          routing: Value('{"week": $week, "column": $column}'),
        ));
      }
    });
    await _schedule.rebuildSchedule(from: scheduleFrom ?? RescheduleEngine.startOfTomorrow());
  }
}
