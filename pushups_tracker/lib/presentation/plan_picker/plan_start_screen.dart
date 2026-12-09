import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/plan.dart';
import '../../domain/routing/routing_engine.dart';
import '../../services/plan_activation_service.dart';
import '../../services/reschedule_engine.dart';
import '../widgets/initial_test_summary.dart';
import '../widgets/rep_counter.dart';

/// Start flow of a plan that has an initial test: the plan's own initial
/// max-reps test, then the summary. Nothing changes until the user confirms;
/// then the plan is activated (the old one paused) and the screen pops with
/// `true`.
///
/// [finishRoute], when set, replaces this screen with that named route instead
/// of popping — the first-run onboarding pushes it with `'/dashboard'` so a
/// clean install runs the test before the first workout.
class PlanStartScreen extends StatefulWidget {
  final AppDatabase db;
  final Plan plan;
  final PlanActivationService activation;
  final String? finishRoute;

  /// Called after the plan was activated (onboarding uses it to select the
  /// plan on [ActivePlan] before the dashboard rebuilds).
  final void Function(Plan plan)? onStarted;

  const PlanStartScreen({
    super.key,
    required this.db,
    required this.plan,
    required this.activation,
    this.finishRoute,
    this.onStarted,
  });

  @override
  State<PlanStartScreen> createState() => _PlanStartScreenState();
}

class _PlanStartScreenState extends State<PlanStartScreen> {
  int? _result;
  User? _user;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.db.getUser().then((u) {
      if (mounted) setState(() => _user = u);
    });
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    return PopScope(
      canPop: widget.finishRoute == null && _result == null && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) setState(() => _result = null);
      },
      child: Scaffold(
        appBar: widget.finishRoute == null ? AppBar(title: Text(plan.name)) : null,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _result == null
                ? Column(
                    children: [
                      Expanded(
                        child: RepCounter(
                          title: 'Initial Test',
                          instruction: plan.initialTest?['instruction'] as String? ??
                              'Do as many good-form ${plan.unitNoun} as you can in one go.',
                          unitLabel: plan.unitNoun,
                          onFinish: (n) => setState(() => _result = n),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('skip-initial-test'),
                        onPressed: _busy ? null : _skip,
                        child: const Text('Skip test — start at Week 1, Column 1'),
                      ),
                    ],
                  )
                : InitialTestSummary(
                    plan: plan,
                    name: _user?.name ?? '',
                    age: _user?.age,
                    testResult: _result,
                    busy: _busy,
                    finishLabel: 'START PLAN',
                    onFinish: _start,
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _start() async {
    final result = _result;
    if (result == null || _busy) return;
    setState(() => _busy = true);
    try {
      final route = RoutingEngine(widget.plan).routeInitialTest(result);
      await widget.activation.startPlan(
        widget.plan.id,
        week: route.week ?? widget.plan.firstWeek,
        column: route.column,
        initialTestResult: result,
        // Two rest days after the initial test before the first workout.
        scheduleFrom: RescheduleEngine.startOfDay(DateTime.now().add(const Duration(days: 2))),
      );
      _finishNavigation();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start plan: $e')));
    }
  }

  /// Start the plan at its first week, Column 1, without recording a test.
  Future<void> _skip() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.activation.startPlan(
        widget.plan.id,
        week: widget.plan.firstWeek,
        column: 1,
        scheduleFrom: RescheduleEngine.startOfTomorrow(),
      );
      _finishNavigation();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start plan: $e')));
    }
  }

  /// Leaves the flow: replaces itself with [PlanStartScreen.finishRoute] when
  /// one was given (onboarding), otherwise pops with `true` (plan picker).
  void _finishNavigation() {
    if (!mounted) return;
    widget.onStarted?.call(widget.plan);
    final route = widget.finishRoute;
    if (route == null) {
      Navigator.pop(context, true);
    } else {
      Navigator.pushReplacementNamed(context, route);
    }
  }
}
