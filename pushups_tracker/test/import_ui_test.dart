import 'dart:convert';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan_repository.dart';
import 'package:pushups_tracker/presentation/settings/settings_screen.dart';
import 'package:pushups_tracker/presentation/theme/app_theme.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:pushups_tracker/services/export_service.dart';
import 'package:pushups_tracker/services/notification_service.dart';
import 'package:pushups_tracker/services/plan_activation_service.dart';
import 'package:pushups_tracker/services/progression_service.dart';
import 'package:pushups_tracker/services/reschedule_engine.dart';
import 'package:pushups_tracker/services/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

/// An XFile whose content is already in memory (no disk or platform channel).
class _MemoryXFile extends XFile {
  _MemoryXFile(this.body) : super('/memory/konatus_backup.json');
  final String body;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async => body;
}

class _FakeFileSelector extends FileSelectorPlatform {
  XFile? next;
  int calls = 0;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls++;
    return next;
  }
}

const pushups = 'pushups_100';
const pullups = 'pullups_50';
const c25k = 'couch_to_5k';

Future<void> seedBackupSource(AppDatabase db) async {
  await db.createUser(const UsersCompanion(
    name: Value('Imported Ale'),
    daysOfWeek: Value('[1,3,5]'),
    timeOfDay: Value('19:00'),
    onboardingComplete: Value(true),
  ));
  await db.upsertPlanState(const PlanStatesCompanion(
    planId: Value(pushups),
    status: Value('paused'),
    currentWeek: Value(4),
    currentDay: Value(0),
    currentColumn: Value(2),
  ));
  await db.upsertPlanState(const PlanStatesCompanion(
    planId: Value(pullups),
    status: Value('completed'),
    currentWeek: Value(6),
    currentDay: Value(2),
    currentColumn: Value(3),
  ));
  await db.upsertPlanState(const PlanStatesCompanion(
    planId: Value(c25k),
    status: Value('active'),
    currentWeek: Value(2),
    currentDay: Value(1),
  ));
  final slotId = await db.insertSlot(ScheduledSlotsCompanion(
    planId: const Value(pushups),
    dueAt: Value(DateTime(2026, 11, 2, 18)),
    week: const Value(3),
    day: const Value(0),
    kind: const Value('workout'),
    status: const Value('done'),
  ));
  final workoutId = await db.insertWorkout(WorkoutsCompanion(
    scheduledSlotId: Value(slotId),
    planId: const Value(pushups),
    week: const Value(3),
    day: const Value(0),
    column: const Value(2),
    status: const Value('completed'),
    startedAt: Value(DateTime(2026, 11, 2, 18)),
    finishedAt: Value(DateTime(2026, 11, 2, 18, 25)),
  ));
  await db.insertStep(WorkoutStepsCompanion(
    workoutId: Value(workoutId),
    stepIndex: const Value(0),
    prescribed: const Value(12),
    performed: const Value(12),
  ));
  await db.insertTest(const TestsCompanion(
      planId: Value(pushups), kind: Value('initial'), result: Value(14)));
}

