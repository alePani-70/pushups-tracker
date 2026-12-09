import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/models/plan_day.dart';
import '../../domain/models/units.dart';
import '../../domain/models/workout_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_settings_scope.dart';
import 'bloc/workout_bloc.dart';

/// Audible / haptic cues of run mode (spec §4.4).
enum SegmentCue {
  /// Each of the last 3 seconds of a timed segment.
  countdown,

  /// A timed segment ended and the session moved on by itself.
  advance,
}

/// Label, icon and color of a pace level (`walk | jog | run`; unknown paces
/// fall back to a neutral style).
class PaceStyle {
  final String label;
  final IconData icon;
  final Color color;

  const PaceStyle(this.label, this.icon, this.color);

  factory PaceStyle.of(BuildContext context, String? pace) {
    final scheme = Theme.of(context).colorScheme;
    return switch (pace) {
      'walk' => PaceStyle('WALK', Icons.directions_walk, AppColors.of(context).success),
      'jog' => PaceStyle('JOG', Icons.directions_run, scheme.primary),
      'run' => PaceStyle('RUN', Icons.directions_run, scheme.error),
      _ => PaceStyle((pace ?? 'GO').toUpperCase(), Icons.timer_outlined, scheme.secondary),
    };
  }
}

String formatClock(int seconds) => RunSegmentStep.formatClock(seconds < 0 ? 0 : seconds);

/// "Segment 3 of 8" + a progress bar over the segments of the session.
class RunSessionHeader extends StatelessWidget {
  final WorkoutState ws;
  final WorkoutBlocStatus status;

  const RunSessionHeader({super.key, required this.ws, required this.status});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = status == WorkoutBlocStatus.complete ||
        status == WorkoutBlocStatus.saving ||
        status == WorkoutBlocStatus.saved;
    final label = done ? 'All ${ws.totalSets} segments done' : 'Segment ${ws.currentSetIndex + 1} of ${ws.totalSets}';
    final progress = ws.totalSets == 0 ? 0.0 : (done ? 1.0 : ws.currentSetIndex / ws.totalSets);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        children: [
          Text('Week ${ws.week} · Day ${ws.day + 1}', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(label, key: const ValueKey('run-progress-label'), style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          LinearProgressIndicator(key: const ValueKey('run-progress'), value: progress, minHeight: 8),
        ],
      ),
    );
  }
}

/// Main area of run mode: the day overview before the first segment, the
/// current segment card while running, and the summary at the end.
class RunSessionBody extends StatelessWidget {
  final WorkoutState ws;
  final WorkoutBlocStatus status;

  /// Plan content of the day (notes); null when unavailable.
  final PlanDay? day;

  const RunSessionBody({super.key, required this.ws, required this.status, this.day});

  bool get _notStarted => !ws.isSegmentRunning && ws.completedSets == 0 && ws.currentSetIndex == 0;

  @override
  Widget build(BuildContext context) {
    if (status == WorkoutBlocStatus.complete ||
        status == WorkoutBlocStatus.saving ||
        status == WorkoutBlocStatus.saved) {
      return _summary(context);
    }
    if (_notStarted) return _overview(context);
    return _segmentCard(context);
  }

  String? _stepNote(int index) {
    final steps = day?.steps;
    if (steps == null || index < 0 || index >= steps.length) return null;
    return steps[index].notes;
  }

