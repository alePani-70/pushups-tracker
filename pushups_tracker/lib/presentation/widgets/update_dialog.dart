import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../services/update_service.dart';

/// Shows the release notes of [info] with the in-app update action.
Future<void> showUpdateDialog(
  BuildContext context, {
  required UpdateService service,
  required UpdateInfo info,
  String? currentVersion,
}) async {
  final install = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Konatus ${info.version}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                currentVersion == null
                    ? 'Update available'
                    : 'Installed $currentVersion · new ${info.version}'
                        '${info.sizeLabel.isEmpty ? '' : ' · ${info.sizeLabel}'}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Text(info.notes.trim().isEmpty ? 'No release notes for this version.' : info.notes.trim()),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('LATER')),
        if (Platform.isAndroid)
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('UPDATE')),
        if (!Platform.isAndroid)
          FilledButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CLOSE')),
      ],
    ),
  );
  if (install != true || !context.mounted) return;
  await runInAppUpdate(context, service: service, info: info);
}

/// Downloads the APK and opens Android's installer, reporting progress.
Future<void> runInAppUpdate(
  BuildContext context, {
  required UpdateService service,
  required UpdateInfo info,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final outcome = await showDialog<UpdateProgress>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateProgressDialog(stream: service.downloadAndInstall(info), info: info),
  );
  if (outcome == null) return;
  if (outcome.phase == UpdatePhase.failed) {
    messenger.showSnackBar(SnackBar(content: Text(outcome.message ?? 'Update failed.')));
  }
}

class _UpdateProgressDialog extends StatefulWidget {
  final Stream<UpdateProgress> stream;
  final UpdateInfo info;

  const _UpdateProgressDialog({required this.stream, required this.info});

  @override
  State<_UpdateProgressDialog> createState() => _UpdateProgressDialogState();
}

class _UpdateProgressDialogState extends State<_UpdateProgressDialog> {
  StreamSubscription<UpdateProgress>? _sub;
  UpdateProgress _progress = const UpdateProgress(UpdatePhase.downloading, percent: 0);
  bool _installerOpened = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen((event) {
      if (!mounted) return;
      setState(() {
        _progress = event;
        if (event.phase == UpdatePhase.installing) _installerOpened = true;
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = _progress.phase == UpdatePhase.failed;
    final done = _progress.phase == UpdatePhase.done;
    final installing = _progress.phase == UpdatePhase.installing;
    final percent = _progress.percent;

    final String label;
    switch (_progress.phase) {
      case UpdatePhase.downloading:
        label = percent == null
            ? 'Downloading ${widget.info.version}…'
            : 'Downloading ${widget.info.version}… $percent%';
        break;
      case UpdatePhase.installing:
        label = 'Opening the installer…';
        break;
      case UpdatePhase.done:
        label = 'Update installed.';
        break;
      case UpdatePhase.failed:
        label = _progress.message ?? 'Update failed.';
        break;
    }

    return PopScope(
      canPop: failed || done || _installerOpened,
      child: AlertDialog(
        title: Text(failed ? 'Update failed' : 'Updating Konatus'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!failed && !done) ...[
              LinearProgressIndicator(
                value: _progress.fraction ?? (installing ? null : 0),
                minHeight: 8,
              ),
              const SizedBox(height: 12),
            ],
            Text(label),
            if (installing) ...[
              const SizedBox(height: 12),
              Text(
                'Android will ask you to confirm the install. Reopen Konatus after it finishes.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (failed) ...[
              const SizedBox(height: 8),
              Text(
                'Retry from Settings → Check for updates.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
        actions: [
          if (failed || done || installing)
            TextButton(
              onPressed: () => Navigator.pop(context, _progress),
              child: Text(done || installing ? 'CERRAR' : 'CERRAR'),
            ),
        ],
      ),
    );
  }
}
