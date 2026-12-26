import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/domain/models/plan_day.dart';
import 'package:pushups_tracker/domain/models/workout_state.dart';
import 'package:pushups_tracker/presentation/settings/settings_screen.dart' show watchStatusLine;
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';
import 'package:pushups_tracker/services/wear_protocol.dart';
import 'package:pushups_tracker/services/wear_sync_service.dart';
import 'package:pushups_tracker/services/workout_recorder.dart';

import 'helpers.dart';

const c25k = 'couch_to_5k';
const pushups = 'pushups_100';

/// In-memory stand-in for the Kotlin bridge (inbox files, ack, DataItems).
class FakeWearBridge implements WearBridge {
  final Map<String, String> inbox = {};
  final List<(String, String, String?)> marked = [];
  final List<Map<String, dynamic>> published = [];
  int? lastRev;
  String? lastContentKey;

  @override
  bool get available => true;

  @override
  Future<List<PendingWatchResult>> getPendingResults() async =>
      [for (final e in inbox.entries) PendingWatchResult(e.key, e.value)];

  @override
  Future<void> markApplied(String sessionId, String outcome, {String? message}) async {
    inbox.remove(sessionId);
    marked.add((sessionId, outcome, message));
  }

  @override
  Future<void> publishWorkout(
      {required String json, required int rev, required String contentKey, required String kind, String? subtitle}) async {
    published.add(jsonDecode(json) as Map<String, dynamic>);
    lastRev = rev;
    lastContentKey = contentKey;
  }

  @override
  Future<WearStatus> getStatus({bool connection = false}) async =>
      WearStatus(available: true, lastRev: lastRev, lastContentKey: lastContentKey, pendingResults: inbox.length);

  List<String> get outcomes => [for (final m in marked) m.$2];
}