  Widget _overview(BuildContext context) {
    final theme = Theme.of(context);
    final dayNotes = day?.notes;
    final minutes = day?.estimatedMinutes;
    return ListView(
      key: const ValueKey('run-overview'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        if (dayNotes != null && dayNotes.isNotEmpty)
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(dayNotes),
            ),
          ),
        if (minutes != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('${ws.totalSets} segments · about $minutes min', style: theme.textTheme.titleMedium),
          ),
        for (final set in ws.sets) _overviewRow(context, set),
      ],
    );
  }

  Widget _overviewRow(BuildContext context, SetState set) {
    final style = PaceStyle.of(context, set.pace);
    final note = _stepNote(set.index);
    return ListTile(
      dense: true,
      leading: Icon(style.icon, color: style.color),
      title: Text('${set.index + 1}. ${set.labelIn(AppSettingsScope.unitsOf(context))}'),
      subtitle: note == null ? null : Text(note),
    );
  }

  Widget _segmentCard(BuildContext context) {
    final theme = Theme.of(context);
    final seg = ws.currentSet;
    if (seg == null) return const SizedBox.shrink();
    final style = PaceStyle.of(context, seg.pace);
    final note = _stepNote(seg.index);
    final next = ws.nextSet;
    final running = ws.isSegmentRunning;
    final paused = ws.isSegmentPaused;
    final units = AppSettingsScope.unitsOf(context);

    final Widget clock;
    if (seg.isTimed) {
      final remaining = running ? ws.segmentSecondsRemaining : seg.prescribed;
      final urgent = running && remaining <= 3;
      clock = Column(
        children: [
          Text(
            formatClock(remaining),
            key: const ValueKey('run-countdown'),
            style: theme.textTheme.displayLarge?.copyWith(
              fontWeight: FontWeight.bold,
              fontSize: 96,
              color: urgent ? theme.colorScheme.error : null,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: 240,
            child: LinearProgressIndicator(
              value: seg.prescribed <= 0 ? 0 : (1 - remaining / seg.prescribed).clamp(0.0, 1.0),
              minHeight: 6,
              color: style.color,
            ),
          ),
        ],
      );
    } else {
      clock = Column(
        children: [
          Text(
            RunSegmentStep.formatDistanceIn(seg.prescribed, units),
            key: const ValueKey('run-distance'),
            style: theme.textTheme.displayLarge?.copyWith(fontWeight: FontWeight.bold, fontSize: 80),
          ),
          const SizedBox(height: 8),
          Text(
            'Elapsed ${formatClock(running ? ws.segmentSecondsElapsed : 0)}',
            key: const ValueKey('run-elapsed'),
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text('Tap DONE when you have covered the distance', style: theme.textTheme.bodyMedium),
        ],
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Card(
            key: const ValueKey('run-segment-card'),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(style.icon, color: style.color, size: 36),
                      const SizedBox(width: 8),
                      Text(
                        style.label,
                        key: const ValueKey('run-pace'),
                        style: theme.textTheme.headlineMedium?.copyWith(color: style.color, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  clock,
                  if (note != null) ...[
                    const SizedBox(height: 12),
                    Text(note, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                  ],
                  if (!running) ...[
                    const SizedBox(height: 12),
                    Text('Ready when you are', style: theme.textTheme.bodyMedium),
                  ],
                  if (paused) ...[
                    const SizedBox(height: 12),
                    Text(
                      'PAUSED',
                      key: const ValueKey('run-paused'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.tertiary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (next != null) ...[
            const SizedBox(height: 12),
            Text('Next: ${next.labelIn(units)}', style: theme.textTheme.titleMedium),
            if (_stepNote(next.index) case final nextNote?)
              Text(nextNote, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }

  Widget _summary(BuildContext context) {
    final theme = Theme.of(context);
    final units = AppSettingsScope.unitsOf(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.emoji_events, size: 72),
            const SizedBox(height: 16),
            Text('Run complete!', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 8),
            Text(runSummaryLine(ws, units), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.center,
              children: [
                for (final set in ws.sets)
                  Chip(
                    label: Text(set.labelIn(units)),
                    backgroundColor: set.performed != null ? AppColors.of(context).successContainer : null,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "18 of 18 segments · 34:00 total · 5.00 km" style summary of what was
/// recorded. The time includes distance segments (their elapsed time).
String runSummaryLine(WorkoutState ws, [UnitSystem units = UnitSystem.metric]) {
  final parts = <String>[
    '${ws.completedSets} of ${ws.totalSets} segments',
    if (ws.totalElapsedSeconds > 0) '${formatClock(ws.totalElapsedSeconds)} total',
    if (ws.totalSegmentMeters > 0) RunSegmentStep.formatDistanceIn(ws.totalSegmentMeters, units),
  ];
  return parts.join(' · ');
}

/// Bottom controls of run mode.
class RunSessionControls extends StatelessWidget {
  final WorkoutState ws;
  final WorkoutBlocStatus status;
  final bool saving;
  final VoidCallback onSave;

  const RunSessionControls({
    super.key,
    required this.ws,
    required this.status,
    required this.saving,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<WorkoutBloc>();
    final Widget child;
    if (status == WorkoutBlocStatus.complete ||
        status == WorkoutBlocStatus.saving ||
        status == WorkoutBlocStatus.saved) {
      child = FilledButton(
        onPressed: saving ? null : onSave,
        child: saving
            ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('SAVE & FINISH'),
      );
    } else if (!ws.isSegmentRunning) {
      final first = ws.completedSets == 0 && ws.currentSetIndex == 0;
      child = FilledButton.icon(
        key: const ValueKey('run-start'),
        onPressed: () => bloc.add(const SegmentStarted()),
        icon: const Icon(Icons.play_arrow),
        label: Text(first ? 'START' : 'START SEGMENT'),
      );
    } else if (ws.currentSet?.isDistance ?? false) {
      child = _withPauseToggle(bloc, FilledButton.icon(
        key: const ValueKey('run-done'),
        onPressed: () => bloc.add(const StepCompleted()),
        icon: const Icon(Icons.check),
        label: Text(ws.isLastSet ? 'DONE · FINISH' : 'DONE'),
      ));
    } else {
      // End a timed segment early: record the time actually spent on it.
      child = _withPauseToggle(bloc, OutlinedButton.icon(
        key: const ValueKey('run-end-early'),
        onPressed: () => bloc.add(StepCompleted(performed: ws.segmentSecondsElapsed)),
        icon: const Icon(Icons.skip_next),
        label: const Text('END EARLY'),
      ));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: SizedBox(width: double.infinity, height: 56, child: child),
    );
  }

  /// Pause / resume button next to the segment's main action. Pausing
  /// freezes the countdown (or elapsed clock); resuming continues from there.
  Widget _withPauseToggle(WorkoutBloc bloc, Widget action) {
    final paused = ws.isSegmentPaused;
    final toggle = paused
        ? FilledButton.icon(
            key: const ValueKey('run-resume'),
            onPressed: () => bloc.add(const SegmentResumed()),
            icon: const Icon(Icons.play_arrow),
            label: const Text('RESUME'),
          )
        : FilledButton.tonalIcon(
            key: const ValueKey('run-pause'),
            onPressed: () => bloc.add(const SegmentPaused()),
            icon: const Icon(Icons.pause),
            label: const Text('PAUSE'),
          );
    return Row(
      children: [
        Expanded(child: SizedBox(height: 56, child: toggle)),
        const SizedBox(width: 12),
        Expanded(child: SizedBox(height: 56, child: action)),
      ],
    );
  }
}