void main() {
  late PlanRepository repo;
  late String Function(String) planName;

  setUpAll(() async {
    mockNotificationsChannel();
    repo = await loadPlanRepo();
    planName = (id) => repo.planOrNull(id)?.name ?? '';
  });

  testWidgets('Settings → Import backup (JSON): confirm, replace, land on the fresh home',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = memoryDb();
    addTearDown(() => tester.runAsync(db.close));

    // What the phone has right now (to be replaced).
    await tester.runAsync(() async {
      await db.createUser(const UsersCompanion(
        name: Value('Old User'),
        daysOfWeek: Value('[1]'),
        timeOfDay: Value('08:00'),
        onboardingComplete: Value(true),
      ));
    });

    // What the backup file contains.
    final source = memoryDb();
    addTearDown(() => tester.runAsync(source.close));
    late String backupJson;
    await tester.runAsync(() async {
      await seedBackupSource(source);
      backupJson = jsonEncode(await ExportService(source, planName: planName).buildBackup());
    });

    final settings = AppSettings();
    await tester.runAsync(() => settings.load());
    final activePlan = ActivePlan(repo);
    await tester.runAsync(() => activePlan.syncFrom(db));
    final notifications = NotificationService();
    final reschedule = RescheduleEngine(db, notifications, activePlan.planFor,
        units: () => settings.units);
    final progression = ProgressionService(db, activePlan.planFor, reschedule);
    final activation = PlanActivationService(db, activePlan.planFor, reschedule);
    final exportService = ExportService(db, planName: planName, settings: settings);
    final sessionStore = SessionStore();

    final picker = _FakeFileSelector()..next = _MemoryXFile(backupJson);
    FileSelectorPlatform.instance = picker;

    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      initialRoute: '/settings',
      routes: {
        '/settings': (_) => SettingsScreen(
              db: db,
              plan: activePlan.plan,
              activePlan: activePlan,
              planActivation: activation,
              rescheduleEngine: reschedule,
              settings: settings,
              progression: progression,
              exportService: exportService,
              sessionStore: sessionStore,
              notifications: notifications,
            ),
        '/dashboard': (_) => const Text('HOME DASHBOARD'),
        '/onboarding': (_) => const Text('ONBOARDING'),
      },
    ));
    await tester.pumpAndSettle();

    Future<void> openImport() async {
      final tile = find.byKey(const ValueKey('settings-import-json'));
      await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    // Cancel keeps the current data.
    await openImport();
    expect(find.text('Import backup?'), findsOneWidget);
    expect(find.textContaining('3 programs · 1 profile · 1 workout · 1 step · 1 test'), findsOneWidget);
    expect(find.textContaining('Couch to 5K'), findsOneWidget);
    expect(find.textContaining('REPLACES everything'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(find.text('Import backup?'), findsNothing);
    expect((await tester.runAsync(db.getUser))?.name, 'Old User');

    // Confirming replaces everything and lands on the fresh home route.
    await openImport();
    await tester.tap(find.text('REPLACE MY DATA'));
    await tester.pumpAndSettle();

    expect(find.text('Import backup?'), findsNothing);
    expect(find.text('HOME DASHBOARD'), findsOneWidget);
    final user = await tester.runAsync(db.getUser);
    expect(user?.name, 'Imported Ale');
    expect(activePlan.id, c25k);
    final states = await tester.runAsync(db.getAllPlanStates);
    expect(states!.map((s) => (s.planId, s.status)).toSet(), {
      (pushups, 'paused'),
      (pullups, 'completed'),
      (c25k, 'active'),
    });
    expect(await tester.runAsync(db.getTotalPushups), 12);
    expect(await tester.runAsync(db.getAllTests), hasLength(1));
    // Picker offered only JSON documents.
    expect(picker.calls, 2);
  });

  testWidgets('Import backup (JSON) with a file that is not a backup shows the error and keeps data',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = memoryDb();
    addTearDown(() => tester.runAsync(db.close));
    await tester.runAsync(() => db.createUser(const UsersCompanion(
      name: Value('Old User'), daysOfWeek: Value('[1]'), timeOfDay: Value('08:00'),
      onboardingComplete: Value(true))));

    final settings = AppSettings();
    await tester.runAsync(settings.load);
    final activePlan = ActivePlan(repo);
    await tester.runAsync(() => activePlan.syncFrom(db));
    final notifications = NotificationService();
    final reschedule = RescheduleEngine(db, notifications, activePlan.planFor,
        units: () => settings.units);

    FileSelectorPlatform.instance = _FakeFileSelector()..next = _MemoryXFile('{"app":"not_konatus"}');

    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      initialRoute: '/settings',
      routes: {
        '/settings': (_) => SettingsScreen(
              db: db,
              plan: activePlan.plan,
              activePlan: activePlan,
              planActivation: PlanActivationService(db, activePlan.planFor, reschedule),
              rescheduleEngine: reschedule,
              settings: settings,
              progression: ProgressionService(db, activePlan.planFor, reschedule),
              exportService: ExportService(db, planName: planName, settings: settings),
              sessionStore: SessionStore(),
              notifications: notifications,
            ),
        '/dashboard': (_) => const Text('HOME DASHBOARD'),
        '/onboarding': (_) => const Text('ONBOARDING'),
      },
    ));
    await tester.pumpAndSettle();

    final tile = find.byKey(const ValueKey('settings-import-json'));
    await tester.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.text('Import backup?'), findsNothing);
    expect(find.textContaining('not a Konatus backup'), findsOneWidget); // snackbar
    expect((await tester.runAsync(db.getUser))?.name, 'Old User');
    expect(find.text('HOME DASHBOARD'), findsNothing);
  });

  testWidgets('Settings exposes both JSON backup tiles', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = memoryDb();
    addTearDown(() => tester.runAsync(db.close));
    final settings = AppSettings();
    await tester.runAsync(settings.load);
    final activePlan = ActivePlan(repo);
    final notifications = NotificationService();
    final reschedule = RescheduleEngine(db, notifications, activePlan.planFor,
        units: () => settings.units);

    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: SettingsScreen(
        db: db,
        plan: activePlan.plan,
        activePlan: activePlan,
        planActivation: PlanActivationService(db, activePlan.planFor, reschedule),
        rescheduleEngine: reschedule,
        settings: settings,
        progression: ProgressionService(db, activePlan.planFor, reschedule),
        exportService: ExportService(db, planName: planName, settings: settings),
        sessionStore: SessionStore(),
        notifications: notifications,
      ),
    ));
    await tester.pumpAndSettle();

    final exportTile = find.byKey(const ValueKey('settings-export-json'));
    await tester.scrollUntilVisible(exportTile, 300, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(find.text('Export backup (JSON)'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-import-json')), findsOneWidget);
    expect(find.text('Import backup (JSON)'), findsOneWidget);
  });
}
