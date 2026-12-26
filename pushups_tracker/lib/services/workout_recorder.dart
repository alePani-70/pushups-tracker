import '../data/database.dart';
import '../data/plan.dart';
import '../domain/models/plan_day.dart';
import '../domain/models/workout_state.dart';
import 'progression_service.dart';
import 'wear_protocol.dart';

/// What [WorkoutRecorder.recordSession] did, for the session screen.
class RecordedSession {
  /// The slot the workout was recorded against (created for ad-hoc workouts).
  final int slotId;

  /// User-facing confirmation ("Saved. …").
  final String? message;

  const RecordedSession({required this.slotId, required this.message});
}

/// What [WorkoutRecorder.applyWatchResult] decided for one watch result.
class WatchApplyResult {
  final WatchOutcome outcome;

  /// Routing message (applied), or why it was rejected / only recorded.
  final String? message;

  /// The `workouts` row (new, or the existing one for a duplicate).
  final int? workoutId;

  const WatchApplyResult(this.outcome, {this.message, this.workoutId});
}

/// Persists finished sessions and applies their progression.
///
/// Extracted from `WorkoutBloc._onSaved` (Konatus Watch F3) so that the phone
/// session and a result coming from the watch share one recording path.
class WorkoutRecorder {
  final AppDatabase _db;
  final ProgressionService _progression;
  final PlanLookup? _planFor;

  /// [planFor] resolves the plan of a watch result ([applyWatchResult]);
  /// phone sessions pass their plan explicitly.
  WorkoutRecorder(this._db, this._progression, {PlanLookup? planFor}) : _planFor = planFor;

  /// Saves a phone session of [plan] and moves the plan accordingly.
  ///
  /// - complete: slot `done`, then the position advances (or the same day is
  ///   scheduled again when [repeat]);
  /// - incomplete + [repeat]: slot `rescheduled`, the day starts fresh;
  /// - incomplete: resume slot at the next workout slot.
  ///
  /// [onPersisted] runs right after the rows are written and before the
  /// progression (the bloc clears its crash-recovery snapshot there).
  /// Errors propagate to the caller.
  Future<RecordedSession> recordSession({
    required Plan plan,
    required WorkoutState workout,
    required int? slotId,
    required bool repeat,
    required DateTime now,
    Future<void> Function()? onPersisted,
  }) async {
    final ws = workout;
    final isComplete = ws.status == WorkoutStatus.complete;
    final workoutStatus = isComplete ? 'completed' : 'incomplete';
    var slot = slotId;

    await _db.transaction(() async {
      // Ad-hoc workout (no slot): create one so history stays relational.
      slot ??= await _db.insertSlot(ScheduledSlotsCompanion(
        planId: Value(plan.id),
        dueAt: Value(now),
        week: Value(ws.week),
        day: Value(ws.day),
        kind: const Value('workout'),
        status: const Value('pending'),
      ));

      if (ws.workoutId != null) {
        await _db.updateWorkoutStatus(ws.workoutId!, workoutStatus, finishedAt: now);
        for (final set in ws.sets) {
          if (set.dbId != null) {
            await _db.updateStepResult(set.dbId!,
                performed: set.performed, restExtendedSec: set.restExtendedSec, elapsedSec: set.elapsedSec);
          } else {
            await _db.insertStep(_stepCompanion(ws.workoutId!, set));
          }
        }
      } else {
        final workoutId = await _db.insertWorkout(WorkoutsCompanion(
          scheduledSlotId: Value(slot!),
          planId: Value(plan.id),
          week: Value(ws.week),
          day: Value(ws.day),
          column: Value(ws.column),
          status: Value(workoutStatus),
          startedAt: Value(ws.startedAt ?? now),
          finishedAt: Value(now),
        ));
        for (final set in ws.sets) {
          await _db.insertStep(_stepCompanion(workoutId, set));
        }
      }
    });

    if (onPersisted != null) await onPersisted();

    String? message;
    if (isComplete) {
      await _db.updateSlotStatus(slot!, 'done');
      if (repeat) {
        await _progression.repeatWorkout(week: ws.week, day: ws.day);
        message = 'Saved. Week ${ws.week} · Day ${ws.day + 1} will repeat at your next workout slot.';
      } else {
        final route = await _progression.onWorkoutCompleted(
          week: ws.week,
          day: ws.day,
          column: ws.column,
        );
        message = route.message;
      }
    } else if (repeat) {
      // Redo from scratch: the partial session stays in history (abandoned),
      // and the same workout is scheduled fresh for the next slot.
      await _db.updateSlotStatus(slot!, 'rescheduled');
      await _progression.repeatWorkout(week: ws.week, day: ws.day);
      message = 'Saved as incomplete. Week ${ws.week} · Day ${ws.day + 1} will start fresh at your next workout slot.';
    } else {
      await _progression.onWorkoutIncomplete(slotId: slot!);
      final stepNoun = ws.isRunSession ? 'segment' : 'set';
      message = 'Saved. Resume from $stepNoun ${ws.completedSets + 1} at your next workout slot.';
    }

    return RecordedSession(slotId: slot!, message: message);
  }

