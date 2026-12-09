import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import '../../data/database.dart';
import '../../data/plan.dart';
import '../../domain/models/plan_day.dart';
import '../../domain/models/units.dart';
import '../widgets/app_settings_scope.dart';

/// Progress tab (spec §4.4): every metric, chart and history row belongs to
/// one plan at a time — the active plan by default, switchable with the chips
/// at the top. Strength plans show reps / plus-set history; run plans show
/// time, distance and sessions per week.
class ProgressScreen extends StatefulWidget {
  final AppDatabase db;

  /// Plans the user can inspect (the bundled ones).
  final List<Plan> plans;

  /// Plan shown first (normally the active one).
  final String initialPlanId;

  /// Ticks when the shell wants this tab to reload.
  final Listenable? refresh;

  const ProgressScreen({
    super.key,
    required this.db,
    required this.plans,
    required this.initialPlanId,
    this.refresh,
  });

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends State<ProgressScreen> {
  late String _planId;
  bool _loaded = false;

  // Strength
  int _totalReps = 0;
  int _completedWorkouts = 0;
  int _bestSet = 0;
  int _bestTest = 0;
  List<Test> _tests = const [];
  List<PlusSetPoint> _plusSets = const [];

  // Run
  RunTotals _run = RunTotals.empty;

  // Shared
  List<WorkoutSummary> _workouts = const [];
  List<ScheduledSlot> _slotHistory = const [];
  List<Map<String, dynamic>> _weekly = const [];

  Plan get _plan => widget.plans.firstWhere((p) => p.id == _planId, orElse: () => widget.plans.first);

  @override
  void initState() {
    super.initState();
    _planId = widget.initialPlanId;
    widget.refresh?.addListener(_loadData);
    _loadData();
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_loadData);
    super.dispose();
  }

  void _selectPlan(String planId) {
    if (planId == _planId) return;
    setState(() {
      _planId = planId;
      _loaded = false;
    });
    _loadData();
  }

