import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../../domain/models/plan_day.dart';
import 'app_settings_scope.dart';

/// Set table for one workout day (spec §3.8): set number, prescribed reps,
/// optionally the reps already performed, plus rest and estimated duration.
/// Run days list their segments (time or distance + pace) instead.
class WorkoutPlanCard extends StatelessWidget {
  final PlanDay plan;

  /// Reps already performed per set (null = not attempted). Same length as
  /// `plan.sets` when provided.
  final List<int?>? performed;

  /// Whether to show the Week/Day/Column header inside the card.
  final bool showHeader;

  const WorkoutPlanCard({
    super.key,
    required this.plan,
    this.performed,
    this.showHeader = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasPerformed = performed != null && performed!.length == plan.steps.length;
    final isRun = plan.isRunDay;
    final units = AppSettingsScope.unitsOf(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showHeader) ...[
              Text(plan.title, style: theme.textTheme.titleLarge),
              if (plan.columnTitle.isNotEmpty)
                Text(plan.columnTitle, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.outline)),
              const SizedBox(height: 12),
            ],
            if (isRun) ...[
              RunOverview(plan: plan),
              const SizedBox(height: 16),
            ],
            Table(
              columnWidths: const {
                0: FixedColumnWidth(64),
                1: FlexColumnWidth(),
                2: FixedColumnWidth(72),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  children: [
                    _cell(context, isRun ? 'SEG' : 'SET', muted: true),
                    _cell(context, isRun ? 'SEGMENT' : 'REPS', muted: true),
                    _cell(context, hasPerformed ? 'DONE' : (isRun ? 'ENDS AT' : ''), muted: true, right: true),
                  ],
                ),
                if (isRun)
                  for (final seg in plan.segments)
                    TableRow(
                      decoration: hasPerformed && performed![seg.index] != null
                          ? BoxDecoration(color: AppColors.of(context).success.withValues(alpha: 0.12))
                          : null,
                      children: [
                        _cell(context, '${seg.index + 1}'),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: RunOverview.paceColor(context, seg.pace),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(seg.labelIn(units),
                                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        ),
                        _cell(
                          context,
                          hasPerformed
                              ? (performed![seg.index] != null ? '✓' : '')
                              : RunSegmentStep.formatClock(RunOverview.endsAtSeconds(plan, seg.index)),
                          right: true,
                        ),
                      ],
                    ),
                for (final set in plan.sets)
                  TableRow(
                    decoration: hasPerformed && performed![set.index] != null
                        ? BoxDecoration(color: AppColors.of(context).success.withValues(alpha: 0.12))
                        : null,
                    children: [
                      _cell(context, '${set.index + 1}'),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Text(
                              set.label,
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            if (set.isPlus) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'at least, then as many as you can',
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      _cell(
                        context,
                        hasPerformed ? (performed![set.index]?.toString() ?? '—') : '',
                        right: true,
                      ),
                    ],
                  ),
              ],
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                if (isRun)
                  _fact(context, Icons.directions_run, '${plan.stepCount} segments')
                else ...[
                  _fact(context, Icons.timer_outlined, 'Rest ${plan.restSeconds} s between sets'),
                  _fact(context, Icons.fitness_center, 'Min ${plan.totalMinReps} reps'),
                ],
                _fact(context, Icons.schedule, '~${plan.estimatedMinutes} min'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, String text, {bool muted = false, bool right = false}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        text,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: muted
            ? theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, letterSpacing: 1)
            : theme.textTheme.bodyLarge,
      ),
    );
  }

  Widget _fact(BuildContext context, IconData icon, String text) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.outline),
        const SizedBox(width: 4),
        Text(text, style: theme.textTheme.bodySmall),
      ],
    );
  }
}


/// Shape of a run workout at a glance: total time, jog / walk split and a
/// proportional strip with one block per segment (width = duration).
class RunOverview extends StatelessWidget {
  final PlanDay plan;
  const RunOverview({super.key, required this.plan});

  /// jog → primary, run → tertiary, walk → violet tint.
  static Color paceColor(BuildContext context, String pace) {
    final scheme = Theme.of(context).colorScheme;
    return switch (pace) {
      'jog' => scheme.primary,
      'run' => scheme.tertiary,
      _ => AppColors.of(context).accent.withValues(alpha: 0.45),
    };
  }

  /// Seconds elapsed when segment [index] ends (inclusive).
  static int endsAtSeconds(PlanDay plan, int index) =>
      plan.segments.take(index + 1).fold<int>(0, (sum, s) => sum + s.estimatedSeconds);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final segs = plan.segments;
    final total = segs.fold<int>(0, (sum, s) => sum + s.estimatedSeconds);
    int secondsOf(bool Function(RunSegmentStep) test) =>
        segs.where(test).fold<int>(0, (sum, s) => sum + s.estimatedSeconds);
    final moving = secondsOf((s) => s.pace != 'walk');
    final walking = secondsOf((s) => s.pace == 'walk');

    Widget stat(String value, String label) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value, style: theme.textTheme.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              Text(label, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        );

    return Column(
      key: const ValueKey('run-overview-strip'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            stat(RunSegmentStep.formatClock(total), 'TOTAL'),
            stat(RunSegmentStep.formatClock(moving), 'JOG'),
            stat(RunSegmentStep.formatClock(walking), 'WALK'),
          ],
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                for (final s in segs)
                  Expanded(
                    flex: s.estimatedSeconds.clamp(1, 1 << 30),
                    child: Container(
                      margin: const EdgeInsets.only(right: 1.5),
                      color: paceColor(context, s.pace),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