  // ------------------------------------------------------------ watch results

  /// Applies a session finished on Konatus Watch (spec §5.3). Idempotent on
  /// `sessionId` (stored as `workouts.client_uuid`):
  /// - already recorded → [WatchOutcome.duplicate] (nothing written);
  /// - invalid (unknown plan, wrong day/steps, not completed) →
  ///   [WatchOutcome.rejected] (nothing written);
  /// - base equals the active position (`planId`, week, day, no pending test)
  ///   → saved with `source = 'wear'`, slot `done`, position advanced exactly
  ///   like a completed phone session → [WatchOutcome.applied];
  /// - otherwise (stale base, paused/other plan) → saved to history only, the
  ///   position does not move → [WatchOutcome.recordedOnly].
  ///
  /// Everything happens in one transaction, so a failure leaves no trace and
  /// the same result can be applied again later.
  Future<WatchApplyResult> applyWatchResult(WearSessionResult result) async {
    final existing = await _db.getWorkoutByClientUuid(result.sessionId);
    if (existing != null) return WatchApplyResult(WatchOutcome.duplicate, workoutId: existing.id);

    final (plan, day, problem) = _validateWatchResult(result);
    if (problem != null) return WatchApplyResult(WatchOutcome.rejected, message: problem);
    final week = day!.week;
    final day0 = day.day;

    return _db.transaction(() async {
      final again = await _db.getWorkoutByClientUuid(result.sessionId);
      if (again != null) return WatchApplyResult(WatchOutcome.duplicate, workoutId: again.id);

      final state = await _db.getActivePlanState();
      final matches = state != null &&
          state.planId == plan!.id &&
          state.currentWeek == week &&
          state.currentDay == day0 &&
          state.pendingTest == null;

      final int slotId;
      if (matches) {
        slotId = await _slotForWatch(plan.id, week, day0, result.base.slotId, result.startedAt);
      } else {
        // History-only row: the slot is created as done, so a later
        // rebuildSchedule (which deletes pending slots) never trips on it.
        slotId = await _db.insertSlot(ScheduledSlotsCompanion(
          planId: Value(plan!.id),
          dueAt: Value(result.startedAt),
          week: Value(week),
          day: Value(day0),
          kind: const Value('workout'),
          status: const Value('done'),
          notes: const Value('Recorded on Konatus Watch'),
        ));
      }

      final column = matches ? (state.currentColumn ?? 1) : (result.base.column ?? day.column ?? 1);
      final workoutId = await _db.insertWorkout(WorkoutsCompanion(
        scheduledSlotId: Value(slotId),
        planId: Value(plan.id),
        week: Value(week),
        day: Value(day0),
        column: Value(column),
        status: const Value('completed'),
        startedAt: Value(result.startedAt),
        finishedAt: Value(result.finishedAt),
        clientUuid: Value(result.sessionId),
        source: const Value('wear'),
      ));
      final ordered = [...result.steps]..sort((a, b) => a.index.compareTo(b.index));
      for (final r in ordered) {
        final planStep = day.steps[r.index];
        await _db.insertStep(WorkoutStepsCompanion(
          workoutId: Value(workoutId),
          stepIndex: Value(r.index),
          unit: Value(planStep.unit),
          pace: Value(planStep is RunSegmentStep ? planStep.pace : null),
          prescribed: Value(planStep.target),
          performed: Value(r.skipped ? null : r.performed),
          elapsedSec: Value(r.skipped ? null : r.elapsedSec),
        ));
      }

      if (!matches) {
        return WatchApplyResult(
          WatchOutcome.recordedOnly,
          workoutId: workoutId,
          message: 'Week $week · Day ${day0 + 1} from the watch was saved to history; '
              'your plan position did not change.',
        );
      }

      await _db.updateSlotStatus(slotId, 'done');
      // The watch ran the whole day: a phone session of the same day left
      // incomplete is superseded (otherwise it would keep a resume slot).
      for (final w in await _db.getIncompleteWorkouts(planId: plan.id)) {
        if (w.week != week || w.day != day0) continue;
        await _db.updateWorkoutStatus(w.id, 'abandoned');
        final slot = await _db.getSlot(w.scheduledSlotId);
        if (slot != null && slot.status == 'pending') await _db.updateSlotStatus(slot.id, 'rescheduled');
      }
      final route = await _progression.onWorkoutCompleted(week: week, day: day0, column: column);
      return WatchApplyResult(WatchOutcome.applied, workoutId: workoutId, message: route.message);
    });
  }

