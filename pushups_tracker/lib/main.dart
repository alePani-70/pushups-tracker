import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'data/database.dart';
import 'data/plan_repository.dart';
import 'services/app_settings.dart';
import 'services/export_service.dart';
import 'services/notification_service.dart';
import 'services/plan_activation_service.dart';
import 'services/progression_service.dart';
import 'services/reschedule_engine.dart';
import 'services/session_store.dart';
import 'services/update_service.dart';
import 'services/voice_coach.dart';
import 'services/wear_sync_service.dart';
import 'services/workout_recorder.dart';
import 'presentation/home/home_shell.dart';
import 'presentation/onboarding/onboarding_screen.dart';
import 'presentation/theme/app_theme.dart';
import 'presentation/widgets/app_settings_scope.dart';
import 'presentation/test/test_screen.dart';
import 'presentation/workout_session/bloc/workout_bloc.dart';
import 'presentation/workout_session/workout_session_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Portrait only: the screens are designed for it and the workout UI breaks
  // on its side. A landscape layout is a separate future feature.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  final db = AppDatabase();
  final planRepo = PlanRepository();
  await planRepo.loadAll();
  final activePlan = ActivePlan(planRepo);
  await activePlan.syncFrom(db);

  final notifications = NotificationService();
  await notifications.init();

  final settings = AppSettings();
  await settings.load();

  final rescheduleEngine = RescheduleEngine(
      db, notifications, activePlan.planFor,
      units: () => settings.units);
  final progression =
      ProgressionService(db, activePlan.planFor, rescheduleEngine);
  final planActivation =
      PlanActivationService(db, activePlan.planFor, rescheduleEngine);
  final sessionStore = SessionStore();
  final exportService = ExportService(db,
      planName: (id) => planRepo.planOrNull(id)?.name, settings: settings);

  // Konatus Watch (Android only; a no-op bridge elsewhere): publishes the
  // next interval workout and applies results recorded on the watch.
  final wearSync = WearSyncService(
    db,
    activePlan.planFor,
    WorkoutRecorder(db, progression, planFor: activePlan.planFor),
    MethodChannelWearBridge.forPlatform(),
  );
  rescheduleEngine.onRebuilt = wearSync.onScheduleRebuilt;
  wearSync.start();

  final voice = BundledVoiceCoach();
  await voice.init();
  final updateService = UpdateService();

  final user = await db.getUser();
  final hasCompletedOnboarding = user?.onboardingComplete ?? false;

  runApp(PushupsApp(
    db: db,
    activePlan: activePlan,
    planActivation: planActivation,
    rescheduleEngine: rescheduleEngine,
    progression: progression,
    notifications: notifications,
    sessionStore: sessionStore,
    settings: settings,
    exportService: exportService,
    voice: voice,
    updateService: updateService,
    wearSync: wearSync,
    initialRoute: hasCompletedOnboarding ? '/dashboard' : '/onboarding',
  ));
}

class PushupsApp extends StatelessWidget {
  final AppDatabase db;
  final ActivePlan activePlan;
  final PlanActivationService planActivation;
  final RescheduleEngine rescheduleEngine;
  final ProgressionService progression;
  final NotificationService notifications;
  final SessionStore sessionStore;
  final AppSettings settings;
  final ExportService exportService;
  final VoiceCoach voice;
  final UpdateService updateService;
  final WearSyncService? wearSync;
  final String initialRoute;

  const PushupsApp({
    super.key,
    required this.db,
    required this.activePlan,
    required this.planActivation,
    required this.rescheduleEngine,
    required this.progression,
    required this.notifications,
    required this.sessionStore,
    required this.settings,
    required this.exportService,
    required this.voice,
    required this.updateService,
    this.wearSync,
    required this.initialRoute,
  });

  @override
  Widget build(BuildContext context) {
    // The theme chosen in Settings must re-render MaterialApp itself, so the
    // preference is read through a ListenableBuilder above it.
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'Konatus',
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        themeMode: switch (settings.theme) {
          ThemeSetting.system => ThemeMode.system,
          ThemeSetting.light => ThemeMode.light,
          ThemeSetting.dark => ThemeMode.dark,
        },
        initialRoute: initialRoute,
        // Above the Navigator, so every route can read the units preference.
        builder: (context, child) =>
            AppSettingsScope(settings: settings, child: child!),
        // Builders read activePlan.plan when the route is pushed: after a plan
        // switch, pushing /dashboard again renders the newly active plan.
        routes: {
          '/onboarding': (context) => OnboardingScreen(
                db: db,
                activePlan: activePlan,
                planActivation: planActivation,
                notifications: notifications,
              ),
          '/dashboard': (context) => HomeShell(
                db: db,
                plan: activePlan.plan,
                activePlan: activePlan,
                planActivation: planActivation,
                rescheduleEngine: rescheduleEngine,
                progression: progression,
                notifications: notifications,
                sessionStore: sessionStore,
                settings: settings,
                exportService: exportService,
                voice: voice,
                updateService: updateService,
                wearSync: wearSync,
              ),
          '/workout': (context) => BlocProvider(
                create: (_) => WorkoutBloc(db, activePlan.plan, progression,
                    sessionStore, notifications, settings),
                child: WorkoutSessionScreen(
                  settings: settings,
                  exerciseLabel: activePlan.plan.unitNoun,
                  plan: activePlan.plan,
                  voice: voice,
                ),
              ),
          '/test': (context) => TestScreen(
                db: db,
                plan: activePlan.plan,
                progression: progression,
              ),
        },
      ),
    );
  }
}
