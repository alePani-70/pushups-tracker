import 'package:flutter/material.dart';
import '../../data/database.dart';
import '../../data/plan.dart';
import '../../services/notification_service.dart';
import '../../services/plan_activation_service.dart';
import '../../services/reschedule_engine.dart';
import '../plan_picker/plan_picker_screen.dart';
import '../plan_picker/plan_start_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/aurora.dart';

enum _Step { intro, plan }

/// First-run intro: two skippable screens (what the app does → pick a plan).
/// Nothing personal is asked here — name, age, sex, weight and the workout
/// schedule live in Settings → Profile and the Schedule tab, and start with
/// sensible defaults (Mon/Wed/Fri 18:00, reminders off).
///
/// Starting a plan that has an initial max-reps test opens [PlanStartScreen]
/// first (its own "Skip test" is there for anyone who does not want it).
/// The two escape hatches — "Skip for now" and "I'll pick later" — finish
/// immediately with the app's default plan at its first week, Column 1.
class OnboardingScreen extends StatefulWidget {
  final AppDatabase db;
  final ActivePlan activePlan;
  final PlanActivationService planActivation;
  final NotificationService notifications;

  const OnboardingScreen({
    super.key,
    required this.db,
    required this.activePlan,
    required this.planActivation,
    required this.notifications,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const _steps = [_Step.intro, _Step.plan];

  int _step = 0;
  late Plan _plan = widget.activePlan.plan;
  bool _finishing = false;

  void _next() => setState(() => _step++);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) setState(() => _step--);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 12, 0),
                child: Row(
                  children: [
                    for (var i = 0; i < _steps.length; i++)
                      Container(
                        width: i == _step ? 28 : 8,
                        height: 8,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: i == _step ? scheme.primary : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    const Spacer(),
                    TextButton(
                      key: const ValueKey('onboarding-skip'),
                      onPressed: _finishing ? null : () => _finish(_plan, withTest: false),
                      child: const Text('Skip for now'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: _buildStep(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStep() {
    switch (_steps[_step.clamp(0, _steps.length - 1)]) {
      case _Step.intro:
        return _IntroStep(key: const ValueKey('intro'), onNext: _next);
      case _Step.plan:
        return _PlanStep(
          key: const ValueKey('plan'),
          plans: widget.activePlan.all,
          selected: _plan,
          busy: _finishing,
          onSelected: (p) => setState(() => _plan = p),
          onStart: () => _finish(_plan),
          onLater: () => _finish(widget.activePlan.plan, withTest: false),
        );
    }
  }

  Future<void> _finish(Plan plan, {bool withTest = true}) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      // Defaults only; every field is editable later (Settings → Profile,
      // Schedule tab). Reminders stay off so no permission prompt appears
      // before the user has seen the app.
      await widget.db.createUser(UsersCompanion(
        daysOfWeek: Value(RescheduleEngine.encodeDays(const [1, 3, 5])),
        timeOfDay: const Value('18:00'),
        notifEnabled: const Value(false),
        onboardingComplete: const Value(true),
      ));

      if (withTest && plan.initialTest != null) {
        // The plan's own initial test decides the starting column; the screen
        // replaces itself with the dashboard (and offers its own skip).
        if (!mounted) return;
        await Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PlanStartScreen(
              db: widget.db,
              plan: plan,
              activation: widget.planActivation,
              finishRoute: '/dashboard',
              onStarted: (p) => widget.activePlan.select(p.id),
            ),
          ),
        );
        return;
      }

      await widget.planActivation.startPlan(
        plan.id,
        week: plan.firstWeek,
        scheduleFrom: RescheduleEngine.startOfTomorrow(),
      );
      widget.activePlan.select(plan.id);

      if (mounted) Navigator.pushReplacementNamed(context, '/dashboard');
    } catch (e) {
      if (!mounted) return;
      setState(() => _finishing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start program: $e')));
    }
  }
}

class _IntroStep extends StatelessWidget {
  final VoidCallback onNext;
  const _IntroStep({super.key, required this.onNext});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = AppColors.of(context);

    Widget bullet(IconData icon, String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 22, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    Text(body, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ListView(
            children: [
              const SizedBox(height: 16),
              Center(
                child: Container(
                  width: 132,
                  height: 132,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: SweepGradient(colors: [...colors.gradient, colors.gradient.first]),
                  ),
                  padding: const EdgeInsets.all(6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.surface),
                    child: Icon(Icons.directions_run, size: 56, color: scheme.primary),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Text('Your plan,\none session at a time.', style: theme.textTheme.headlineLarge),
              const SizedBox(height: 24),
              bullet(Icons.person_off_outlined, 'No sign-up', 'Everything stays on this device.'),
              bullet(Icons.timer_outlined, 'Guided sessions', 'Sets, rests and run/walk intervals with a built-in timer.'),
              bullet(Icons.notifications_none, 'Reminders', 'Optional — turn them on whenever you like.'),
              const SizedBox(height: 4),
              Text(
                'Check with your doctor before starting any exercise program, and never push beyond safe limits.',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GradientButton(key: const ValueKey('onboarding-continue'), label: 'CONTINUE', onPressed: onNext),
      ],
    );
  }
}

class _PlanStep extends StatelessWidget {
  final List<Plan> plans;
  final Plan selected;
  final bool busy;
  final ValueChanged<Plan> onSelected;
  final VoidCallback onStart;
  final VoidCallback onLater;

  const _PlanStep({
    super.key,
    required this.plans,
    required this.selected,
    required this.busy,
    required this.onSelected,
    required this.onStart,
    required this.onLater,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Choose your plan', style: theme.textTheme.headlineLarge),
        const SizedBox(height: 8),
        Text(
          'You can switch plans later in Settings without losing progress. '
          'Name, age and your workout days are optional — add them any time in Settings → Profile.',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: SingleChildScrollView(
            child: PlanCardGrid(plans: plans, selectedId: selected.id, onSelected: onSelected),
          ),
        ),
        const SizedBox(height: 12),
        GradientButton(
          key: const ValueKey('onboarding-start'),
          label: 'START ${selected.name.toUpperCase()}',
          busy: busy,
          onPressed: onStart,
        ),
        const SizedBox(height: 4),
        Center(
          child: TextButton(
            key: const ValueKey('onboarding-later'),
            onPressed: busy ? null : onLater,
            child: const Text("I'll pick later"),
          ),
        ),
      ],
    );
  }
}
