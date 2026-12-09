import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/data/plan_repository.dart';
import 'package:pushups_tracker/domain/routing/routing_engine.dart';
import 'package:pushups_tracker/presentation/onboarding/onboarding_screen.dart';
import 'package:pushups_tracker/presentation/plan_picker/plan_start_screen.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';

import 'helpers.dart';

/// The initial-test start flow: the plan's own max-reps test decides the
/// starting column, the "Skip test" action starts Week 1 Column 1 without a
/// test row, and the first-run onboarding goes through the test.
void main() {
  late AppDatabase db;
  late PlanRepository repo;
  late ActivePlan active;
  late PlanActivationService activation;
  late Plan pushupsPlan;

  setUp(() async {
    mockNotificationsChannel();
    db = memoryDb();
    repo = await loadPlanRepo();
    active = ActivePlan(repo);
    final engine = RescheduleEngine(db, NotificationService(), active.planFor);
    activation = PlanActivationService(db, active.planFor, engine);
    pushupsPlan = repo.activePlan;
  });

  tearDown(() => db.close());

  /// Pumps frames (and lets real async DB work run) until [finder] matches.
  Future<void> waitFor(WidgetTester tester, Finder finder, {String? reason}) async {
    for (var i = 0; i < 120 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(finder, findsOneWidget, reason: reason);
  }

  testWidgets('Skip test starts Week 1 Column 1 and records no test', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await seedUser(db);
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      routes: {'/dashboard': (_) => const Scaffold(body: Text('DASHBOARD'))},
      home: PlanStartScreen(
        db: db,
        plan: pushupsPlan,
        activation: activation,
        finishRoute: '/dashboard',
      ),
    ));

    expect(find.text('Initial Test'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('skip-initial-test')));
    await waitFor(tester, find.text('DASHBOARD'));

    final state = (await tester.runAsync(() => db.getPlanState(pushupsPlan.id)))!;
    expect(state.status, 'active');
    expect(state.currentWeek, pushupsPlan.firstWeek);
    expect(state.currentDay, 0);
    expect(state.currentColumn, 1);
    expect(state.pendingTest, isNull);

    final tests = (await tester.runAsync(() => db.getAllTests(planId: pushupsPlan.id)))!;
    expect(tests, isEmpty);
    final pending = (await tester.runAsync(() => db.getPendingSlots()))!;
    expect(pending, isNotEmpty);
  });

  testWidgets('onboarding runs the initial test and starts at the routed column', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      routes: {'/dashboard': (_) => const Scaffold(body: Text('DASHBOARD'))},
      home: OnboardingScreen(
        db: db,
        activePlan: active,
        planActivation: activation,
        notifications: NotificationService(),
      ),
    ));

    await tester.tap(find.byKey(const ValueKey('onboarding-continue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('onboarding-start')));

    // A strength plan goes through its own test instead of straight to Home.
    await waitFor(tester, find.text('Initial Test'));

    // Three good reps, then finish the test.
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('TAP TO COUNT'));
      await tester.pump();
    }
    await tester.tap(find.text('FINISH TEST'));
    await tester.pumpAndSettle();
    expect(find.text('START PLAN'), findsOneWidget);

    await tester.tap(find.text('START PLAN'));
    await waitFor(tester, find.text('DASHBOARD'));

    const result = 3;
    final route = RoutingEngine(pushupsPlan).routeInitialTest(result);
    final state = (await tester.runAsync(() => db.getPlanState(pushupsPlan.id)))!;
    expect(state.status, 'active');
    expect(state.currentWeek, route.week ?? pushupsPlan.firstWeek);
    expect(state.currentColumn, route.column);

    final tests = (await tester.runAsync(() => db.getAllTests(planId: pushupsPlan.id)))!;
    expect(tests, hasLength(1));
    expect(tests.single.kind, 'initial');
    expect(tests.single.result, result);
    expect(active.id, pushupsPlan.id);
  });
}
