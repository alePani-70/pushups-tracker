import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/data/plan_repository.dart';

/// Loads the bundled plans straight from the file system (no asset bundle
/// needed in unit tests). Tests run with the project root as CWD.
Future<PlanRepository> loadPlanRepo() async {
  final repo = PlanRepository();
  await repo.loadAll(loader: (path) => File(path).readAsString());
  return repo;
}

/// The real pushups plan (active default).
Future<Plan> loadPushupsPlan() async => (await loadPlanRepo()).activePlan;

/// The bundled Fifty Pullups plan.
Future<Plan> loadPullupsPlan() async => (await loadPlanRepo()).plan('pullups_50');

/// A column-less, test-less plan (interval kind) that only lives in tests:
/// Week 1 has two days, Week 2 one day. Mixes timed and distance segments.
Plan columnlessTestPlan() => Plan.fromJson({
      'version': 2,
      'id': 'columnless_test',
      'name': 'Column-less Test Plan',
      'kind': 'run_intervals',
      'weeks': [
        {
          'week': 1,
          'days': [
            {
              'notes': 'Warm up first.',
              'steps': [
                {'type': 'segment', 'durationSec': 60, 'pace': 'jog'},
                {'type': 'segment', 'durationSec': 90, 'pace': 'walk'},
                {'type': 'segment', 'durationSec': 60, 'pace': 'jog'},
                {'type': 'segment', 'durationSec': 90, 'pace': 'walk'},
              ],
            },
            {
              'steps': [
                {'type': 'segment', 'distanceM': 400, 'pace': 'run'},
                {'type': 'segment', 'distanceM': 200, 'pace': 'walk', 'notes': 'Easy.'},
              ],
            },
          ],
        },
        {
          'week': 2,
          'days': [
            {
              'steps': [
                {'type': 'segment', 'durationSec': 300, 'pace': 'jog'},
              ],
            },
          ],
        },
      ],
    }, source: 'columnless_test.json');

/// `Plan planFor(planId)` over the bundled plans plus [extra] test plans.
PlanLookup lookupWith(PlanRepository repo, [List<Plan> extra = const []]) {
  final byId = {for (final p in extra) p.id: p};
  return (id) => byId[id] ?? repo.plan(id);
}

/// Swallows calls to the local-notifications plugin so services that cancel
/// or schedule reminders can run in unit tests.
void mockNotificationsChannel() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('dexterous.com/flutter/local_notifications'),
    (call) async => call.method == 'pendingNotificationRequests' ? <Object?>[] : null,
  );
}

AppDatabase memoryDb() => AppDatabase.withExecutor(NativeDatabase.memory());

/// A user with notifications off (so only `cancelAll` hits the plugin).
Future<void> seedUser(AppDatabase db) => db.createUser(const UsersCompanion(
      name: Value('Tester'),
      age: Value(30),
      daysOfWeek: Value('[1,3,5]'),
      timeOfDay: Value('18:00'),
      onboardingComplete: Value(true),
    ));