  Future<void> _loadData() async {
    final plan = _plan;
    final id = plan.id;
    final db = widget.db;
    final workouts = await db.getWorkoutSummaries(planId: id);
    final slotHistory = await db.getSlotHistory(planId: id);
    final completed = await db.getCompletedWorkoutCount(planId: id);

    if (plan.isStrength) {
      final total = await db.getTotalPushups(planId: id);
      final best = await db.getBestSet(planId: id);
      final bestTest = await db.getBestTest(planId: id);
      final tests = await db.getAllTests(planId: id);
      final plus = await db.getPlusSetHistory(planId: id);
      final weekly = await db.getWeeklyVolume(planId: id);
      if (!mounted || id != _planId) return;
      setState(() {
        _totalReps = total;
        _completedWorkouts = completed;
        _bestSet = best;
        _bestTest = bestTest;
        _tests = tests;
        _plusSets = plus;
        _run = RunTotals.empty;
        _workouts = workouts;
        _slotHistory = slotHistory;
        _weekly = weekly;
        _loaded = true;
      });
    } else {
      final run = await db.getRunTotals(planId: id);
      final weekly = await db.getWeeklySessions(planId: id);
      if (!mounted || id != _planId) return;
      setState(() {
        _totalReps = _bestSet = _bestTest = 0;
        _completedWorkouts = completed;
        _tests = const [];
        _plusSets = const [];
        _run = run;
        _workouts = workouts;
        _slotHistory = slotHistory;
        _weekly = weekly;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = _plan;

    return Scaffold(
      appBar: AppBar(title: const Text('Progress')),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.plans.length > 1) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final p in widget.plans)
                    ChoiceChip(
                      key: ValueKey('progress-plan-${p.id}'),
                      avatar: Icon(p.isStrength ? Icons.fitness_center : Icons.directions_run, size: 18),
                      label: Text(p.name),
                      selected: p.id == _planId,
                      onSelected: (_) => _selectPlan(p.id),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Icon(plan.isStrength ? Icons.fitness_center : Icons.directions_run, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(plan.name, key: const ValueKey('progress-plan-name'), style: theme.textTheme.headlineSmall),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_loaded)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              ...(plan.isStrength ? _strengthSection(theme, plan) : _runSection(theme)),
              const SizedBox(height: 24),
              Text('History', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              ..._buildTimeline(plan),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _strengthSection(ThemeData theme, Plan plan) {
    final noun = plan.unitNoun;
    return [
      Row(
        children: [
          _StatCard(label: 'Total Reps', value: '$_totalReps'),
          const SizedBox(width: 8),
          _StatCard(label: 'Workouts', value: '$_completedWorkouts'),
          const SizedBox(width: 8),
          _StatCard(label: 'Best Set', value: '$_bestSet'),
          const SizedBox(width: 8),
          _StatCard(label: 'Best Test', value: '$_bestTest'),
        ],
      ),
      const SizedBox(height: 24),
      Text('Max Reps Over Time', style: theme.textTheme.titleMedium),
      const SizedBox(height: 4),
      Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          _LegendDot(color: theme.colorScheme.primary, label: 'Tests'),
          _LegendDot(color: theme.colorScheme.secondary, label: 'Best + set per workout'),
        ],
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 240,
        child: _tests.isEmpty && _plusSets.isEmpty
            ? const Center(child: Text('No test data yet'))
            : _MaxRepsChart(tests: _tests, plusSets: _plusSets),
      ),
      const SizedBox(height: 24),
      Text('${noun.isEmpty ? 'Reps' : _capitalize(noun)} per Week', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      SizedBox(
        height: 200,
        child: _weekly.isEmpty ? const Center(child: Text('No workouts yet')) : _buildWeeklyChart(theme),
      ),
    ];
  }

  List<Widget> _runSection(ThemeData theme) {
    final run = _run;
    final units = AppSettingsScope.unitsOf(context);
    final distance = run.plannedMeters == 0
        ? '—'
        : '${RunSegmentStep.formatDistanceIn(run.doneMeters, units)} / '
            '${RunSegmentStep.formatDistanceIn(run.plannedMeters, units)}';
    return [
      Row(
        children: [
          _StatCard(label: 'Total Time', value: formatRunDuration(run.totalSeconds)),
          const SizedBox(width: 8),
          _StatCard(label: 'Distance (done / planned)', value: distance),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          _StatCard(label: 'Sessions', value: '${run.sessions}'),
          const SizedBox(width: 8),
          _StatCard(label: 'Sessions / Week', value: _sessionsPerWeek()),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'Total time includes distance segments (older runs: timed segments only). Distance is self-reported.',
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
      ),
      const SizedBox(height: 24),
      Text('Sessions per Week', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      SizedBox(
        height: 200,
        child: _weekly.isEmpty ? const Center(child: Text('No runs yet')) : _buildWeeklyChart(theme),
      ),
    ];
  }

  /// Average completed sessions per calendar week, from the week of the first
  /// session to the current week.
  String _sessionsPerWeek() {
    final total = _weekly.fold<int>(0, (sum, w) => sum + (w['total'] as int));
    if (total == 0) return '0';
    final dates = [
      for (final w in _workouts)
        if (w.status == 'completed' && w.date != null) w.date!,
    ];
    if (dates.isEmpty) return '$total';
    final first = dates.reduce((a, b) => a.isBefore(b) ? a : b);
    final weeks = math.max(1, (DateTime.now().difference(first).inDays ~/ 7) + 1);
    final avg = total / weeks;
    return avg == avg.roundToDouble() ? avg.toStringAsFixed(0) : avg.toStringAsFixed(1);
  }

  static String _capitalize(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  Widget _buildWeeklyChart(ThemeData theme) {
    return BarChart(
      BarChartData(
        gridData: const FlGridData(show: true, drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index >= _weekly.length) return const SizedBox.shrink();
                final label = (_weekly[index]['week'] as String).split('-').last; // week number
                return Text('W$label', style: const TextStyle(fontSize: 10));
              },
            ),
          ),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        barGroups: [
          for (var i = 0; i < _weekly.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: (_weekly[i]['total'] as int).toDouble(),
                  color: theme.colorScheme.secondary,
                  width: 16,
                  borderRadius: BorderRadius.circular(4),
                ),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> _buildTimeline(Plan plan) {
    final items = <_TimelineItem>[
      for (final test in _tests)
        _TimelineItem(
          date: test.takenAt,
          tile: ListTile(
            leading: Icon(Icons.fitness_center, color: AppColors.of(context).accent),
            title: Text('${test.kind.toUpperCase()} TEST'),
            subtitle: Text('${test.result} reps'),
            trailing: Text(_formatDate(test.takenAt)),
          ),
        ),
      for (final w in _workouts)
        _TimelineItem(
          date: w.date ?? DateTime.fromMillisecondsSinceEpoch(0),
          tile: ListTile(
            leading: Icon(
              w.status == 'completed' ? Icons.check_circle : Icons.pause_circle_outline,
              color: w.status == 'completed' ? AppColors.of(context).success : AppColors.of(context).warning,
            ),
            title: Text('Week ${w.week} · Day ${w.day + 1}${w.repeatFlag ? ' · repeat' : ''}'),
            subtitle: Text(workoutHistoryLine(w, isRun: !plan.isStrength, units: AppSettingsScope.unitsOf(context))),
            trailing: Text(w.date == null ? '' : _formatDate(w.date!)),
          ),
        ),
      for (final s in _slotHistory)
        _TimelineItem(
          date: s.dueAt,
          tile: ListTile(
            leading: Icon(
              s.status == 'skipped' ? Icons.skip_next : Icons.event_busy,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(_slotLabel(s)),
            subtitle: Text(s.status == 'skipped' ? 'Skipped — moved forward' : 'Missed — moved forward'),
            trailing: Text(_formatDate(s.dueAt)),
          ),
        ),
    ]..sort((a, b) => b.date.compareTo(a.date));

    if (items.isEmpty) {
      return const [ListTile(title: Text('No history yet. Complete your first workout!'))];
    }
    return items.map((i) => i.tile).toList();
  }

  String _slotLabel(ScheduledSlot slot) {
    switch (slot.kind) {
      case 'workout':
        return 'Week ${slot.week} · Day ${slot.day != null ? slot.day! + 1 : ''}';
      case 'exhaustion':
        return 'Exhaustion Test (after Week ${slot.week})';
      case 'final_test':
        return 'Final Test';
      default:
        return 'Workout';
    }
  }

  String _formatDate(DateTime dt) => DateFormat('d MMM yyyy').format(dt);
}

/// "1:05:30" / "34:00" style total of [seconds].
String formatRunDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final mm = m.toString().padLeft(h > 0 ? 2 : 1, '0');
  return h > 0 ? '$h:$mm:${s.toString().padLeft(2, '0')}' : '$mm:${s.toString().padLeft(2, '0')}';
}

/// History subtitle of one workout. Run plans count "segments" and show the
/// recorded total time (timed + distance segments) / distance; strength plans
/// keep "sets" and reps.
String workoutHistoryLine(WorkoutSummary w, {required bool isRun, UnitSystem units = UnitSystem.metric}) {
  if (isRun || w.isRun) {
    final parts = <String>[
      if (w.totalSeconds > 0) '${formatRunDuration(w.totalSeconds)} total',
      if (w.meters > 0) RunSegmentStep.formatDistanceIn(w.meters, units),
    ];
    final detail = parts.isEmpty ? '' : ' · ${parts.join(' · ')}';
    return w.status == 'completed'
        ? '${w.totalSets} segments$detail'
        : 'Incomplete — ${w.doneSets}/${w.totalSets} segments$detail';
  }
  return w.status == 'completed'
      ? 'Column ${w.column} · ${w.totalReps} reps'
      : 'Incomplete — ${w.doneSets}/${w.totalSets} sets · ${w.totalReps} reps';
}

/// Line of test results over real dates, with each workout's best `+` set as
/// secondary dots. Tap a point for details.
class _MaxRepsChart extends StatelessWidget {
  final List<Test> tests;
  final List<PlusSetPoint> plusSets;

  const _MaxRepsChart({required this.tests, required this.plusSets});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allDates = [...tests.map((t) => t.takenAt), ...plusSets.map((p) => p.date)];
    final earliest = allDates.reduce((a, b) => a.isBefore(b) ? a : b);
    final origin = DateTime(earliest.year, earliest.month, earliest.day);
    double x(DateTime d) => d.difference(origin).inMinutes / 1440.0;

    final testSpots = [for (final t in tests) FlSpot(x(t.takenAt), t.result.toDouble())];
    final plusSpots = [for (final p in plusSets) FlSpot(x(p.date), p.best.toDouble())];
    final allSpots = [...testSpots, ...plusSpots];
    final maxX = allSpots.fold<double>(0, (m, s) => math.max(m, s.x));
    final maxY = allSpots.fold<double>(0, (m, s) => math.max(m, s.y));
    final interval = math.max(1.0, (maxX / 4).ceilToDouble());

    // Series are added only when non-empty; remember which bar index is which.
    final series = <String>[];
    final bars = <LineChartBarData>[];
    if (testSpots.isNotEmpty) {
      series.add('test');
      bars.add(LineChartBarData(
        spots: testSpots,
        isCurved: false,
        barWidth: 3,
        color: theme.colorScheme.primary,
        dotData: const FlDotData(show: true),
        belowBarData: BarAreaData(show: true, color: theme.colorScheme.primary.withValues(alpha: 0.15)),
      ));
    }
    if (plusSpots.isNotEmpty) {
      series.add('plus');
      bars.add(LineChartBarData(
        spots: plusSpots,
        barWidth: 0,
        color: Colors.transparent,
        dotData: FlDotData(
          show: true,
          getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
            radius: 3.5,
            color: theme.colorScheme.secondary,
            strokeWidth: 0,
          ),
        ),
      ));
    }

    return LineChart(
      LineChartData(
        minX: -0.5,
        maxX: maxX + 0.5,
        minY: 0,
        maxY: math.max(10, (maxY * 1.15).ceilToDouble()),
        gridData: const FlGridData(show: true),
        borderData: FlBorderData(show: true),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: interval,
              reservedSize: 28,
              getTitlesWidget: (value, meta) {
                if (value < 0 || value > maxX + 0.5) return const SizedBox.shrink();
                final date = origin.add(Duration(days: value.round()));
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(DateFormat('d MMM').format(date), style: const TextStyle(fontSize: 10)),
                );
              },
            ),
          ),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touched) => touched.map((spot) {
              final kind = series[spot.barIndex];
              final style = TextStyle(color: theme.colorScheme.onInverseSurface, fontSize: 12);
              if (kind == 'test') {
                final t = tests[spot.spotIndex];
                return LineTooltipItem(
                  '${t.kind[0].toUpperCase()}${t.kind.substring(1)} test · ${t.result} reps\n'
                  '${DateFormat('d MMM yyyy').format(t.takenAt)}',
                  style,
                );
              }
              final p = plusSets[spot.spotIndex];
              return LineTooltipItem(
                'W${p.week} D${p.day + 1} · ${p.prescribed}+ set: ${p.best} reps\n'
                '${DateFormat('d MMM yyyy').format(p.date)}',
                style,
              );
            }).toList(),
          ),
        ),
        lineBarsData: bars,
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _TimelineItem {
  final DateTime date;
  final Widget tile;
  const _TimelineItem({required this.date, required this.tile});
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  const _StatCard({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Column(
            children: [
              Text(value, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(label, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
