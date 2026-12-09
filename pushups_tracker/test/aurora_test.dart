import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan_repository.dart';
import 'package:pushups_tracker/presentation/onboarding/onboarding_screen.dart';
import 'package:pushups_tracker/presentation/program/program_screen.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/presentation/widgets/aurora.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';

import 'helpers.dart';

const _c25k = 'couch_to_5k';

void main() {
  late PlanRepository repo;

  setUpAll(() async {
    mockNotificationsChannel();
    repo = await loadPlanRepo();
  });

  group('Aurora theme', () {
    test('dark and light schemes are hand-mapped to the approved tokens', () {
      final dark = buildDarkTheme();
      final light = buildLightTheme();
      expect(dark.colorScheme.primary, const Color(0xFF5CD6F5));
      expect(dark.colorScheme.secondary, const Color(0xFFA996FF));
      expect(dark.colorScheme.tertiary, const Color(0xFF7DF2CF));
      expect(dark.colorScheme.surface, const Color(0xFF0A0E14));
      expect(light.colorScheme.primary, const Color(0xFF0A7598));
      expect(light.colorScheme.surface, const Color(0xFFF6F8FB));
    });

    test('AppColors extension carries the violet → cyan → mint ramp in both brightnesses', () {
      for (final theme in [buildDarkTheme(), buildLightTheme()]) {
        final colors = theme.extension<AppColors>()!;
        expect(colors.gradient, hasLength(3));
        expect(AppColors.gradientStops, [0.0, 0.55, 1.0]);
      }
      expect(AppColors.dark.gradient.first, const Color(0xFF8B6CFF));
      expect(AppColors.light.gradient.last, const Color(0xFF087F66));
    });
  });

  group('PlanDay short description', () {
    test('run days never print their segments', () {
      final w1 = repo.plan(_c25k).planFor(week: 1, day: 0)!;
      expect(w1.shortDescription, 'Walk/jog intervals');
      expect(w1.metaLine, '18 segments · ~34 min');
      expect(w1.shortDescription, isNot(contains('walk ·')));

      final w12 = repo.plan(_c25k).planFor(week: 12, day: 2)!;
      expect(w12.shortDescription, 'Distance jog');
    });

    test('strength days keep their compact set string', () {
      final day = repo.activePlan.planFor(week: 1, day: 0, column: 1)!;
      expect(day.shortDescription, day.summary);
      expect(day.metaLine, startsWith('Rest '));
    });
  });

  group('Plan browser + workout detail', () {
    Future<void> bigView(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('day cards show one short description + meta, tapping opens the detail', (tester) async {
      await bigView(tester);
      await tester.pumpWidget(MaterialApp(theme: buildDarkTheme(), home: ProgramScreen(plan: repo.plan(_c25k))));

      expect(find.text('Walk/jog intervals'), findsNWidgets(3)); // 3 days in week 1
      expect(find.text('18 segments · ~34 min'), findsNWidgets(3));
      expect(find.textContaining('1:00 jog'), findsNothing); // no segment blob in the list
      expect(find.textContaining('5:00 walk'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('day-card-1-0')));
      await tester.pumpAndSettle();

      // Detail: overview strip, per-segment rows with end times, coach note,
      // and the disabled Start with its reason.
      expect(find.byKey(const ValueKey('run-overview-strip')), findsOneWidget);
      expect(find.text('ENDS AT'), findsOneWidget);
      expect(find.byKey(const ValueKey('coach-note')), findsOneWidget);
      expect(find.byKey(const ValueKey('start-workout-disabled')), findsOneWidget);
      expect(find.text('Workouts are started from Home when they come up in your schedule.'), findsOneWidget);
    });

    for (final dark in [true, false]) {
      testWidgets('list and detail lay out at 390x844 without overflow (${dark ? 'dark' : 'light'})', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: dark ? buildDarkTheme() : buildLightTheme(),
          home: ProgramScreen(plan: repo.plan(_c25k)),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const ValueKey('day-card-1-0')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('start-workout-disabled')), findsOneWidget);
      });
    }

    testWidgets('GradientButton is inert when disabled', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: Column(children: [
            const GradientButton(label: 'OFF'),
            GradientButton(label: 'ON', onPressed: () => taps++),
          ]),
        ),
      ));
      await tester.tap(find.text('OFF'));
      await tester.tap(find.text('ON'));
      expect(taps, 1);
    });
  });

  group('Onboarding (skippable, no personal data)', () {
    late AppDatabase db;
    late ActivePlan activePlan;
    late PlanActivationService activation;

    setUp(() {
      db = memoryDb();
      activePlan = ActivePlan(repo);
      final engine = RescheduleEngine(db, NotificationService(), activePlan.planFor);
      activation = PlanActivationService(db, activePlan.planFor, engine);
    });

    tearDown(() => db.close());

    Future<void> pumpOnboarding(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844); // real phone size: overflows fail the test
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildDarkTheme(),
        routes: {'/dashboard': (_) => const Scaffold(body: Text('DASHBOARD'))},
        home: OnboardingScreen(
          db: db,
          activePlan: activePlan,
          planActivation: activation,
          notifications: NotificationService(),
        ),
      ));
    }

    Future<void> untilDashboard(WidgetTester tester) async {
      for (var i = 0; i < 100 && find.text('DASHBOARD').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(find.text('DASHBOARD'), findsOneWidget);
    }

    testWidgets('no field asks for name, age, sex or weight; Skip is on both steps', (tester) async {
      await pumpOnboarding(tester);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byKey(const ValueKey('onboarding-skip')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding-continue')));
      await tester.pumpAndSettle();

      expect(find.text('Choose your plan'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byKey(const ValueKey('onboarding-skip')), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-later')), findsOneWidget);
    });

    testWidgets('Skip for now creates a default user and starts the default plan', (tester) async {
      await pumpOnboarding(tester);
      await tester.tap(find.byKey(const ValueKey('onboarding-skip')));
      await untilDashboard(tester);

      final user = (await tester.runAsync(() => db.getUser()))!;
      expect(user.onboardingComplete, isTrue);
      expect(user.name, '');
      expect(user.age, isNull);
      expect(user.weightKg, isNull);
      expect(user.daysOfWeek, '[1,3,5]');
      expect(user.timeOfDay, '18:00');
      expect(user.notifEnabled, isFalse); // no permission prompt before first use

      final state = (await tester.runAsync(() => db.getActivePlanState()))!;
      expect(state.planId, PlanRepository.defaultPlanId);
      expect(state.currentWeek, activePlan.plan.firstWeek);
      final pending = (await tester.runAsync(() => db.getPendingSlots()))!;
      expect(pending, isNotEmpty);
    });

    testWidgets('picking a plan on step 2 starts that plan', (tester) async {
      await pumpOnboarding(tester);
      await tester.tap(find.byKey(const ValueKey('onboarding-continue')));
      await tester.pumpAndSettle();

      final c25kCard = find.byKey(const ValueKey('plan-card-$_c25k'));
      await tester.ensureVisible(c25kCard); // below the fold on a phone: it scrolls
      await tester.pumpAndSettle();
      await tester.tap(c25kCard);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('onboarding-start')));
      await untilDashboard(tester);

      final state = (await tester.runAsync(() => db.getActivePlanState()))!;
      expect(state.planId, _c25k);
      expect(activePlan.id, _c25k);
    });
  });
}
