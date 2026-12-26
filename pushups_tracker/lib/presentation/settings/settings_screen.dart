import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import '../../data/database.dart';
import '../../data/plan.dart';
import '../../domain/models/units.dart';
import '../../services/app_settings.dart';
import '../../services/export_service.dart';
import '../../services/import_service.dart';
import '../../services/notification_service.dart';
import '../../services/plan_activation_service.dart';
import '../../services/progression_service.dart';
import '../../services/reschedule_engine.dart';
import '../../services/session_store.dart';
import '../../services/update_service.dart';
import 'package:share_plus/share_plus.dart';

import '../../services/voice_coach.dart';
import '../../services/voice_log.dart';
import '../../services/wear_protocol.dart';
import '../../services/wear_sync_service.dart';
import '../plan_picker/plan_picker_screen.dart';
import '../program/program_screen.dart';
import '../schedule/schedule_screen.dart';
import '../widgets/profile_form.dart';
import '../widgets/update_dialog.dart';
import 'profile_edit_screen.dart';

/// Spec §3.7: profile, sound/haptics, keep-awake, manual column override,
/// repeat a week, export, reset program.
class SettingsScreen extends StatefulWidget {
  final AppDatabase db;
  final Plan plan;
  final ActivePlan activePlan;
  final PlanActivationService planActivation;
  final RescheduleEngine rescheduleEngine;
  final AppSettings settings;
  final ProgressionService progression;
  final ExportService exportService;
  final SessionStore sessionStore;
  final NotificationService notifications;
  final VoiceCoach? voice;
  final UpdateService? updateService;

  /// Konatus Watch status (About section); hidden when unavailable (iOS).
  final WearSyncService? wearSync;