  /// The pending slot a matching watch result completes: the published one
  /// when it still exists, else the first pending slot of that day, else a
  /// new ad-hoc slot (slot ids change on every schedule rebuild).
  Future<int> _slotForWatch(String planId, int week, int day0, int? publishedSlotId, DateTime at) async {
    bool fits(ScheduledSlot s) =>
        s.planId == planId && s.status == 'pending' && s.kind == 'workout' && s.week == week && s.day == day0;
    if (publishedSlotId != null) {
      final slot = await _db.getSlot(publishedSlotId);
      if (slot != null && fits(slot)) return slot.id;
    }
    for (final slot in await _db.getPendingSlots()) {
      if (fits(slot)) return slot.id;
    }
    return _db.insertSlot(ScheduledSlotsCompanion(
      planId: Value(planId),
      dueAt: Value(at),
      week: Value(week),
      day: Value(day0),
      kind: const Value('workout'),
      status: const Value('pending'),
    ));
  }

  /// Checks a result against the plan it names. Returns the plan and the
  /// resolved day, or a reason to reject it.
  (Plan?, PlanDay?, String?) _validateWatchResult(WearSessionResult r) {
    if (r.schema < 1 || r.schema > WearProtocol.schema) return (null, null, 'unsupported schema ${r.schema}');
    if (r.sessionId.trim().isEmpty) return (null, null, 'missing sessionId');
    if (r.status != WearProtocol.statusCompleted) return (null, null, 'unsupported status "${r.status}"');
    final planId = r.planId;
    if (planId == null || _planFor == null) return (null, null, 'missing planId');
    final Plan plan;
    try {
      plan = _planFor(planId);
    } catch (_) {
      return (null, null, 'unknown plan "$planId"');
    }
    if (plan.kind != PlanKind.runIntervals) return (null, null, 'plan "$planId" is not an interval plan');
    final week = r.base.week;
    final day = r.base.day;
    if (week == null || day == null) return (null, null, 'base without week/day');
    final planDay = plan.planFor(week: week, day: day - 1, column: r.base.column);
    if (planDay == null) return (null, null, 'plan "$planId" has no Week $week · Day $day');
    if (r.finishedAt.isBefore(r.startedAt)) return (null, null, 'finishedAt is before startedAt');
    if (r.steps.length != planDay.steps.length) {
      return (null, null, '${r.steps.length} steps, Week $week · Day $day has ${planDay.steps.length}');
    }
    final ordered = [...r.steps]..sort((a, b) => a.index.compareTo(b.index));
    for (var i = 0; i < ordered.length; i++) {
      final s = ordered[i];
      final expected = planDay.steps[i];
      if (s.index != i) return (null, null, 'step indexes must be 0..${ordered.length - 1}');
      if (s.unit != expected.unit || s.prescribed != expected.target) {
        return (null, null, 'step $i is ${s.prescribed} ${s.unit}, plan says ${expected.target} ${expected.unit}');
      }
      if (!s.skipped && (s.performed == null || s.performed! < 0)) return (null, null, 'step $i has no performed value');
      if ((s.elapsedSec ?? 0) < 0) return (null, null, 'step $i has a negative elapsedSec');
    }
    return (plan, planDay, null);
  }

  static WorkoutStepsCompanion _stepCompanion(int workoutId, SetState set) => WorkoutStepsCompanion(
        workoutId: Value(workoutId),
        stepIndex: Value(set.index),
        unit: Value(set.unit),
        pace: Value(set.pace),
        prescribed: Value(set.prescribed),
        isPlus: Value(set.isPlus),
        performed: Value(set.performed),
        restExtendedSec: Value(set.restExtendedSec),
        elapsedSec: Value(set.elapsedSec),
      );
}
