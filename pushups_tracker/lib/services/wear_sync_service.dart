import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/database.dart';
import '../data/plan.dart';
import '../domain/models/plan_day.dart';
import 'voice_coach.dart' show voiceClipKey;
import 'wear_protocol.dart';
import 'workout_recorder.dart';

/// A result file waiting in the native inbox (`filesDir/wear/inbox`).
class PendingWatchResult {
  final String sessionId;
  final String json;
  const PendingWatchResult(this.sessionId, this.json);
}

/// One entry of the `/ack` DataItem as the native side keeps it.
class WatchAckEntry {
  final String sessionId;
  final String outcome;
  final String? at;
  final String? message;
  const WatchAckEntry({required this.sessionId, required this.outcome, this.at, this.message});

  factory WatchAckEntry.fromMap(Map<dynamic, dynamic> m) => WatchAckEntry(
        sessionId: m['sessionId'] as String? ?? '',
        outcome: m['outcome'] as String? ?? '',
        at: m['at'] as String?,
        message: m['message'] as String?,
      );
}

/// What the native bridge knows (Settings → About).
class WearStatus {
  /// False on iOS / when the bridge is missing: everything is a no-op.
  final bool available;

  /// A node with `konatus_watch_v1` is reachable right now (null = unknown).
  final bool? watchConnected;
  final String? watchName;
  final int? lastRev;
  final String? lastContentKey;
  final String? lastKind;
  final String? lastSubtitle;
  final DateTime? lastPublishedAt;
  final int pendingResults;
  final List<WatchAckEntry> recent;

  const WearStatus({
    required this.available,
    this.watchConnected,
    this.watchName,
    this.lastRev,
    this.lastContentKey,
    this.lastKind,
    this.lastSubtitle,
    this.lastPublishedAt,
    this.pendingResults = 0,
    this.recent = const [],
  });

  static const unavailable = WearStatus(available: false);

  factory WearStatus.fromMap(Map<dynamic, dynamic> m) {
    final at = m['lastPublishedAt'];
    return WearStatus(
      available: m['available'] as bool? ?? true,
      watchConnected: m['watchConnected'] as bool?,
      watchName: m['watchName'] as String?,
      lastRev: (m['lastRev'] as num?)?.toInt(),
      lastContentKey: m['lastContentKey'] as String?,
      lastKind: m['lastKind'] as String?,
      lastSubtitle: m['lastSubtitle'] as String?,
      lastPublishedAt: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : null,
      pendingResults: (m['pendingResults'] as num?)?.toInt() ?? 0,
      recent: [
        for (final e in (m['recent'] as List? ?? const []))
          if (e is Map) WatchAckEntry.fromMap(e),
      ],
    );
  }
}

/// The phone-side Data Layer bridge (Kotlin `WearBridge`). Abstract so the
/// sync logic runs in `flutter test` with a fake.
abstract class WearBridge {
  bool get available;
  Future<List<PendingWatchResult>> getPendingResults();

  /// Removes the inbox file (rejected ones are kept under `wear/rejected/`)
  /// and publishes the outcome in the `/ack` DataItem.
  Future<void> markApplied(String sessionId, String outcome, {String? message});

  /// Puts `/konatus/v1/workout` (urgent) and refreshes the ack's `workoutRev`.
  Future<void> publishWorkout({required String json, required int rev, required String contentKey, required String kind, String? subtitle});

  /// [connection]: also look up a reachable watch (slow; Settings only).
  Future<WearStatus> getStatus({bool connection = false});
}

/// iOS / unsupported platforms: Konatus Watch does not exist there.
class NoWearBridge implements WearBridge {
  const NoWearBridge();
  @override
  bool get available => false;
  @override
  Future<List<PendingWatchResult>> getPendingResults() async => const [];
  @override
  Future<void> markApplied(String sessionId, String outcome, {String? message}) async {}
  @override
  Future<void> publishWorkout(
      {required String json, required int rev, required String contentKey, required String kind, String? subtitle}) async {}
  @override
  Future<WearStatus> getStatus({bool connection = false}) async => WearStatus.unavailable;
}

/// `MethodChannel com.apanizza.konatus/wear` (registered in `MainActivity`).
class MethodChannelWearBridge implements WearBridge {
  static const MethodChannel channel = MethodChannel('com.apanizza.konatus/wear');

  const MethodChannelWearBridge();

  /// The real bridge on Android, a no-op everywhere else.
  static WearBridge forPlatform() =>
      !kIsWeb && Platform.isAndroid ? const MethodChannelWearBridge() : const NoWearBridge();

  @override
  bool get available => true;

  @override
  Future<List<PendingWatchResult>> getPendingResults() async {
    final raw = await channel.invokeListMethod<Map<dynamic, dynamic>>('getPendingResults') ?? const [];
    return [
      for (final m in raw)
        if (m['sessionId'] is String && m['json'] is String) PendingWatchResult(m['sessionId'] as String, m['json'] as String),
    ];
  }

  @override
  Future<void> markApplied(String sessionId, String outcome, {String? message}) =>
      channel.invokeMethod<void>('markApplied', {'sessionId': sessionId, 'outcome': outcome, 'message': message});

