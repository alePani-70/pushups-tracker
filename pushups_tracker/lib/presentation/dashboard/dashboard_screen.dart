import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../data/database.dart';
import '../../data/plan.dart';
import '../../domain/models/plan_day.dart';
import '../../services/progression_service.dart';
import '../../services/reschedule_engine.dart';
import '../../services/session_store.dart';
import '../../services/update_service.dart';
import '../preview/workout_preview_screen.dart';
import '../program/program_screen.dart';
import '../progress/progress_screen.dart' show formatRunDuration;
import '../widgets/app_settings_scope.dart';
import '../widgets/aurora.dart';
import '../widgets/update_dialog.dart';

class DashboardScreen extends StatefulWidget {
  final AppDatabase db;
  final Plan plan;
  final RescheduleEngine rescheduleEngine;
  final SessionStore sessionStore;
  final ProgressionService progression;

  /// Ticks when the shell wants this tab to reload.
  final Listenable? refresh;
  final VoidCallback? onOpenSettings;
  final UpdateService? updateService;

  const DashboardScreen({
    super.key,
    required this.db,
    required this.plan,
    required this.rescheduleEngine,
    required this.sessionStore,
    required this.progression,
    this.refresh,
    this.onOpenSettings,
    this.updateService,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with WidgetsBindingObserver {
  User? _user;
  PlanState? _planState;
  List<ScheduledSlot> _pending = const [];
  int _totalPushups = 0;
  int _completedWorkouts = 0;
  int _planCompletedWorkouts = 0;
  int _bestSet = 0;
  RunTotals _runTotals = RunTotals.empty;
  Map<String, dynamic>? _interrupted; // SessionStore snapshot
  Workout? _lastCompleted;
  bool _hasIncomplete = false;
  int? _resumeDone;
  int? _resumeTotal;
  bool _loading = true;
  bool _notificationsRefreshed = false;
  UpdateInfo? _update;
  DateTime _now = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.refresh?.addListener(_loadData);
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _loadData();
    _checkForUpdate();
  }

  @override
  void dispose() {
    _clock?.cancel();
    widget.refresh?.removeListener(_loadData);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Re-check for overdue slots and re-register reminders (time zone may have
  // changed) whenever the app comes back to the foreground.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _notificationsRefreshed = false;
      _loadData();
      _checkForUpdate();
    }
  }

  Future<void> _loadData() async {
    final missed = await widget.rescheduleEngine.processOverdueSlots();
    if (!_notificationsRefreshed) {
      _notificationsRefreshed = true;
      if (missed == 0) await widget.rescheduleEngine.refreshNotifications();
    }

    final user = await widget.db.getUser();
    final planState = await widget.db.getActivePlanState();
    final pending = await widget.db.getPendingSlots(limit: 6);
    // Stats belong to the active plan only (never mixed across plans).
    final planId = widget.plan.id;
    final lastCompleted = await widget.db.getLastCompletedWorkout(planId: planId);
    final incomplete = await widget.db.getIncompleteWorkouts(planId: planId);
    final total = await widget.db.getTotalPushups(planId: planId);
    final planCompleted = await widget.db.getCompletedWorkoutCount(planId: planId);
    final completed = planCompleted;
    final best = await widget.db.getBestSet(planId: planId);
    final runTotals = widget.plan.isStrength ? RunTotals.empty : await widget.db.getRunTotals(planId: planId);
    final snapshot = await widget.sessionStore.load();

    int? resumeDone;
    int? resumeTotal;
    if (pending.isNotEmpty && pending.first.resumeWorkoutId != null) {
      final steps = await widget.db.getStepsForWorkout(pending.first.resumeWorkoutId!);
      resumeTotal = steps.length;
      resumeDone = steps.where((s) => s.performed != null).length;
    }

    if (!mounted) return;
    setState(() {
      _user = user;
      _planState = planState;
      _pending = pending;
      _totalPushups = total;
      _completedWorkouts = completed;
      _planCompletedWorkouts = planCompleted;
      _bestSet = best;
      _runTotals = runTotals;
      _interrupted = snapshot;
      _lastCompleted = lastCompleted;
      _hasIncomplete = incomplete.isNotEmpty;
      _resumeDone = resumeDone;
      _resumeTotal = resumeTotal;
      _loading = false;
      _now = DateTime.now();
    });

    if (missed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(missed == 1
            ? 'A missed workout was moved to your next slot.'
            : '$missed missed slots were moved forward.'),
      ));
    }
  }

