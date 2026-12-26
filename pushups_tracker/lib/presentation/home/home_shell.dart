import 'package:flutter/material.dart';
import '../../data/database.dart';
import '../../data/plan.dart';
import '../../services/app_settings.dart';
import '../../services/export_service.dart';
import '../../services/notification_service.dart';
import '../../services/plan_activation_service.dart';
import '../../services/progression_service.dart';
import '../../services/reschedule_engine.dart';
import '../../services/session_store.dart';
import '../../services/update_service.dart';
import '../../services/voice_coach.dart';
import '../../services/wear_sync_service.dart';
import '../dashboard/dashboard_screen.dart';
import '../progress/progress_screen.dart';
import '../schedule/schedule_screen.dart';
import '../settings/settings_screen.dart';

/// Three-tab shell (Home · Progress · Schedule). Tabs stay alive in an
/// [IndexedStack]; [_refresh] ticks whenever a tab is shown so each screen can
/// reload its data without being rebuilt from scratch.
class HomeShell extends StatefulWidget {
  final AppDatabase db;
  final Plan plan;
  final ActivePlan activePlan;
  final PlanActivationService planActivation;
  final RescheduleEngine rescheduleEngine;
  final ProgressionService progression;
  final NotificationService notifications;
  final SessionStore sessionStore;
  final AppSettings settings;
  final ExportService exportService;
  final VoiceCoach? voice;
  final UpdateService? updateService;

  /// Konatus Watch sync: reloads the tabs after a watch result was applied
  /// and shows its notice (e.g. saved to history only).
  final WearSyncService? wearSync;

  const HomeShell({
    super.key,
    required this.db,
    required this.plan,
    required this.activePlan,
    required this.planActivation,
    required this.rescheduleEngine,
    required this.progression,
    required this.notifications,
    required this.sessionStore,
    required this.settings,
    required this.exportService,
    this.voice,
    this.updateService,
    this.wearSync,
  });

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final ValueNotifier<int> _refresh = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    widget.wearSync?.changes.addListener(_onWatchSynced);
    // A launch-time sync may have finished before this screen existed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.wearSync?.notice.value != null) _onWatchSynced();
    });
  }

  @override
  void dispose() {
    widget.wearSync?.changes.removeListener(_onWatchSynced);
    _refresh.dispose();
    super.dispose();
  }

  void _onWatchSynced() {
    _refresh.value++;
    final notice = widget.wearSync?.notice.value;
    if (notice == null || !mounted) return;
    widget.wearSync!.notice.value = null;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(notice)));
  }

  void _select(int index) {
    if (index == _index) return;
    setState(() => _index = index);
    _refresh.value++;
  }

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          db: widget.db,
          plan: widget.plan,
          activePlan: widget.activePlan,
          planActivation: widget.planActivation,
          rescheduleEngine: widget.rescheduleEngine,
          settings: widget.settings,
          progression: widget.progression,
          exportService: widget.exportService,
          sessionStore: widget.sessionStore,
          notifications: widget.notifications,
          voice: widget.voice,
          updateService: widget.updateService,
          wearSync: widget.wearSync,
        ),
      ),
    );
    _refresh.value++;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          DashboardScreen(
            db: widget.db,
            plan: widget.plan,
            rescheduleEngine: widget.rescheduleEngine,
            sessionStore: widget.sessionStore,
            progression: widget.progression,
            refresh: _refresh,
            onOpenSettings: _openSettings,
            updateService: widget.updateService,
          ),
          ProgressScreen(
            db: widget.db,
            plans: widget.activePlan.all,
            initialPlanId: widget.plan.id,
            refresh: _refresh,
          ),
          ScheduleScreen(
            db: widget.db,
            rescheduleEngine: widget.rescheduleEngine,
            notifications: widget.notifications,
            refresh: _refresh,
            onSaved: () => _select(0),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.trending_up), label: 'Progress'),
          NavigationDestination(
              icon: Icon(Icons.schedule_outlined), selectedIcon: Icon(Icons.schedule), label: 'Schedule'),
        ],
      ),
    );
  }
}
