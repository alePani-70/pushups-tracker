import 'dart:async';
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
import 'package:pushups_tracker/services/voice_coach.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

class FakeVoice implements VoiceCoach {
  final List<String> steps = [];
  final List<int> rests = [];
  int completes = 0;
  int previews = 0;
  int stops = 0;
  bool enabled = true;

  @override
  String get label => 'Fake';

  @override
  String get locale => 'es';

  @override
  bool get ready => true;

  @override
  Future<void> announceStep({
    required String planId,
    required int week,
    required int day,
    required int? column,
    required int stepIndex,
  }) async {
    if (enabled) steps.add('$planId|$week|$day|$column|$stepIndex');
  }

  @override
  Future<void> announceRest(int seconds) async {
    if (enabled) rests.add(seconds);
  }

  @override
  Future<void> announceComplete() async {
    if (enabled) completes++;
  }

  @override
  Future<void> preview() async => previews++;

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> dispose() async {}
}

void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late ProgressionService progression;
  late AppSettings settings;
  late FakeVoice voice;
  late DateTime now;
  final t0 = DateTime(2026, 12, 9, 7);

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
      'settings.restEndAlert': false, // no zoned notifications in widget tests
      'settings.keepAwake': false,
      'settings.haptics': false,
      'settings.sound': false,
    });
    settings = AppSettings();
    await settings.load();
    db = memoryDb();
    final schedule = RescheduleEngine(db, NotificationService(), planFor);
    progression = ProgressionService(db, planFor, schedule);
    voice = FakeVoice();
    now = t0;
  });

  tearDown(() => db.close());

  WorkoutBloc blocFor(String planId) => WorkoutBloc(
        db,
        planFor(planId),
        progression,
        SessionStore(),
        NotificationService(),
        settings,
        clock: () => now,
      );

  Future<WorkoutBloc> pump(WidgetTester tester, String planId) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final bloc = blocFor(planId);
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: BlocProvider.value(
        value: bloc,
        child: WorkoutSessionScreen(settings: settings, plan: planFor(planId), voice: voice),
      ),
    ));
    return bloc;
  }

  Future<void> settle(WidgetTester tester, WorkoutBloc bloc, WorkoutEvent event) async {
    bloc.add(event);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('strength session announces the set, the rest and the next set', (tester) async {
    final bloc = await pump(tester, 'pushups_100');
    addTearDown(bloc.close);

    await settle(tester, bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
    expect(voice.steps, ['pushups_100|1|0|1|0']);

    await tester.tap(find.text('TAP FOR REP'));
    await tester.pump();
    await tester.tap(find.text('SET DONE'));
    await tester.pump();
    await tester.pump();
    expect(voice.rests, [60], reason: 'week 1 day 1 rests 60 s');

    await settle(tester, bloc, const RestSkipped());
    expect(voice.steps.last, 'pushups_100|1|0|1|1');
    expect(voice.steps.length, 2);

    await settle(tester, bloc, const StepSelected(4));
    await settle(tester, bloc, const SetCompleted());
    expect(voice.completes, 1);
  });

  testWidgets('coach stays silent when the setting is off', (tester) async {
    await settings.setVoiceAnnouncements(false);
    final bloc = await pump(tester, 'pushups_100');
    addTearDown(bloc.close);

    await settle(tester, bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
    expect(voice.steps, isEmpty);
    expect(voice.rests, isEmpty);
  });

  testWidgets('run session announces a segment only when its clock starts', (tester) async {
    final bloc = await pump(tester, 'couch_to_5k');

    await settle(tester, bloc, const WorkoutStarted(week: 1, day: 0, column: 1));
    expect(voice.steps, isEmpty, reason: 'overview, no segment running yet');

    await tester.tap(find.byKey(const ValueKey('run-start')));
    await tester.pump();
    await tester.pump();
    expect(voice.steps, ['couch_to_5k|1|0|0|0']);

    now = t0.add(const Duration(seconds: 300));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Segment 2 of 18'), findsOneWidget);
    expect(voice.steps.last, 'couch_to_5k|1|0|0|1');
    expect(voice.steps.length, 2);

    await tester.pumpWidget(const SizedBox());
    unawaited(bloc.close());
    await tester.pump();
  });
}