  /// Best-effort check of the project's GitHub releases. A failed or slow
  /// network never blocks the dashboard; the banner just doesn't appear.
  Future<void> _checkForUpdate() async {
    final service = widget.updateService;
    if (service == null) return;
    try {
      final info = await service.check();
      if (!mounted || info == null) return;
      if (await service.isDismissed(info.version)) return;
      if (!mounted) return;
      setState(() => _update = info);
    } catch (_) {
      // Silent: updates are optional, the workout is not.
    }
  }

  Future<void> _openUpdate(UpdateInfo info) async {
    final service = widget.updateService;
    if (service == null) return;
    String? current;
    try {
      current = await service.currentVersion();
    } catch (_) {}
    if (!mounted) return;
    await showUpdateDialog(context, service: service, info: info, currentVersion: current);
  }

  Future<void> _dismissUpdate(UpdateInfo info) async {
    await widget.updateService?.dismiss(info.version);
    if (mounted) setState(() => _update = null);
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = _user;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.plan.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.menu_book_outlined),
            tooltip: 'View program',
            onPressed: _openProgram,
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: widget.onOpenSettings,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_update != null) ...[
                    _buildUpdateCard(theme, _update!),
                    const SizedBox(height: 16),
                  ],
                  if (_interrupted != null) ...[
                    _buildInterruptedCard(theme),
                    const SizedBox(height: 16),
                  ],
                  if (_planState?.status == 'completed') ...[
                    _buildCompletedCard(theme),
                    const SizedBox(height: 16),
                  ],
                  if (user != null) ...[
                    _buildPositionCard(theme, user, _planState),
                    const SizedBox(height: 16),
                  ],
                  Row(
                    children: widget.plan.isStrength
                        ? [
                            _StatCard(label: 'Total Reps', value: '$_totalPushups'),
                            const SizedBox(width: 12),
                            _StatCard(label: 'Workouts', value: '$_completedWorkouts'),
                            const SizedBox(width: 12),
                            _StatCard(label: 'Best Set', value: '$_bestSet'),
                          ]
                        : [
                            _StatCard(label: 'Total Time', value: formatRunDuration(_runTotals.totalSeconds)),
                            const SizedBox(width: 12),
                            _StatCard(label: 'Sessions', value: '${_runTotals.sessions}'),
                            const SizedBox(width: 12),
                            _StatCard(
                              label: 'Distance',
                              value: _runTotals.doneMeters == 0
                                  ? '—'
                                  : RunSegmentStep.formatDistanceIn(
                                      _runTotals.doneMeters, AppSettingsScope.unitsOf(context)),
                            ),
                          ],
                  ),
                  const SizedBox(height: 16),
                  if (_pending.isNotEmpty) ...[
                    _buildNextUpCard(theme, _pending.first),
                    const SizedBox(height: 16),
                  ],
                  if (_pending.length > 1) ...[
                    Text('Upcoming', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    // Only the first pending slot can be started: later ones
                    // depend on the outcome of the earlier workouts/tests, so
                    // tapping them opens a read-only preview.
                    ..._pending.skip(1).take(4).map((slot) {
                      final plan = _planFor(slot);
                      return ListTile(
                        leading: Icon(_slotIcon(slot.kind)),
                        title: Text(_slotLabel(slot)),
                        subtitle: Text(plan == null
                            ? _formatDue(slot.dueAt)
                            : '${_formatDue(slot.dueAt)} · ${plan.shortDescription}'),
                        trailing: plan == null ? null : const Icon(Icons.chevron_right),
                        onTap: plan == null ? null : () => _openPreview(slot, canStart: false),
                      );
                    }),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildInterruptedCard(ThemeData theme) {
    final ws = _interrupted?['workout'] as Map?;
    final week = ws?['week'];
    final day = ws?['day'];
    final setIdx = ws?['currentSetIndex'] as int? ?? 0;
    final sets = ws?['sets'] as List? ?? const [];
    final isRun = sets.isNotEmpty && sets.every((s) => s is Map && (s['unit'] ?? 'reps') != 'reps');
    return Card(
      color: theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Interrupted workout', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Week $week · Day ${day is int ? day + 1 : '-'} — ${isRun ? 'segment' : 'set'} ${setIdx + 1} of ${sets.length}',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => _openRoute('/workout', {'restore': _interrupted}),
                    child: const Text('RESUME'),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: () async {
                    await widget.sessionStore.clear();
                    await _loadData();
                  },
                  child: const Text('DISCARD'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompletedCard(ThemeData theme) {
    final goal = widget.plan.finalGoal;
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.emoji_events, size: 40),
            const SizedBox(width: 16),
            Expanded(
              child: Text(goal == null
                  ? 'Program complete! 🎉'
                  : 'Program complete — $goal ${widget.plan.unitNoun} reached! 🎉'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateCard(ThemeData theme, UpdateInfo info) {
    final note = _firstNoteLine(info.notes);
    return Card(
      key: const ValueKey('update-banner'),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.system_update_alt, color: theme.colorScheme.onSecondaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Update available · ${info.version}', style: theme.textTheme.titleMedium),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'Not now',
                  onPressed: () => _dismissUpdate(info),
                ),
              ],
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(note, style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                FilledButton(
                  onPressed: () => _openUpdate(info),
                  child: const Text('UPDATE'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _openUpdate(info),
                  child: const Text('WHAT\'S NEW'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// First meaningful line of release notes, with markdown noise stripped.
  String? _firstNoteLine(String notes) {
    for (final line in notes.split('\n')) {
      final cleaned = line.replaceAll(RegExp(r'^[#>\-\*\s]+'), '').trim();
      if (cleaned.isEmpty) continue;
      return cleaned.length > 140 ? '${cleaned.substring(0, 140)}…' : cleaned;
    }
    return null;
  }

  Widget _buildPositionCard(ThemeData theme, User user, PlanState? state) {
    final pendingTest = state?.pendingTest;
    final String position;
    if (pendingTest == 'final') {
      position = 'Week ${widget.plan.lastWeek} complete · Final test due';
    } else if (pendingTest != null) {
      position = 'Week ${(state?.currentWeek ?? 1) - 1} complete · Exhaustion test due';
    } else {
      position = 'Week ${state?.currentWeek ?? '-'} · Day ${state?.currentDay != null ? state!.currentDay! + 1 : '-'}'
          '${widget.plan.hasColumns ? ' · Column ${state?.currentColumn ?? '-'}' : ''}';
    }

    final totalDays = widget.plan.totalWorkoutDays;
    final fraction = totalDays == 0 ? 0.0 : (_planCompletedWorkouts / totalDays).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              user.name.trim().isEmpty ? 'Current Position' : 'Hi ${user.name.trim()} · current position',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(position, style: theme.textTheme.headlineSmall),
            if (pendingTest == null && widget.plan.hasColumns && state?.currentColumn != null)
              Text(
                'Column ${state!.currentColumn}: test result ${widget.plan.columnLabel(state.currentWeek ?? 1, state.currentColumn!)}',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
              ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: fraction, minHeight: 8, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 4),
            Text('${(fraction * 100).round()}% of program workouts completed', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _buildNextUpCard(ThemeData theme, ScheduledSlot slot) {
    final isResume = slot.resumeWorkoutId != null;
    final isTest = slot.kind != 'workout';
    final overdue = slot.dueAt.isBefore(_now);
    final plan = _planFor(slot);
    final last = _lastCompleted;
    final sameDayAsLast = slot.kind == 'workout' && last != null && slot.week == last.week && slot.day == last.day;
    final repeatTarget = (last != null && !_hasIncomplete && !sameDayAsLast) ? last : null;

    final nextUpBody = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(overdue ? 'Due now' : 'Next Up', style: theme.textTheme.titleMedium)),
                Text(_countdown(slot.dueAt), style: theme.textTheme.labelLarge),
              ],
            ),
            const SizedBox(height: 8),
            Text(_slotLabel(slot), style: theme.textTheme.headlineSmall),
            Text(_formatDue(slot.dueAt), style: theme.textTheme.bodyMedium),
            if (plan != null) ...[
              const SizedBox(height: 8),
              InkWell(
                onTap: () => _openPreview(slot, canStart: true),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(plan.shortDescription,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                      Text(nextUpDetailLine(plan), style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ),
            ],
            if (isResume && _resumeTotal != null) ...[
              const SizedBox(height: 8),
              Text(resumeProgressLine(_resumeDone ?? 0, _resumeTotal!, isRun: !widget.plan.isStrength),
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold)),
            ] else if (slot.notes != null) ...[
              const SizedBox(height: 8),
              Text(slot.notes!, style: theme.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: GradientButton(
                    key: const ValueKey('next-up-start'),
                    onPressed: () => _openSlot(slot),
                    label: isResume
                        ? 'RESUME WORKOUT'
                        : isTest
                            ? 'TAKE TEST'
                            : 'START WORKOUT',
                  ),
                ),
                if (plan != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => _openPreview(slot, canStart: true),
                    child: const Text('DETAILS'),
                  ),
                ],
                const SizedBox(width: 4),
                TextButton(
                  onPressed: () => _skipSlot(slot),
                  child: const Text('SKIP'),
                ),
                if (repeatTarget != null || isResume)
                  PopupMenuButton<String>(
                    key: const ValueKey('next-up-menu'),
                    tooltip: 'More actions',
                    onSelected: (value) => _onNextUpMenu(value, slot, repeatTarget),
                    itemBuilder: (_) => [
                      if (repeatTarget != null)
                        PopupMenuItem(
                          value: 'repeat_last',
                          child: Text('Repeat last workout (W${repeatTarget.week} · D${repeatTarget.day + 1})'),
                        ),
                      if (isResume)
                        const PopupMenuItem(value: 'start_over', child: Text('Start this workout over')),
                    ],
                  ),
              ],
            ),
          ],
        );
    return overdue
        ? Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(padding: const EdgeInsets.all(16), child: nextUpBody),
          )
        : GradientBorderCard(child: nextUpBody);
  }

  PlanDay? _planFor(ScheduledSlot slot) {
    if (slot.kind != 'workout' || slot.week == null) return null;
    return widget.plan.planFor(
      week: slot.week!,
      day: slot.day ?? 0,
      column: _planState?.currentColumn ?? 1,
    );
  }

  /// Spec §3.8: show the sets before starting. Only the first pending slot can
  /// be started from the preview; later slots are read-only.
  Future<void> _openPreview(ScheduledSlot slot, {required bool canStart}) async {
    final plan = _planFor(slot);
    if (plan == null) return;

    List<int?>? performed;
    if (slot.resumeWorkoutId != null) {
      final steps = await widget.db.getStepsForWorkout(slot.resumeWorkoutId!);
      if (steps.length == plan.stepCount) performed = steps.map((s) => s.performed).toList();
    }
    if (!mounted) return;

    final start = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => WorkoutPreviewScreen(
          plan: plan,
          performed: performed,
          canStart: canStart,
          unavailableReason: 'Workouts are started in order. This one becomes available after '
              '${_pending.isNotEmpty ? _slotLabel(_pending.first) : 'the previous slot'}.',
        ),
      ),
    );
    if (start == true && mounted) await _openSlot(slot);
  }

  Future<void> _openProgram() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProgramScreen(
          plan: widget.plan,
          db: widget.db,
          initialWeek: (_planState?.currentWeek ?? 1).clamp(1, widget.plan.lastWeek),
          initialColumn: _planState?.currentColumn ?? 1,
        ),
      ),
    );
  }

  // ------------------------------------------------------------ actions

  /// ⋮ actions on the Next Up card: repeat the last completed workout, or
  /// restart an interrupted one from scratch (both reschedule; START stays the
  /// primary action, so nothing begins without a second tap).
  Future<void> _onNextUpMenu(String value, ScheduledSlot slot, Workout? repeatTarget) async {
    final messenger = ScaffoldMessenger.of(context);
    switch (value) {
      case 'repeat_last':
        if (repeatTarget == null) return;
        await widget.progression.repeatLastWorkout();
        await _loadData();
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(
          content: Text('Week ${repeatTarget.week} · Day ${repeatTarget.day + 1} '
              'will repeat at your next workout slot.'),
        ));
        break;
      case 'start_over':
        final week = slot.week;
        final day = slot.day;
        if (week == null || day == null) return;
        await widget.progression.repeatWorkout(week: week, day: day);
        await _loadData();
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(
          content: Text('Week $week · Day ${day + 1} starts fresh at your next workout slot.'),
        ));
        break;
    }
  }

  Future<void> _skipSlot(ScheduledSlot slot) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Skip this slot?'),
        content: Text('${_slotLabel(slot)} will move to your next workout day. '
            'Everything after it shifts along.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('SKIP')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    await widget.rescheduleEngine.handleMissedSlot(slot.id, status: 'skipped');
    await _loadData();
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text('${_slotLabel(slot)} skipped'),
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: 'UNDO',
        onPressed: () async {
          await widget.rescheduleEngine.undoSkip(slot.id);
          await _loadData();
        },
      ),
    ));
  }

  Future<void> _openSlot(ScheduledSlot slot) async {
    switch (slot.kind) {
      case 'exhaustion':
        await _openRoute('/test', {'kind': 'exhaustion', 'slotId': slot.id});
        break;
      case 'final_test':
        await _openRoute('/test', {'kind': 'final', 'slotId': slot.id});
        break;
      default:
        await _openRoute('/workout', {
          'week': slot.week ?? _planState?.currentWeek ?? 1,
          'day': slot.day ?? 0,
          'column': _planState?.currentColumn ?? 1,
          'slotId': slot.id,
          'resumeWorkoutId': slot.resumeWorkoutId,
        });
    }
  }

  Future<void> _openRoute(String route, Map<String, dynamic> args) async {
    final result = await Navigator.pushNamed(context, route, arguments: args);
    if (!mounted) return;
    await _loadData();
    if (result is String && result.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
    }
  }

  // ------------------------------------------------------------ formatting

  String _slotLabel(ScheduledSlot slot) {
    switch (slot.kind) {
      case 'workout':
        return 'Week ${slot.week} · Day ${slot.day != null ? slot.day! + 1 : ''}';
      case 'exhaustion':
        return 'Exhaustion Test (after Week ${slot.week})';
      case 'final_test':
        return 'Final Test: ${widget.plan.finalGoal ?? ''} ${widget.plan.unitNoun}';
      default:
        return 'Workout';
    }
  }

  IconData _slotIcon(String kind) {
    switch (kind) {
      case 'exhaustion':
      case 'final_test':
        return Icons.fitness_center;
      default:
        return Icons.sports_gymnastics;
    }
  }

  String _countdown(DateTime dt) {
    final diff = dt.difference(_now);
    if (diff.isNegative) return 'now';
    if (diff.inDays >= 1) return 'in ${diff.inDays}d ${diff.inHours % 24}h';
    if (diff.inHours >= 1) return 'in ${diff.inHours}h ${diff.inMinutes % 60}m';
    return 'in ${math.max(1, diff.inMinutes)} min';
  }

  String _formatDue(DateTime dt) {
    final time = DateFormat.Hm().format(dt);

    if (dt.isBefore(_now)) {
      final late = _now.difference(dt);
      return late < RescheduleEngine.grace ? 'Due now (scheduled $time)' : 'Overdue';
    }

    final days = RescheduleEngine.startOfDay(dt).difference(RescheduleEngine.startOfDay(_now)).inDays;
    if (days == 0) return 'Today at $time';
    if (days == 1) return 'Tomorrow at $time';
    return '${DateFormat('EEE d MMM').format(dt)} at $time';
  }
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
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Text(value, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(label, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Resume incomplete workout — 2 of 5 sets done"; run plans count segments.
String resumeProgressLine(int done, int total, {required bool isRun}) =>
    'Resume incomplete workout — $done of $total ${isRun ? 'segments' : 'sets'} done';

/// Second line of the Next Up card: column / rest / reps for strength days,
/// segment count and duration for run days.
String nextUpDetailLine(PlanDay day) {
  if (day.isRunDay) return '${day.stepCount} segments · ~${day.estimatedMinutes} min';
  return '${day.columnTitle} · rest ${day.restSeconds} s · min ${day.totalMinReps} reps · ~${day.estimatedMinutes} min';
}
