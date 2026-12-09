import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/presentation/workout_session/bloc/workout_bloc.dart';
import 'package:pushups_tracker/presentation/workout_session/workout_session_screen.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/notification_service.dart';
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
    final schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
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

  testWidgets('complete dialog offers REPEAT WORKOUT next to SAVE & FINISH', (tester) async {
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
    expect(find.text('REPEAT WORKOUT'), findsOneWidget);
    expect(find.text('SAVE & FINISH'), findsWidgets);
    expect(find.textContaining('Repeat this workout'), findsOneWidget);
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
}