  const SettingsScreen({
    super.key,
    required this.db,
    required this.plan,
    required this.activePlan,
    required this.planActivation,
    required this.rescheduleEngine,
    required this.settings,
    required this.progression,
    required this.exportService,
    required this.sessionStore,
    required this.notifications,
    this.voice,
    this.updateService,
    this.wearSync,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  User? _user;
  PlanState? _planState;
  bool _busy = false;
  String? _version;
  WearStatus? _wear;

  @override
  void initState() {
    super.initState();
    _loadUser();
    _loadVersion();
    _loadWear();
  }

  Future<void> _loadWear() async {
    final sync = widget.wearSync;
    if (sync == null || !sync.available) return;
    final status = await sync.status();
    if (mounted) setState(() => _wear = status);
  }

  /// Tapping the watch tile re-syncs (drain + publish) and refreshes it.
  Future<void> _syncWatch() async {
    final sync = widget.wearSync;
    if (sync == null) return;
    await sync.sync();
    await _loadWear();
  }

  Future<void> _loadVersion() async {
    final service = widget.updateService;
    if (service == null) return;
    try {
      final version = await service.currentVersion();
      if (mounted) setState(() => _version = version);
    } catch (_) {
      // Version display is cosmetic; never block Settings on it.
    }
  }

  Future<void> _loadUser() async {
    final user = await widget.db.getUser();
    final planState = await widget.db.getActivePlanState();
    if (mounted) {
      setState(() {
        _user = user;
        _planState = planState;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: widget.settings,
        builder: (context, _) {
          final s = widget.settings;
          return ListView(
            children: [
              const _SectionHeader('Plan'),
              ListTile(
                leading: Icon(planKindIcon(widget.plan.kind)),
                title: Text(widget.plan.name),
                subtitle: Text(_planState == null
                    ? 'Not active'
                    : 'Active · ${PlanActivationService.positionLabel(_planState!)}'),
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('Switch plan'),
                subtitle: const Text(
                    'Pauses this plan — resume it later where you left off'),
                trailing: const Icon(Icons.chevron_right),
                enabled: _user != null && !_busy,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PlanPickerScreen(
                      db: widget.db,
                      activePlan: widget.activePlan,
                      activation: widget.planActivation,
                    ),
                  ),
                ),
              ),
              const Divider(),
              const _SectionHeader('Profile'),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(_user == null || _user!.name.trim().isEmpty
                    ? 'Your profile'
                    : _user!.name),
                subtitle: Text(_profileSummary()),
                trailing: const Icon(Icons.chevron_right),
                enabled: _user != null && !_busy,
                onTap: _editProfile,
              ),
              ListTile(
                key: const ValueKey('settings-schedule'),
                leading: const Icon(Icons.event_repeat_outlined),
                title: const Text('Workout days & time'),
                subtitle: Text(_scheduleSummary()),
                trailing: const Icon(Icons.chevron_right),
                enabled: _user != null && !_busy,
                onTap: _editSchedule,
              ),
              ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('View program'),
                subtitle: const Text(
                    'Every week, day and column, plus the test gates'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProgramScreen(
                      plan: widget.plan,
                      db: widget.db,
                      initialWeek: (_planState?.currentWeek ?? 1)
                          .clamp(1, widget.plan.lastWeek),
                      initialColumn: _planState?.currentColumn ?? 1,
                    ),
                  ),
                ),
              ),
              const Divider(),
              const _SectionHeader('Appearance'),
              ListTile(
                key: const ValueKey('settings-theme'),
                leading: const Icon(Icons.brightness_6_outlined),
                title: const Text('Theme'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Follow the phone, or pin light / dark'),
                    const SizedBox(height: 8),
                    SegmentedButton<ThemeSetting>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                            value: ThemeSetting.system, label: Text('System')),
                        ButtonSegment(
                            value: ThemeSetting.light, label: Text('Light')),
                        ButtonSegment(
                            value: ThemeSetting.dark, label: Text('Dark')),
                      ],
                      selected: {s.theme},
                      onSelectionChanged: (v) => s.setTheme(v.single),
                    ),
                  ],
                ),
              ),
              const Divider(),
              const _SectionHeader('Workout session'),
              SwitchListTile(
                title: const Text('Haptic feedback'),
                subtitle:
                    const Text('Vibrate on each rep and when a rest ends'),
                value: s.haptics,
                onChanged: s.setHaptics,
              ),
              SwitchListTile(
                title: const Text('Countdown sound'),
                subtitle:
                    const Text('Tick during the last 3 seconds of a rest'),
                value: s.sound,
                onChanged: s.setSound,
              ),
              SwitchListTile(
                title: const Text('Keep screen awake'),
                subtitle: const Text(
                    'Prevent the screen from locking during a workout'),
                value: s.keepAwake,
                onChanged: s.setKeepAwake,
              ),
              SwitchListTile(
                title: const Text('Timer alerts'),
                subtitle: const Text(
                    'Notification when a rest or a run segment ends while the screen is off'),
                value: s.timerAlerts,
                onChanged: s.setTimerAlerts,
              ),
              SwitchListTile(
                key: const ValueKey('settings-voice'),
                secondary: const Icon(Icons.record_voice_over_outlined),
                title: const Text('Coach voice'),
                subtitle: Text(widget.voice?.ready == true
                    ? '${widget.voice!.label} announces every set, segment and rest'
                    : 'Voice pack not available in this build'),
                value: s.voiceAnnouncements,
                onChanged: widget.voice?.ready == true
                    ? s.setVoiceAnnouncements
                    : null,
              ),
              ListTile(
                key: const ValueKey('settings-voice-preview'),
                leading: const Icon(Icons.play_circle_outline),
                title: const Text('Preview the coach voice'),
                subtitle: const Text(
                    'Serie dos de cinco: doce flexiones. Descanso: sesenta segundos.'),
                enabled: widget.voice?.ready == true && !_busy,
                onTap: () => widget.voice?.preview(),
              ),
              ListTile(
                key: const ValueKey('settings-voice-log'),
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Coach voice log'),
                subtitle: const Text('Last announcements, for troubleshooting'),
                onTap: _showVoiceLog,
              ),
              ListTile(
                key: const ValueKey('settings-units'),
                title: const Text('Units'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Distances in km/mi · body weight in kg/lb'),
                    const SizedBox(height: 8),
                    SegmentedButton<UnitSystem>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                            value: UnitSystem.metric, label: Text('Metric')),
                        ButtonSegment(
                            value: UnitSystem.imperial,
                            label: Text('Imperial')),
                      ],
                      selected: {s.units},
                      onSelectionChanged: (v) => s.setUnits(v.single),
                    ),
                  ],
                ),
              ),
              const Divider(),
              const _SectionHeader('Program (advanced)'),
              if (widget.plan.hasColumns)
                ListTile(
                  leading: const Icon(Icons.view_column_outlined),
                  title: const Text('Column override'),
                  subtitle: Text(_user == null
                      ? '—'
                      : 'Currently Column ${_planState?.currentColumn ?? '-'}. Normally set by test results only.'),
                  enabled: _user != null && !_busy,
                  onTap: _overrideColumn,
                ),
              ListTile(
                leading: const Icon(Icons.replay),
                title: const Text('Repeat a week'),
                subtitle: const Text('Go back to Day 1 of an earlier week'),
                enabled: _user != null && !_busy,
                onTap: _repeatWeek,
              ),
              const Divider(),
              const _SectionHeader('Data'),
              ListTile(
                key: const ValueKey('settings-export-json'),
                leading: const Icon(Icons.file_download_outlined),
                title: const Text('Export backup (JSON)'),
                subtitle: const Text(
                    'Profile, settings and progress in every program — one file'),
                enabled: !_busy,
                onTap: _exportJson,
              ),
              ListTile(
                key: const ValueKey('settings-import-json'),
                leading: const Icon(Icons.file_upload_outlined),
                title: const Text('Import backup (JSON)'),
                subtitle: const Text(
                    'Restores a Konatus backup, replacing all data on this phone'),
                enabled: !_busy,
                onTap: _importJson,
              ),
              ListTile(
                leading: const Icon(Icons.ios_share),
                title: const Text('Export data'),
                subtitle: const Text(
                    'CSV per table + JSON backup via the share sheet'),
                enabled: !_busy,
                onTap: _export,
              ),
              ListTile(
                leading:
                    Icon(Icons.delete_forever, color: theme.colorScheme.error),
                title: Text('Reset program',
                    style: TextStyle(color: theme.colorScheme.error)),
                subtitle: const Text(
                    'Deletes all history and starts onboarding again'),
                enabled: !_busy,
                onTap: _resetProgram,
              ),
              const Divider(),
              const _SectionHeader('About'),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Konatus'),
                subtitle:
                    Text(_version == null ? 'Version —' : 'Version $_version'),
              ),
              if (_wear?.available ?? false)
                ListTile(
                  key: const ValueKey('settings-watch-status'),
                  leading: const Icon(Icons.watch_outlined),
                  title: const Text('Konatus Watch'),
                  subtitle: Text(watchStatusLine(_wear!)),
                  trailing: const Icon(Icons.sync),
                  onTap: _syncWatch,
                ),
              ListTile(
                key: const ValueKey('settings-check-updates'),
                leading: const Icon(Icons.system_update_alt),
                title: const Text('Check for updates'),
                subtitle: const Text('Downloads the latest APK from GitHub'),
                trailing: const Icon(Icons.chevron_right),
                enabled:
                    _version != null && !_busy && widget.updateService != null,
                onTap: _checkUpdates,
              ),
              const SizedBox(height: 24),
              Center(
                child: Text(
                  'Plan: ${widget.plan.name} · data v${widget.plan.version}'
                  '${widget.plan.source != null ? ' · ${widget.plan.source}' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------ actions

  String _profileSummary() {
    final u = _user;
    if (u == null) return '—';
    final parts = <String>[
      if (u.age != null) '${u.age} years',
      if (u.weightKg != null) formatWeight(u.weightKg!, widget.settings.units),
      if (u.sex != 'unspecified') ProfileData.sexLabel(u.sex),
    ];
    return parts.isEmpty
        ? 'Optional · add your name, age and weight'
        : parts.join(' · ');
  }

  String _scheduleSummary() {
    final u = _user;
    if (u == null) return '—';
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final days = RescheduleEngine.parseDays(u.daysOfWeek).toList()..sort();
    return '${days.map((d) => names[d - 1]).join(' · ')} · ${u.timeOfDay}';
  }

  Future<void> _editSchedule() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScheduleScreen(
          db: widget.db,
          rescheduleEngine: widget.rescheduleEngine,
          notifications: widget.notifications,
        ),
      ),
    );
    await _loadUser();
  }

  Future<void> _editProfile() async {
    final user = _user;
    if (user == null) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
          builder: (_) => ProfileEditScreen(
              db: widget.db, user: user, units: widget.settings.units)),
    );
    if (saved == true) await _loadUser();
  }

  Future<void> _overrideColumn() async {
    final current = _planState?.currentColumn ?? 1;
    final nCols = widget.plan.columnCount(_planState?.currentWeek ?? 1);
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Column override'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'Columns are meant to change only at week boundaries, based on test results. '
              'Overriding applies from your next workout. Use this if a column feels clearly too easy or too hard.',
            ),
          ),
          for (var c = 1; c <= nCols; c++)
            ListTile(
              leading: Icon(c == current
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off),
              title: Text('Column $c'),
              onTap: () => Navigator.pop(ctx, c),
            ),
        ],
      ),
    );
    if (chosen == null || chosen == current) return;
    await _run(() => widget.progression.overrideColumn(chosen),
        'Column set to $chosen for your next workout');
  }

  Future<void> _repeatWeek() async {
    final state = _planState;
    if (state == null) return;
    final maxWeek = (state.pendingTest != null
            ? (state.currentWeek ?? 1) - 1
            : (state.currentWeek ?? 1))
        .clamp(1, widget.plan.lastWeek);
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Repeat which week?'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
                'Your schedule restarts at Day 1 of the chosen week, tomorrow or later. '
                'Completed workouts stay in your history.'),
          ),
          for (var w = 1; w <= maxWeek; w++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, w),
              child: Text('Week $w'),
            ),
        ],
      ),
    );
    if (chosen == null) return;
    await _run(() => widget.progression.repeatWeek(chosen),
        'Schedule rebuilt from Week $chosen, Day 1');
  }

  Future<void> _checkUpdates() async {
    final service = widget.updateService;
    if (service == null || _busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final info = await service.check();
      if (!mounted) return;
      setState(() => _busy = false);
      if (info == null) {
        messenger.showSnackBar(SnackBar(
          content: Text(
              'Konatus is up to date${_version == null ? '' : ' (v$_version)'}'),
        ));
        return;
      }
      await showUpdateDialog(context,
          service: service, info: info, currentVersion: _version);
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger
          .showSnackBar(SnackBar(content: Text('Update check failed: $e')));
    }
  }

  Future<void> _showVoiceLog() async {
    final entries = VoiceLog.entries();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Coach voice log'),
        content: SizedBox(
          width: 460,
          child: entries.isEmpty
              ? const Text('No voice activity yet.')
              : SingleChildScrollView(
                  child: SelectableText(
                    VoiceLog.dump(),
                    style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                  ),
                ),
        ),
        actions: [
          if (entries.isNotEmpty)
            TextButton(
              onPressed: () async {
                await SharePlus.instance.share(
                    ShareParams(text: VoiceLog.dump(), subject: 'Konatus voice log'));
              },
              child: const Text('SHARE'),
            ),
          if (entries.isNotEmpty)
            TextButton(
              onPressed: () async {
                await VoiceLog.clear();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('CLEAR'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CLOSE')),
        ],
      ),
    );
  }

  Future<void> _export() async {
    await _run(() async {
      final n = await widget.exportService.shareExport();
      return '$n files exported';
    }, null);
  }

  Future<void> _exportJson() async {
    await _run(() async {
      await widget.exportService.shareJsonBackup();
      return 'Backup ready — save or share the JSON file';
    }, null);
  }

  /// Picks a Konatus backup JSON, shows what it contains, then replaces all
  /// local data with it and jumps to a fresh home (so every screen reloads).
  Future<void> _importJson() async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);

    XFile? file;
    try {
      file = await openFile(acceptedTypeGroups: const [_backupTypeGroup]);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open the file picker: $e')));
      return;
    }
    if (file == null || !mounted) return;

    final service = ImportService(widget.db, settings: widget.settings);
    final String source;
    final BackupContents contents;
    try {
      source = await file.readAsString();
      contents = service.inspect(source);
    } on BackupFormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not read the backup: $e')));
      return;
    }
    if (!mounted) return;

    final date = contents.exportedAt;
    final exported = date == null
        ? ''
        : 'Backup from ${date.year}-${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}.\n';
    final programs = contents.planIds.map(_backupPlanName).join(', ');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import backup?'),
        content: Text(
          '$exported'
          'It contains: ${contents.summaryLine}'
          '${programs.isEmpty ? '' : ' · programs: $programs'}.\n\n'
          'Importing REPLACES everything on this phone: profile, settings and '
          'progress in every program. An unfinished workout is discarded. '
          'Export a backup first if you are not sure.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('REPLACE MY DATA'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final imported = await service.importJson(source);
      await widget.sessionStore.clear();
      await widget.activePlan.syncFrom(widget.db);
      try {
        await widget.rescheduleEngine.refreshNotifications();
      } catch (_) {
        // Reminders are best effort; the imported data is what matters.
      }
      if (!mounted) return;
      setState(() => _busy = false);
      final user = await widget.db.getUser();
      if (!mounted) return;
      messenger.showSnackBar(
          SnackBar(content: Text('Backup imported: ${imported.summaryLine}')));
      final route = (user?.onboardingComplete ?? false) ? '/dashboard' : '/onboarding';
      Navigator.of(context).pushNamedAndRemoveUntil(route, (_) => false);
    } on BackupFormatException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    }
  }

  String _backupPlanName(String planId) {
    for (final p in widget.activePlan.all) {
      if (p.id == planId) return p.name;
    }
    return planId;
  }

  Future<void> _resetProgram() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset program?'),
        content: const Text(
          'This permanently deletes your schedule, all workouts and all test results on this device. '
          'Consider exporting your data first.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE EVERYTHING'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.notifications.cancelAll();
      await widget.sessionStore.clear();
      await widget.settings.reset();
      await widget.db.resetAll();
      if (!mounted) return;
      Navigator.of(context)
          .pushNamedAndRemoveUntil('/onboarding', (_) => false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Reset failed: $e')));
    }
  }

  /// Runs an async action with a busy guard and surfaces the outcome.
  Future<void> _run(
      Future<Object?> Function() action, String? successMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await action();
      final text = successMessage ?? (result is String ? result : null);
      if (text != null) messenger.showSnackBar(SnackBar(content: Text(text)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      await _loadUser();
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// Files offered by the import picker: only `.json` documents.
const _backupTypeGroup = XTypeGroup(
  label: 'Konatus backup (JSON)',
  extensions: ['json'],
  mimeTypes: ['application/json'],
  uniformTypeIdentifiers: ['public.json'],
);

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              letterSpacing: 1.1,
            ),
      ),
    );
  }
}

/// One-line watch status for Settings → About, e.g.
/// "Connected · Sent: Week 3 · Day 1 · Last result: applied".
String watchStatusLine(WearStatus s) {
  final parts = <String>[
    switch (s.watchConnected) {
      true => s.watchName == null ? 'Connected' : 'Connected to ${s.watchName}',
      false => 'Not connected',
      null => 'Status unknown',
    },
    switch (s.lastKind) {
      WearProtocol.kindInterval => 'Sent: ${s.lastSubtitle ?? 'workout'}',
      WearProtocol.kindGate => 'Sent: continue on phone',
      WearProtocol.kindNone => 'Sent: no workout',
      _ => 'Nothing sent yet',
    },
    if (s.pendingResults > 0) '${s.pendingResults} result${s.pendingResults == 1 ? '' : 's'} waiting',
    if (s.recent.isNotEmpty) 'Last result: ${_outcomeLabel(s.recent.last.outcome)}',
  ];
  return parts.join(' · ');
}

String _outcomeLabel(String outcome) => switch (outcome) {
      'received' => 'received',
      'applied' => 'applied',
      'duplicate' => 'already saved',
      'recorded_only' => 'saved to history only',
      'rejected' => 'rejected',
      _ => outcome,
    };