void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late RescheduleEngine schedule;
  late ProgressionService progression;
  late PlanActivationService activation;
  late WorkoutRecorder recorder;
  late FakeWearBridge bridge;
  late WearSyncService sync;
  late Set<String> manifestKeys;

  setUpAll(() async {
    mockNotificationsChannel();
    planFor = lookupWith(await loadPlanRepo());
    final manifest = jsonDecode(File('assets/voice/manifest.json').readAsStringSync()) as Map<String, dynamic>;
    manifestKeys = (manifest['clips'] as Map<String, dynamic>).keys.toSet();
  });

  setUp(() async {
    db = memoryDb();
    schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
    activation = PlanActivationService(db, planFor, schedule);
    recorder = WorkoutRecorder(db, progression, planFor: planFor);
    bridge = FakeWearBridge();
    sync = WearSyncService(db, planFor, recorder, bridge, clock: () => DateTime(2026, 12, 20, 9));
    await seedUser(db);
  });

  tearDown(() => db.close());

  PlanDay dayOf(String planId, int week, int day0) => planFor(planId).planFor(week: week, day: day0)!;

  /// A completed watch result for `week`/`day0` of couch_to_5k as the watch
  /// would send it (spec §5.2). Step 2 was repeated, step 3 skipped.
  Map<String, dynamic> resultJson(String sessionId,
      {int week = 1, int day0 = 0, String planId = c25k, String startedAt = '2026-12-17T18:02:11-03:00', int? slotId}) {
    final day = dayOf(planId, week, day0);
    return {
      'schema': 1,
      'sessionId': sessionId,
      'workoutId': '$planId-w${week}d${day0 + 1}',
      'planId': planId,
      'watchAppVersion': '0.1.0+1',
      'base': {'rev': 1765300000123, 'week': week, 'day': day0 + 1, 'column': 1, 'slotId': slotId},
      'status': 'completed',
      'startedAt': startedAt,
      'finishedAt': DateTime.parse(startedAt).add(const Duration(minutes: 38)).toUtc().toIso8601String(),
      'steps': [
        for (final s in day.steps)
          {
            'index': s.index,
            'unit': s.unit,
            'prescribed': s.target,
            'performed': s.index == 3 ? null : s.target,
            'elapsedSec': s.index == 3 ? null : (s.index == 2 ? s.target * 2 : s.target),
            'skipped': s.index == 3,
            'repeatCount': s.index == 2 ? 1 : 0,
          },
      ],
    };
  }

  WearSessionResult result(String sessionId, {int week = 1, int day0 = 0, String planId = c25k}) =>
      WearSessionResult.fromJson(resultJson(sessionId, week: week, day0: day0, planId: planId));

  Future<List<Workout>> wearRows() =>
      (db.select(db.workouts)..where((w) => w.source.equals('wear'))).get();

  Future<void> startC25k({int week = 1, int day = 0}) => activation.startPlan(c25k, week: week, day: day);

  group('applyWatchResult', () {
    test('base equal to the active position advances exactly like a phone session', () async {
      await startC25k();
      final applied = await recorder.applyWatchResult(result('s-1'));
      expect(applied.outcome, WatchOutcome.applied);

      // Reference: the same day saved through the bloc's recording path.
      final ref = memoryDb();
      addTearDown(ref.close);
      final refSchedule = RescheduleEngine(ref, NotificationService(), planFor);
      final refProgression = ProgressionService(ref, planFor, refSchedule);
      await seedUser(ref);
      await PlanActivationService(ref, planFor, refSchedule).startPlan(c25k, week: 1);
      final refSlot = (await ref.getPendingSlots()).first;
      final day = dayOf(c25k, 1, 0);
      final recorded = await WorkoutRecorder(ref, refProgression).recordSession(
        plan: planFor(c25k),
        workout: WorkoutState(
          week: 1,
          day: 0,
          column: 1,
          status: WorkoutStatus.complete,
          sets: [
            for (final s in day.segments)
              SetState(index: s.index, prescribed: s.target, isPlus: false, performed: s.target, unit: s.unit, pace: s.pace),
          ],
          startedAt: DateTime(2026, 12, 17, 18),
        ),
        slotId: refSlot.id,
        repeat: false,
        now: DateTime(2026, 12, 17, 18, 40),
      );
      expect(applied.message, recorded.message);

      final watchState = (await db.getActivePlanState())!;
      final phoneState = (await ref.getActivePlanState())!;
      expect((watchState.currentWeek, watchState.currentDay, watchState.pendingTest),
          (phoneState.currentWeek, phoneState.currentDay, phoneState.pendingTest));
      expect((watchState.currentWeek, watchState.currentDay), (1, 1));
      List<(int?, int?, String)> slots(List<ScheduledSlot> s) => [for (final x in s) (x.week, x.day, x.kind)];
      expect(slots(await db.getPendingSlots()), slots(await ref.getPendingSlots()));

      // The row: source/uuid, watch timestamps, skipped/repeated steps.
      final row = (await wearRows()).single;
      expect(row.clientUuid, 's-1');
      expect(row.status, 'completed');
      expect(row.planId, c25k);
      expect((row.week, row.day), (1, 0));
      expect(row.startedAt, DateTime.parse('2026-12-17T21:02:11Z').toLocal());
      final slot = await db.getSlot(row.scheduledSlotId);
      expect(slot!.status, 'done');
      final steps = await db.getStepsForWorkout(row.id);
      expect(steps, hasLength(18));
      expect(steps[2].elapsedSec, steps[2].prescribed * 2);
      expect(steps[3].performed, isNull);
      expect(steps[3].elapsedSec, isNull);
      expect(steps[0].pace, 'walk');
      expect(steps[0].unit, 'seconds');
      expect(steps[0].restExtendedSec, 0);
    });

    test('a stale base is saved to history only and the position stays', () async {
      await startC25k(week: 1, day: 1); // the phone already moved on to W1D2
      final before = await db.getActivePlanState();
      final applied = await recorder.applyWatchResult(result('old-1'));
      expect(applied.outcome, WatchOutcome.recordedOnly);

      final after = await db.getActivePlanState();
      expect((after!.currentWeek, after.currentDay), (before!.currentWeek, before.currentDay));
      final row = (await wearRows()).single;
      expect(row.status, 'completed');
      expect((await db.getSlot(row.scheduledSlotId))!.status, 'done');
      // Later rebuilds (which delete pending slots) are unaffected.
      await schedule.rebuildSchedule();
      expect((await db.getPendingSlots()).first.day, 1);
    });

    test('a result for a paused plan is recorded only; neither plan moves', () async {
      await startC25k();
      await activation.startPlan(pushups, week: 1, column: 1); // pauses couch_to_5k
      final pushBefore = await db.getActivePlanState();

      final applied = await recorder.applyWatchResult(result('paused-1'));
      expect(applied.outcome, WatchOutcome.recordedOnly);

      final c = await db.getPlanState(c25k);
      expect((c!.status, c.currentWeek, c.currentDay), ('paused', 1, 0));
      final p = await db.getActivePlanState();
      expect((p!.planId, p.currentWeek, p.currentDay), (pushBefore!.planId, pushBefore.currentWeek, pushBefore.currentDay));
      expect((await wearRows()).single.planId, c25k);
    });

    test('a pending test blocks progression: recorded only', () async {
      await startC25k();
      await db.upsertPlanState(const PlanStatesCompanion(planId: Value(c25k), pendingTest: Value('final')));
      expect((await recorder.applyWatchResult(result('t-1'))).outcome, WatchOutcome.recordedOnly);
      expect((await db.getActivePlanState())!.pendingTest, 'final');
    });

    test('invalid results are rejected without writing anything', () async {
      await startC25k();
      final wrongSteps = resultJson('bad-1')..['steps'] = (resultJson('bad-1')['steps'] as List).take(5).toList();
      final unknownPlan = resultJson('bad-2')..['planId'] = 'nope';
      final strength = resultJson('bad-3')..['planId'] = pushups;
      final noDay = resultJson('bad-4')..['base'] = {'rev': 1, 'week': 99, 'day': 1};
      for (final doc in [wrongSteps, unknownPlan, strength, noDay]) {
        final r = await recorder.applyWatchResult(WearSessionResult.fromJson(doc));
        expect(r.outcome, WatchOutcome.rejected, reason: '${doc['sessionId']}');
        expect(r.message, isNotEmpty);
      }
      expect(await wearRows(), isEmpty);
      expect((await db.getActivePlanState())!.currentDay, 0);
    });

    test('a phone session left incomplete for the same day is superseded', () async {
      await startC25k();
      final slot = (await db.getPendingSlots()).first;
      final incompleteId = await db.insertWorkout(WorkoutsCompanion(
        scheduledSlotId: Value(slot.id),
        planId: const Value(c25k),
        week: const Value(1),
        day: const Value(0),
        column: const Value(1),
      ));
      await progression.onWorkoutIncomplete(slotId: slot.id);
      expect((await db.getPendingSlots()).first.resumeWorkoutId, incompleteId);

      expect((await recorder.applyWatchResult(result('s-inc'))).outcome, WatchOutcome.applied);
      expect((await db.getWorkout(incompleteId))!.status, 'abandoned');
      final next = (await db.getPendingSlots()).first;
      expect((next.week, next.day, next.resumeWorkoutId), (1, 1, null));
    });
  });

  group('drainInbox', () {
    test('the same result three times → one row; applied, duplicate, duplicate', () async {
      await startC25k();
      final json = jsonEncode(resultJson('dup-1'));
      for (var i = 0; i < 3; i++) {
        bridge.inbox['dup-1'] = json;
        await sync.drainInbox();
      }
      expect(bridge.outcomes, ['applied', 'duplicate', 'duplicate']);
      expect(await wearRows(), hasLength(1));
      expect((await db.getActivePlanState())!.currentDay, 1); // advanced once
      expect(bridge.inbox, isEmpty);
    });

    test('applies in (startedAt, sessionId) order and publishes the next workout', () async {
      await startC25k();
      bridge.inbox['b-second'] = jsonEncode(resultJson('b-second', day0: 1, startedAt: '2026-12-18T18:00:00-03:00'));
      bridge.inbox['a-first'] = jsonEncode(resultJson('a-first', day0: 0, startedAt: '2026-12-17T18:00:00-03:00'));
      bridge.inbox['zz-broken'] = '{not json';

      final drained = await sync.drainInbox();
      expect([for (final d in drained) (d.sessionId, d.outcome)], [
        ('zz-broken', WatchOutcome.rejected),
        ('a-first', WatchOutcome.applied),
        ('b-second', WatchOutcome.applied),
      ]);
      final state = (await db.getActivePlanState())!;
      expect((state.currentWeek, state.currentDay), (1, 2));

      final last = bridge.published.last;
      expect(last['kind'], 'interval_workout');
      expect((last['week'], last['day']), (1, 3));
      expect(sync.changes.value, 1);
      expect(sync.notice.value, startsWith('Workout from your watch saved.'));
    });

    test('a recorded_only drain leaves a notice for the banner', () async {
      await startC25k(week: 2);
      bridge.inbox['old'] = jsonEncode(resultJson('old'));
      await sync.drainInbox();
      expect(bridge.outcomes, ['recorded_only']);
      expect(sync.notice.value, contains('saved to history'));
    });
  });

  group('publishCurrentWorkout', () {
    test('couch_to_5k W1D1: 18 steps from the plan with voice keys from the pack', () async {
      await startC25k();
      final p = (await sync.publishCurrentWorkout())!;
      final json = bridge.published.single;
      expect(json['schema'], 1);
      expect(json['kind'], 'interval_workout');
      expect((json['planId'], json['week'], json['day'], json['column']), (c25k, 1, 1, 1));
      expect(json['slotId'], (await db.getPendingSlots()).first.id);
      expect(json['workoutId'], 'couch_to_5k-w1d1');
      expect(json['subtitle'], 'Week 1 · Day 1');
      expect(json['summary'], '18 intervals · 34 min');
      expect(json['rev'], p.rev);
      final steps = (json['steps'] as List).cast<Map<String, dynamic>>();
      expect(steps, hasLength(18));
      final day = dayOf(c25k, 1, 0);
      for (final s in steps) {
        final i = s['index'] as int;
        final planStep = day.segments[i];
        expect(s['voiceKey'], 'couch_to_5k|1|0|0|$i');
        expect(manifestKeys, contains(s['voiceKey']));
        expect((s['pace'], s['durationSec'], s['distanceM']), (planStep.pace, planStep.durationSec, null));
        expect(s.containsKey('notes'), isTrue); // explicit nulls like the watch's KonatusJson
      }
      expect((steps[0]['pace'], steps[0]['durationSec']), ('walk', 300));
      expect((steps[1]['pace'], steps[1]['durationSec']), ('jog', 60));
    });

    test('every couch_to_5k day resolves to steps whose voice keys exist in the pack', () async {
      final plan = planFor(c25k);
      for (final week in plan.weekNumbers) {
        for (var d = 0; d < plan.daysInWeek(week); d++) {
          final p = WearSyncService.buildIntervalPayload(plan, week: week, day: d)!;
          for (final s in p.steps) {
            expect(manifestKeys, contains(s.voiceKey), reason: 'W$week D${d + 1} step ${s.index}');
            expect((s.durationSec == null) != (s.distanceM == null), isTrue);
          }
        }
      }
      expect(manifestKeys, contains('fixed|complete'));
      final w12 = WearSyncService.buildIntervalPayload(plan, week: 12, day: 0)!;
      expect(w12.steps.any((s) => s.distanceM != null), isTrue);
    });

    test('strength plan → gate; no active plan → none', () async {
      expect((await sync.buildCurrentPayload()).kind, WearProtocol.kindNone);
      await activation.startPlan(pushups, week: 1, column: 1);
      final gate = await sync.buildCurrentPayload();
      expect(gate.kind, WearProtocol.kindGate);
      expect(gate.steps, isEmpty);
    });

    test('unchanged content is not republished; force bumps the rev', () async {
      await startC25k();
      await sync.publishCurrentWorkout();
      final firstRev = bridge.lastRev!;
      await schedule.rebuildSchedule(); // new slot ids, same workout
      expect(await sync.publishCurrentWorkout(), isNull);
      expect(bridge.published, hasLength(1));
      await sync.publishCurrentWorkout(force: true);
      expect(bridge.published, hasLength(2));
      expect(bridge.lastRev, greaterThan(firstRev));
    });

    test('the schedule hook republishes after a rebuild that changes the workout', () async {
      schedule.onRebuilt = sync.onScheduleRebuilt;
      await startC25k();
      await sync.publishCurrentWorkout(); // drains the hook's queue
      expect(bridge.published.last['day'], 1);
      await activation.startPlan(c25k, week: 2);
      await sync.publishCurrentWorkout();
      expect(bridge.published.last['week'], 2);
    });

    test('NoWearBridge (iOS) makes everything a no-op', () async {
      final ios = WearSyncService(db, planFor, recorder, const NoWearBridge());
      await startC25k();
      expect(ios.available, isFalse);
      expect(await ios.sync(), isEmpty);
      expect(await ios.publishCurrentWorkout(), isNull);
      expect((await ios.status()).available, isFalse);
    });
  });

  test('RescheduleEngine calls onRebuilt after every rebuild, early returns included', () async {
    var calls = 0;
    schedule.onRebuilt = () => calls++;
    await schedule.rebuildSchedule(); // no active plan → early return
    await startC25k();
    expect(calls, 2);
  });

  test('WearSessionResult parsing names the broken field', () {
    final doc = resultJson('x')..remove('startedAt');
    expect(() => WearSessionResult.fromJson(doc),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('startedAt'))));
  });

  test('watch status line for Settings → About', () {
    expect(
      watchStatusLine(const WearStatus(
        available: true,
        watchConnected: true,
        watchName: 'Galaxy Watch',
        lastKind: 'interval_workout',
        lastSubtitle: 'Week 3 · Day 1',
        recent: [WatchAckEntry(sessionId: 's', outcome: 'recorded_only')],
      )),
      'Connected to Galaxy Watch · Sent: Week 3 · Day 1 · Last result: saved to history only',
    );
    expect(watchStatusLine(const WearStatus(available: true, watchConnected: false, pendingResults: 2)),
        'Not connected · Nothing sent yet · 2 results waiting');
  });
}