  @override
  Future<void> publishWorkout(
          {required String json, required int rev, required String contentKey, required String kind, String? subtitle}) =>
      channel.invokeMethod<void>('publishWorkout',
          {'json': json, 'rev': rev, 'contentKey': contentKey, 'kind': kind, 'subtitle': subtitle});

  @override
  Future<WearStatus> getStatus({bool connection = false}) async {
    final m = await channel.invokeMapMethod<dynamic, dynamic>('getStatus', {'connection': connection});
    return m == null ? WearStatus.unavailable : WearStatus.fromMap(m);
  }
}

/// Outcome of one drained result (for tests and the UI notice).
class DrainedResult {
  final String sessionId;
  final WatchOutcome outcome;
  final String? message;
  const DrainedResult(this.sessionId, this.outcome, this.message);
}

/// Keeps Konatus Watch in step with the phone (spec §5.3–5.4):
/// - [publishCurrentWorkout]: the active plan's next workout (interval plans)
///   or a `gate` / `none` placeholder, on launch, on resume and after every
///   schedule rebuild;
/// - [drainInbox]: applies results the native listener stored while Flutter
///   was not running, acks them and publishes the next workout.
///
/// Everything is a no-op when [WearBridge.available] is false (iOS).
class WearSyncService with WidgetsBindingObserver {
  final AppDatabase _db;
  final PlanLookup _planFor;
  final WorkoutRecorder _recorder;
  final WearBridge _bridge;
  final DateTime Function() _now;

  /// Ticks after a drain recorded something (screens reload their data).
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// Last user-facing notice from a drain (e.g. a `recorded_only` result).
  final ValueNotifier<String?> notice = ValueNotifier<String?>(null);

  bool _draining = false;
  Future<void> _queue = Future<void>.value();

  WearSyncService(this._db, this._planFor, this._recorder, this._bridge, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  bool get available => _bridge.available;

  /// Registers for app-resume events and runs a first [sync].
  void start() {
    if (!available) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(sync());
  }

  void stop() {
    if (!available) return;
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(sync());
  }

  /// Hook for `RescheduleEngine.onRebuilt`. Ignored while draining (the drain
  /// publishes once at the end). Runs in the root zone so it never inherits a
  /// Drift transaction zone from the caller.
  void onScheduleRebuilt() {
    if (!available || _draining) return;
    Zone.root.run(() => unawaited(_serial(() => _publish(force: false))));
  }

  /// Drain the inbox, then publish (serialised with every other sync call).
  Future<List<DrainedResult>> sync() {
    if (!available) return Future.value(const []);
    return _serial(() async {
      final drained = await _drain();
      // A finished workout on the watch needs a newer rev to be replaced,
      // even if the next workout looks the same (repeat, recorded_only).
      await _publish(force: drained.isNotEmpty);
      return drained;
    });
  }

  Future<List<DrainedResult>> drainInbox() => sync();

  Future<WearWorkoutPayload?> publishCurrentWorkout({bool force = false}) {
    if (!available) return Future.value(null);
    return _serial(() => _publish(force: force));
  }

  Future<WearStatus> status() async {
    if (!available) return WearStatus.unavailable;
    try {
      return await _bridge.getStatus(connection: true);
    } catch (e) {
      debugPrint('Wear status failed: $e');
      return WearStatus.unavailable;
    }
  }

  Future<T> _serial<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await task());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  // ------------------------------------------------------------ inbox

  Future<List<DrainedResult>> _drain() async {
    final List<PendingWatchResult> pending;
    try {
      pending = await _bridge.getPendingResults();
    } catch (e) {
      debugPrint('Wear inbox unavailable: $e');
      return const [];
    }
    if (pending.isEmpty) return const [];

    final parsed = <(PendingWatchResult, WearSessionResult?, String?)>[];
    for (final p in pending) {
      try {
        final doc = jsonDecode(p.json);
        if (doc is! Map) throw const FormatException('result is not a JSON object');
        final r = WearSessionResult.fromJson(doc.cast<String, dynamic>());
        parsed.add((p, r.sessionId == p.sessionId ? r : null, r.sessionId == p.sessionId ? null : 'sessionId mismatch'));
      } catch (e) {
        parsed.add((p, null, e is FormatException ? e.message : '$e'));
      }
    }
    // Spec §5.3: apply in (startedAt, sessionId) order; unreadable ones first.
    parsed.sort((a, b) {
      final ra = a.$2, rb = b.$2;
      if (ra == null || rb == null) {
        if (ra == null && rb == null) return a.$1.sessionId.compareTo(b.$1.sessionId);
        return ra == null ? -1 : 1;
      }
      final c = ra.startedAt.compareTo(rb.startedAt);
      return c != 0 ? c : ra.sessionId.compareTo(rb.sessionId);
    });

    final out = <DrainedResult>[];
    _draining = true;
    try {
      for (final (p, result, parseError) in parsed) {
        final WatchApplyResult applied;
        try {
          applied = result == null
              ? WatchApplyResult(WatchOutcome.rejected, message: parseError)
              : await _recorder.applyWatchResult(result);
        } catch (e) {
          // Transaction rolled back: keep the file, retry on the next sync.
          debugPrint('Applying watch result ${p.sessionId} failed: $e');
          continue;
        }
        try {
          await _bridge.markApplied(p.sessionId, applied.outcome.wire, message: applied.message);
        } catch (e) {
          // The row exists now; the next drain answers `duplicate`.
          debugPrint('markApplied ${p.sessionId} failed: $e');
        }
        out.add(DrainedResult(p.sessionId, applied.outcome, applied.message));
      }
    } finally {
      _draining = false;
    }

    if (out.isNotEmpty) {
      final recordedOnly = out.where((r) => r.outcome == WatchOutcome.recordedOnly).toList();
      final applied = out.where((r) => r.outcome == WatchOutcome.applied).toList();
      if (recordedOnly.isNotEmpty) {
        notice.value = recordedOnly.last.message;
      } else if (applied.isNotEmpty) {
        notice.value = 'Workout from your watch saved. ${applied.last.message ?? ''}'.trim();
      }
      changes.value++;
    }
    return out;
  }

