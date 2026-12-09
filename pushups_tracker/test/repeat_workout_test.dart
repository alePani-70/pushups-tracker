import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/presentation/dashboard/dashboard_screen.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/presentation/widgets/app_settings_scope.dart';
import 'package:pushups_tracker/presentation/workout_session/bloc/workout_bloc.dart';
import 'package:pushups_tracker/presentation/workout_session/workout_session_screen.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';
import 'package:pushups_tracker/services/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

/// Repeat is the complement of skip: after completing (or abandoning) a
/// workout the athlete can choose to do the same day again instead of moving on.
void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late ProgressionService progression;
  late PlanActivationService activation;
  late RescheduleEngine schedule;
  late AppSettings settings;

  setUpAll(() async {
    mockNotificationsChannel();
    planFor = lookupWith(await loadPlanRepo());
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (call) async => false);
    for (final api in ['toggle', 'isEnabled']) {
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$api',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[false]),
      );
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'settings.restEndAlert': false,
      'settings.keepAwake': false,
      'settings.haptics': false,
      'settings.sound': false,
    });
    settings = AppSettings();
    await settings.load();
    db = memoryDb();
    schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
    activation = PlanActivationService(db, planFor, schedule);
    await seedUser(db);
  });

  tearDown(() => db.close());

  Future<WorkoutBloc> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final bloc = WorkoutBloc(
      db,
      planFor('pushups_100'),
      progression,
      SessionStore(),
      NotificationService(),
      settings,
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: BlocProvider.value(
        value: bloc,
        child: WorkoutSessionScreen(settings: settings, plan: planFor('pushups_100')),
      ),
    ));
    return bloc;
  }

  testWidgets('complete dialog no longer offers repeat (it lives on Home)', (tester) async {
    final bloc = await pump(tester);
    bloc.add(const WorkoutStarted(week: 1, day: 0, column: 1));
    await tester.pump();
    await tester.pump();

    final total = bloc.state.workout!.totalSets;
    for (var i = 0; i < total; i++) {
      bloc.add(const StepCompleted());
      await tester.pump();
      await tester.pump();
      if (bloc.state.status == WorkoutBlocStatus.resting) {
        bloc.add(const RestSkipped());
        await tester.pump();
        await tester.pump();
      }
    }

    expect(bloc.state.status, WorkoutBlocStatus.complete);
    expect(find.text('Workout complete! 💪'), findsOneWidget);
    expect(find.text('REPEAT WORKOUT'), findsNothing, reason: 'repeat now lives on Home → Next Up ⋮');
    expect(find.textContaining('Repeat this workout'), findsNothing);
    expect(find.text('SAVE & FINISH'), findsWidgets);
  });

  testWidgets('leaving mid-workout offers REPEAT FROM START', (tester) async {
    final bloc = await pump(tester);
    bloc.add(const WorkoutStarted(week: 1, day: 0, column: 1));
    await tester.pump();
    await tester.pump();
    bloc.add(const RepAdded());
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('Leave workout?'), findsOneWidget);
    expect(find.text('REPEAT FROM START'), findsOneWidget);
    expect(find.text('SAVE & EXIT'), findsOneWidget);
  });

  testWidgets('Home Next Up ⋮ repeats the last completed workout', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await activation.startPlan('pushups_100', week: 1, column: 1, initialTestResult: 8);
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
      column: const Value(1),
      status: const Value('completed'),
      startedAt: Value(DateTime.now().subtract(const Duration(days: 2, hours: 1))),
      finishedAt: Value(DateTime.now().subtract(const Duration(days: 2))),
    ));
    await progression.onWorkoutCompleted(week: 1, day: 0, column: 1);

    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: AppSettingsScope(
        settings: settings,
        child: DashboardScreen(
          db: db,
          plan: planFor('pushups_100'),
          rescheduleEngine: schedule,
          sessionStore: SessionStore(),
          progression: progression,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('next-up-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next-up-menu')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Repeat last workout'), findsOneWidget);

    await tester.tap(find.textContaining('Repeat last workout'));
    await tester.pumpAndSettle();
    expect(find.textContaining('will repeat at your next workout slot'), findsOneWidget);

    final state = (await db.getActivePlanState())!;
    expect((state.currentWeek, state.currentDay), (1, 0), reason: 'the last workout is next again');
  });
}
