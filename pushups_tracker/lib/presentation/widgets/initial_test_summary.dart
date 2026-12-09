import 'package:flutter/material.dart';

import '../../data/plan.dart';
import '../../domain/routing/routing_engine.dart';
import '../program/program_screen.dart';
import 'workout_plan_card.dart';

/// Start-of-plan summary: initial-test result with its rank (strength plans),
/// the starting position and the first workout. Shared by onboarding and the
/// "switch plan" start flow.
class InitialTestSummary extends StatelessWidget {
  final Plan plan;
  final String name;
  final int? age;

  /// Initial max-reps result; null for plans without an initial test.
  final int? testResult;
  final bool busy;
  final String finishLabel;
  final VoidCallback onFinish;

  const InitialTestSummary({
    super.key,
    required this.plan,
    required this.name,
    required this.age,
    required this.testResult,
    required this.busy,
    required this.onFinish,
    this.finishLabel = 'START PROGRAM',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final route = RoutingEngine(plan).routeInitialTest(testResult ?? 0);
    final week = route.week ?? plan.firstWeek;
    final column = route.column ?? 1;
    final result = testResult;
    final rank = result == null || age == null ? null : plan.rankFor(age: age!, result: result);
    final dayPlan = plan.planFor(week: week, day: 0, column: column);
    final noun = plan.unitNoun;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            children: [
              Text(name.trim().isEmpty ? 'All set!' : 'All set, ${name.trim()}!', style: theme.textTheme.headlineLarge),
              const SizedBox(height: 4),
              Text(plan.name, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.outline)),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      if (result != null) ...[
                        Text('Initial Test Result', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text('$result', style: theme.textTheme.displayMedium),
                        Text(noun),
                        const SizedBox(height: 8),
                        Text(
                          rank == null
                              ? 'Outside the rank table for your age band.'
                              : 'Rank $rank of 7 for ages ${Plan.ageBandLabel(age!)}'
                                  '${rank <= 3 ? ' — a great starting point.' : ' — strong start!'}',
                          style: theme.textTheme.bodyMedium,
                          textAlign: TextAlign.center,
                        ),
                        if (rank == 1 && plan.lowRankTip != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Tip: ${plan.lowRankTip}',
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        const Divider(height: 24),
                      ],
                      Text('Starting point', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        plan.hasColumns ? 'Week $week · Column $column' : 'Week $week · Day 1',
                        style: theme.textTheme.headlineSmall,
                      ),
                      if (plan.hasColumns)
                        Text(
                          'Column $column: test result ${plan.columnLabel(week, column)}',
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text('Your first workout', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              if (dayPlan != null) WorkoutPlanCard(plan: dayPlan),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('VIEW FULL PROGRAM'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProgramScreen(plan: plan, initialWeek: week, initialColumn: column),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(result != null
                    ? 'Rest 2 days, then your first workout begins!'
                    : 'Your first workout is scheduled from tomorrow.'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: busy ? null : onFinish,
          child: busy
              ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(finishLabel),
        ),
      ],
    );
  }
}
