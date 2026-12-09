import 'dart:convert';

import 'package:flutter/services.dart';

import 'plan.dart';

/// Loads and holds every bundled training plan (`assets/plans/`).
///
/// The manifest lists the plan files (asset directories are not enumerable at
/// runtime). Each file is parsed and validated eagerly: a broken plan fails
/// at startup, not mid-workout.
class PlanRepository {
  static const String manifestPath = 'assets/plans/manifest.json';
  static const String defaultPlanId = 'pushups_100';

  final Map<String, Plan> _plans = {};

  /// [loader] is injectable for tests (defaults to the asset bundle).
  Future<void> loadAll({Future<String> Function(String path)? loader}) async {
    final load = loader ?? _assetString;
    final manifestRaw = json.decode(await load(manifestPath)) as Map<String, dynamic>;
    final entries = (manifestRaw['plans'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    if (entries.isEmpty) {
      throw const FormatException('Plan manifest: no plans listed');
    }
    _plans.clear();
    for (final e in entries) {
      final file = e['file'] as String?;
      final id = e['id'] as String?;
      if (file == null || id == null) {
        throw const FormatException('Plan manifest: entries need id and file');
      }
      final path = 'assets/plans/$file';
      final doc = json.decode(await load(path)) as Map<String, dynamic>;
      final plan = Plan.fromJson(doc, source: file);
      if (plan.id != id) {
        throw FormatException('Plan manifest: id "$id" does not match file id "${plan.id}"');
      }
      if (_plans.containsKey(plan.id)) {
        throw FormatException('Plan manifest: duplicate plan id "${plan.id}"');
      }
      _plans[plan.id] = plan;
    }
    if (!_plans.containsKey(defaultPlanId)) {
      const msg = 'Plan manifest: default plan "$defaultPlanId" is missing';
      throw const FormatException(msg);
    }
  }

  static Future<String> _assetString(String path) => rootBundle.loadString(path);

  List<Plan> get plans => List.unmodifiable(_plans.values);

  List<String> get planIds => List.unmodifiable(_plans.keys);

  Plan? planOrNull(String id) => _plans[id];

  Plan plan(String id) {
    final p = _plans[id];
    if (p == null) throw ArgumentError('unknown plan "$id"');
    return p;
  }

  /// The default plan (pushups). The user's active plan is tracked by
  /// `ActivePlan` from the `plan_states` table.
  Plan get activePlan => plan(defaultPlanId);
}
