import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../../data/database.dart';
import '../../data/plan.dart';
import '../preview/workout_preview_screen.dart';
import '../widgets/aurora.dart';

/// Spec §3.9 — browse the whole program: every week, day and column, the
/// test gates with their routing thresholds, and the rank table.
class ProgramScreen extends StatefulWidget {
  final Plan plan;

  /// Optional: used to mark completed days and highlight the next due day.
  final AppDatabase? db;
  final int initialWeek;
  final int initialColumn;

  const ProgramScreen({
    super.key,
    required this.plan,
    this.db,
    this.initialWeek = 1,
    this.initialColumn = 1,
  });

  @override
  State<ProgramScreen> createState() => _ProgramScreenState();
}

class _ProgramScreenState extends State<ProgramScreen> {
  late int _week;
  late int _column;
  Set<String> _completed = const {};
  User? _user;
  PlanState? _planState;

  @override
  void initState() {
    super.initState();
    _week = widget.initialWeek.clamp(widget.plan.firstWeek, widget.plan.lastWeek);
    _column = widget.initialColumn.clamp(1, widget.plan.hasColumns ? widget.plan.columnCount(_week) : 1);
    _load();
  }

  Future<void> _load() async {
    final db = widget.db;
    if (db == null) return;
    final completed = await db.getCompletedDayKeys(planId: widget.plan.id);
    final user = await db.getUser();
    final planState = await db.getActivePlanState();
    if (!mounted) return;
    setState(() {
      _completed = completed;
      _user = user;
      _planState = planState;
    });
  }

  bool _isNextDue(int week, int day) =>
      _planState != null &&
      _planState!.planId == widget.plan.id &&
      _planState!.pendingTest == null &&
      _planState!.currentWeek == week &&
      _planState!.currentDay == day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final repo = widget.plan;
    final daysInWeek = repo.daysInWeek(_week);
    final test = repo.getExhaustionTestAfterWeek(_week);
    final nCols = repo.columnCount(_week);

    return Scaffold(
      appBar: AppBar(title: Text(repo.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Week', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (final w in repo.weekNumbers)
                ChoiceChip(
                  label: Text('$w'),
                  selected: _week == w,
                  onSelected: (_) => setState(() => _week = w),
                ),
            ],
          ),
          if (nCols > 0) ...[
            const SizedBox(height: 12),
            Text('Column', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: [
                for (var c = 1; c <= nCols; c++)
                  ButtonSegment(value: c, label: Text('$c · ${repo.columnLabel(_week, c)}')),
              ],
              selected: {_column.clamp(1, nCols)},
              onSelectionChanged: (s) => setState(() => _column = s.first),
            ),
            const SizedBox(height: 4),
            Text(
              _planState?.planId == repo.id && _planState?.currentColumn == _column
                  ? 'This is your current column.'
                  : 'Column labels are the test results that lead to each column.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
            ),
          ],
          const SizedBox(height: 16),
          for (var d = 0; d < daysInWeek; d++) _dayCard(theme, d),
          if (test != null) _testCard(theme, test),
          if (_week == repo.lastWeek && repo.finalTest != null) _finalCard(theme),
          if (repo.initialTest != null) ...[
            const SizedBox(height: 24),
            _initialRoutingCard(theme),
            const SizedBox(height: 12),
            _rankTable(theme),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _dayCard(ThemeData theme, int day) {
    final plan = widget.plan.planFor(week: _week, day: day, column: _column);
    if (plan == null) return const SizedBox.shrink();
    final done = _completed.contains('$_week:$day');
    final next = _isNextDue(_week, day);
    final scheme = theme.colorScheme;
    final colors = AppColors.of(context);

    final badge = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: next ? colors.linearGradient : null,
        color: next ? null : (done ? colors.successContainer : scheme.surfaceContainerHighest),
        shape: BoxShape.circle,
      ),
      child: done
          ? Icon(Icons.check, size: 20, color: colors.success)
          : Text(
              '${day + 1}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: next ? colors.onGradient : scheme.onSurfaceVariant,
              ),
            ),
    );

    final card = Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.dayCard),
        side: BorderSide(color: next ? scheme.primary.withValues(alpha: 0.6) : colors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('day-card-$_week-$day'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => WorkoutPreviewScreen(
              plan: plan,
              canStart: false,
              unavailableReason: next
                  ? 'This is your next workout — start it from Home.'
                  : 'Workouts are started from Home when they come up in your schedule.',
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              badge,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('Day ${day + 1}', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                        const SizedBox(width: 8),
                        if (done)
                          StatusPill.done(context)
                        else if (next)
                          StatusPill.next(context)
                        else
                          StatusPill.upcoming(context),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(plan.shortDescription,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(plan.metaLine,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.outline),
            ],
          ),
        ),
      ),
    );
    return card;
  }

  Widget _testCard(ThemeData theme, Map<String, dynamic> test) {
    final routing = (test['routing'] as List).cast<Map<String, dynamic>>();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.fitness_center, color: AppColors.of(context).accent),
                const SizedBox(width: 8),
                Text('Exhaustion test (${test['id']}) after Week $_week', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Max good-form ${widget.plan.unitNoun}, ideally within ${test['windowDays']} days of finishing the week. '
              'The result picks your column for Week ${_week + 1}:',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 6),
            Text(widget.plan.describeRouting(routing),
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _finalCard(ThemeData theme) {
    final ft = widget.plan.finalTest;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.emoji_events, color: AppColors.of(context).warning),
                const SizedBox(width: 8),
                Text('Final test after Week ${widget.plan.lastWeek}', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Rest ${ft?['restDaysBefore'] ?? 2} days, then go for ${ft?['goal'] ?? 100} consecutive ${widget.plan.unitNoun}. '
              '${ft?['advice'] ?? ''}\n\nNot there yet? ${ft?['onFail'] ?? 'Repeat the last two weeks, then retest.'}',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _initialRoutingCard(ThemeData theme) {
    final routing =
        (widget.plan.initialTest?['startRouting'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Initial test → starting point', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(widget.plan.describeRouting(routing), style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }

  Widget _rankTable(ThemeData theme) {
    final ranks = widget.plan.ranks;
    if (ranks.isEmpty) return const SizedBox.shrink();
    final age = _user?.age;
    final myBand = age == null ? null : Plan.ageBandKey(age);
    final scheme = theme.colorScheme;

    TextStyle? style(String key) => theme.textTheme.bodySmall?.copyWith(
          fontWeight: key == myBand ? FontWeight.bold : null,
          color: key == myBand ? scheme.primary : null,
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Fitness rank by age (context only)', style: theme.textTheme.titleMedium),
            if (age != null)
              Text('Your band: ${Plan.ageBandLabel(age)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline)),
            const SizedBox(height: 8),
            Table(
              columnWidths: const {0: FixedColumnWidth(52)},
              children: [
                TableRow(children: [
                  Text('Rank', style: theme.textTheme.labelSmall),
                  Text('<40', style: style('age_lt40')),
                  Text('40–55', style: style('age_40_55')),
                  Text('>55', style: style('age_gt55')),
                ]),
                for (final r in ranks)
                  TableRow(children: [
                    Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('${r['rank']}')),
                    Text('${r['age_lt40']}', style: style('age_lt40')),
                    Text('${r['age_40_55']}', style: style('age_40_55')),
                    Text('${r['age_gt55']}', style: style('age_gt55')),
                  ]),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Rank 1: ${widget.plan.lowRankTip ?? 'build up with an easier variation first.'} '
              'Rank 6–7: you may want a tougher plan.',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