  // ------------------------------------------------------------ publish

  Future<WearWorkoutPayload?> _publish({required bool force}) async {
    try {
      final payload = await buildCurrentPayload();
      final contentKey = jsonEncode(payload.contentJson());
      final status = await _bridge.getStatus();
      if (!force && status.lastContentKey == contentKey) return null;
      final rev = math.max(_now().millisecondsSinceEpoch, (status.lastRev ?? 0) + 1);
      final withRev = payload.withRev(rev);
      await _bridge.publishWorkout(
        json: jsonEncode(withRev.toJson()),
        rev: rev,
        contentKey: contentKey,
        kind: withRev.kind,
        subtitle: withRev.subtitle,
      );
      return withRev;
    } catch (e) {
      debugPrint('Publishing the watch workout failed: $e');
      return null;
    }
  }

  /// The payload for the active plan's next-up slot (rev 0; [_publish] sets it).
  /// - no active plan, or nothing scheduled → `none`;
  /// - the next slot is a test, or the plan is not an interval plan → `gate`
  ///   ("Continue in Konatus on your phone");
  /// - an interval workout → the resolved day with one voice key per step.
  Future<WearWorkoutPayload> buildCurrentPayload() async {
    final state = await _db.getActivePlanState();
    if (state == null) return const WearWorkoutPayload(rev: 0, kind: WearProtocol.kindNone);
    final Plan plan;
    try {
      plan = _planFor(state.planId);
    } catch (_) {
      return const WearWorkoutPayload(rev: 0, kind: WearProtocol.kindNone);
    }
    final slots = (await _db.getPendingSlots()).where((s) => s.planId == plan.id).toList();
    if (slots.isEmpty) {
      return WearWorkoutPayload(rev: 0, kind: WearProtocol.kindNone, planId: plan.id, title: plan.name);
    }
    final slot = slots.first;
    if (plan.kind != PlanKind.runIntervals || slot.kind != 'workout' || slot.week == null) {
      return WearWorkoutPayload(
        rev: 0,
        kind: WearProtocol.kindGate,
        planId: plan.id,
        title: plan.name,
        subtitle: slot.kind == 'workout' ? null : (slot.kind == 'final_test' ? 'Final test' : 'Test day'),
      );
    }
    return buildIntervalPayload(plan, week: slot.week!, day: slot.day ?? 0, column: state.currentColumn, slotId: slot.id) ??
        WearWorkoutPayload(rev: 0, kind: WearProtocol.kindNone, planId: plan.id, title: plan.name);
  }

  /// One interval day as a watch payload. [day] is 0-based (as stored); the
  /// payload carries it 1-based and voice keys use the stored form, exactly
  /// like the phone's own coach (`voiceClipKey`).
  static WearWorkoutPayload? buildIntervalPayload(Plan plan,
      {required int week, required int day, int? column, int? slotId, int rev = 0}) {
    final planDay = plan.planFor(week: week, day: day, column: column);
    if (planDay == null || !planDay.isRunDay) return null;
    final steps = [
      for (final s in planDay.segments)
        WearWorkoutStep(
          index: s.index,
          pace: s.pace,
          durationSec: s.durationSec,
          distanceM: s.distanceM,
          voiceKey: voiceClipKey(planId: plan.id, week: week, day: day, column: planDay.column, stepIndex: s.index),
          notes: s.notes,
        ),
    ];
    return WearWorkoutPayload(
      rev: rev,
      workoutId: '${plan.id}-w${week}d${day + 1}',
      kind: WearProtocol.kindInterval,
      planId: plan.id,
      week: week,
      day: day + 1,
      column: planDay.column ?? 1,
      slotId: slotId,
      title: plan.name,
      subtitle: planDay.title,
      summary: _summary(planDay),
      steps: steps,
    );
  }

  static String _summary(PlanDay day) =>
      '${day.stepCount} ${day.stepCount == 1 ? 'interval' : 'intervals'} · ${day.estimatedMinutes} min';
}
