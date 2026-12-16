import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/domain/models/plan_day.dart';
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

class SpyVoice implements VoiceCoach {
  final List<int> steps = [];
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
    steps.add(stepIndex);
  }

  @override
  Future<void> announceRest(int seconds) async {}
  @override
  Future<void> announceComplete() async {}
  @override
  Future<void> preview() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  late PlanLookup planFor;
  late AppDatabase db;
  late ProgressionService progression;
  late AppSettings settings;
  late SpyVoice voice;
  var now = DateTime(2026, 12, 16, 7);

  setUpAll(() async {
    mockNotificationsChannel();
    planFor = lookupWith(await loadPlanRepo());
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
    progression = ProgressionService(db, planFor, RescheduleEngine(db, NotificationService(), planFor));
    voice = SpyVoice();
    now = DateTime(2026, 12, 16, 7);
  });

  tearDown(() => db.close());

  testWidgets('a run session announces every one of its 18 segments', (tester) async {
    final bloc = WorkoutBloc(db, planFor('couch_to_5k'), progression, SessionStore(), NotificationService(),
        settings,
        clock: () => now);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: BlocProvider.value(
        value: bloc,
        child: WorkoutSessionScreen(settings: settings, plan: planFor('couch_to_5k'), voice: voice),
      ),
    ));
    bloc.add(const WorkoutStarted(week: 1, day: 0, column: 1));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('run-start')));
    await tester.pump();
    await tester.pump();
    expect(voice.steps, [0]);

    final day = planFor('couch_to_5k').planFor(week: 1, day: 0)!;
    for (var i = 1; i < day.steps.length; i++) {
      // Jump just past the running segment and let one tick catch up.
      final prev = day.steps[i - 1];
      now = now.add(Duration(seconds: (prev is RunSegmentStep ? prev.durationSec : null) ?? 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    expect(voice.steps, List.generate(day.steps.length, (i) => i));
    await tester.pumpWidget(const SizedBox());
    unawaited(bloc.close());
    await tester.pump();
  });
}
