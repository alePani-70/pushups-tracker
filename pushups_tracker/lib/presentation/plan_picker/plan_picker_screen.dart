import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/plan.dart';
import '../../services/plan_activation_service.dart';
import 'plan_start_screen.dart';

IconData planKindIcon(PlanKind kind) => switch (kind) {
      PlanKind.strengthSets => Icons.fitness_center,
      PlanKind.runIntervals => Icons.directions_run,
    };

/// Grid of plan cards: name, kind icon, short description, status badge.
/// Used by onboarding step 0 and by [PlanPickerScreen].
class PlanCardGrid extends StatelessWidget {
  final List<Plan> plans;
  final String? selectedId;

  /// plan id → state (missing = never started).
  final Map<String, PlanState> states;
  final ValueChanged<Plan> onSelected;

  const PlanCardGrid({
    super.key,
    required this.plans,
    required this.onSelected,
    this.selectedId,
    this.states = const {},
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520 ? 2 : 1;
        final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final plan in plans)
              SizedBox(
                width: width,
                child: _PlanCard(
                  plan: plan,
                  state: states[plan.id],
                  selected: plan.id == selectedId,
                  onTap: () => onSelected(plan),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PlanCard extends StatelessWidget {
  final Plan plan;
  final PlanState? state;
  final bool selected;
  final VoidCallback onTap;

  const _PlanCard({required this.plan, required this.state, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = state?.status;
    final (String? badge, Color? badgeColor) = switch (status) {
      'active' => ('ACTIVE', scheme.primary),
      'paused' when state?.currentWeek != null => (
          'PAUSED · ${PlanActivationService.positionLabel(state!)}',
          scheme.tertiary
        ),
      'completed' => ('COMPLETED', scheme.secondary),
      _ => (null, null),
    };

    return Card(
      key: ValueKey('plan-card-${plan.id}'),
      color: selected ? scheme.primaryContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: scheme.secondaryContainer,
                child: Icon(planKindIcon(plan.kind), color: scheme.onSecondaryContainer),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(plan.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                    if (badge != null) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: badgeColor!.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(badge,
                            style: theme.textTheme.labelSmall?.copyWith(color: badgeColor, letterSpacing: 0.8)),
                      ),
                    ],
                    if (plan.description.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(plan.description, style: theme.textTheme.bodySmall),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      '${plan.weekNumbers.length} weeks · ${plan.totalWorkoutDays} workouts'
                      '${plan.initialTest != null ? ' · starts with a max-reps test' : ''}',
                      style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings → "Switch plan". One plan is active at a time (spec §4.2):
/// switching pauses the current plan and skips its pending slots; a paused
/// plan offers "resume where you left off" (default) or a restart.
class PlanPickerScreen extends StatefulWidget {
  final AppDatabase db;
  final ActivePlan activePlan;
  final PlanActivationService activation;

  const PlanPickerScreen({
    super.key,
    required this.db,
    required this.activePlan,
    required this.activation,
  });

  @override
  State<PlanPickerScreen> createState() => _PlanPickerScreenState();
}

class _PlanPickerScreenState extends State<PlanPickerScreen> {
  Map<String, PlanState> _states = const {};
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await widget.db.getAllPlanStates();
    if (!mounted) return;
    setState(() {
      _states = {for (final r in rows) r.planId: r};
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _states.values.where((s) => s.status == 'active').firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Switch plan')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AbsorbPointer(
              absorbing: _busy,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'One plan is active at a time. Switching pauses your current plan — '
                    'its position is kept and you can resume it later.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  PlanCardGrid(
                    plans: widget.activePlan.all,
                    states: _states,
                    selectedId: active?.planId,
                    onSelected: _choose,
                  ),
                  if (_busy)
                    const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                ],
              ),
            ),
    );
  }

  Future<void> _choose(Plan plan) async {
    final state = _states[plan.id];
    final entry = PlanActivationService.entryFor(state);
    final messenger = ScaffoldMessenger.of(context);
    if (entry == PlanEntry.active) {
      messenger.showSnackBar(SnackBar(content: Text('${plan.name} is already your active plan')));
      return;
    }

    final current = _states.values.where((s) => s.status == 'active').firstOrNull;
    final currentPlan = current == null ? null : widget.activePlan.planFor(current.planId);
    final pauseNote = current == null || currentPlan == null
        ? ''
        : '${currentPlan.name} will be paused at ${PlanActivationService.positionLabel(current)}. '
            'Its upcoming sessions are skipped; you can resume it any time.\n\n';

    final String? choice;
    if (entry == PlanEntry.resumable) {
      choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Resume ${plan.name}?'),
          content: Text('${pauseNote}Pick up where you left off, or start the plan over from its beginning.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
            TextButton(onPressed: () => Navigator.pop(ctx, 'restart'), child: const Text('RESTART')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'resume'),
              child: Text('RESUME (${PlanActivationService.positionLabel(state!).toUpperCase()})'),
            ),
          ],
        ),
      );
    } else {
      choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Start ${plan.name}?'),
          content: Text(
              '$pauseNote${plan.initialTest != null ? 'You start with a max-reps test that sets your starting column.' : 'You start at Week ${plan.firstWeek}, Day 1.'}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'restart'), child: const Text('START')),
          ],
        ),
      );
    }
    if (choice == null || !mounted) return;

    setState(() => _busy = true);
    try {
      var activated = false;
      if (choice == 'resume') {
        await widget.activation.resumePlan(plan.id);
        activated = true;
      } else if (plan.initialTest != null) {
        activated = await Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => PlanStartScreen(db: widget.db, plan: plan, activation: widget.activation),
              ),
            ) ??
            false;
      } else {
        await widget.activation.startPlan(plan.id, week: plan.firstWeek);
        activated = true;
      }
      if (!activated || !mounted) return;
      widget.activePlan.select(plan.id);
      Navigator.of(context).pushNamedAndRemoveUntil('/dashboard', (_) => false);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not switch plan: $e')));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }
}
