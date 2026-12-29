import 'dart:async';

import 'package:flutter/material.dart';

import '../firmware/firmware_controller.dart';
import '../sync/sync_controller.dart';
import '../update/app_update.dart';

/// The two notices at the top of the home screen (docs/releases.md, "Two
/// notices"): one for the app, and one for the logger once it's in reach. Each
/// has one button, and shows how the update is going in the same place.
class AppUpdateNotice extends StatelessWidget {
  const AppUpdateNotice({super.key, required this.updater});
  final AppUpdater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: updater,
        builder: (context, _) => _content() ?? const SizedBox.shrink(),
      );

  Widget? _content() {
    final r = updater.update;
    if (r == null) return null;
    switch (updater.phase) {
      case UpdatePhase.downloading:
        final frac = r.apkSize == 0 ? null : (updater.received / r.apkSize).clamp(0.0, 1.0);
        return _Notice(
          title: frac == null ? 'Updating the app' : 'Updating the app, ${(frac * 100).floor()}%',
          body: 'Downloading it now.',
          progress: frac,
          working: true,
        );
      case UpdatePhase.installing:
        return const _Notice(
          title: 'Updating the app',
          body: 'Tap Update if your phone asks. The app closes to finish. If it doesn\'t come back by itself, open it again.',
          working: true,
        );
      case UpdatePhase.needsPermission:
        return _Notice(
          title: 'Your phone needs your OK, just once',
          body: 'Turn on "Allow from this source", then come back here. The update carries on by itself.',
          button: 'Open settings',
          onPressed: updater.openInstallSettings,
        );
      case UpdatePhase.failed:
        return _Notice(
          title: 'The app didn\'t update',
          body: updater.error,
          error: true,
          button: 'Try again',
          onPressed: updater.install,
        );
      case UpdatePhase.idle:
      case UpdatePhase.checking:
      case UpdatePhase.upToDate:
      case UpdatePhase.available:
        return _Notice(
          title: 'App update available',
          body: 'There\'s a new version of The Big League.',
          button: 'Update now',
          onPressed: updater.install,
        );
    }
  }
}

class LoggerUpdateNotice extends StatelessWidget {
  const LoggerUpdateNotice({super.key, required this.firmware, required this.sync});
  final FirmwareController firmware;
  final SyncController sync;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([firmware, sync, sync.link]),
        builder: (context, _) => _content() ?? const SizedBox.shrink(),
      );

  Widget? _content() {
    final f = firmware;
    void update() => unawaited(f.updateToBundled());
    if (f.busy && f.installing != null) {
      final sending = f.phase == FirmwarePhase.updating && f.total > 0;
      final frac = sending ? (f.sent / f.total).clamp(0.0, 1.0) : null;
      return _Notice(
        title: frac == null ? 'Updating the logger' : 'Updating the logger, ${(frac * 100).floor()}%',
        body: 'Keep the phone near the logger.',
        progress: frac,
        working: true,
      );
    }
    if (f.outcome == UpdateOutcome.restarting) {
      return const _Notice(
        title: 'Updating the logger',
        body: 'The logger is restarting and checking itself. It takes about a minute.',
        working: true,
      );
    }
    if (f.outcome == UpdateOutcome.updated) {
      return _Notice(title: 'The logger is up to date', done: true, onDismiss: f.dismiss);
    }
    if (f.outcome == UpdateOutcome.failed) {
      return _Notice(
        title: 'The logger didn\'t update',
        body: f.problem,
        error: true,
        button: 'Try again',
        onPressed: update,
        onDismiss: f.dismiss,
      );
    }
    if (f.busy || sync.busy || !sync.link.inReach || !sync.firmwareUpdateAvailable) return null;
    return _Notice(
      title: 'Logger update available',
      body: sync.loggerRolledBack
          ? 'The last try didn\'t work, so the logger went back to how it was.'
          : 'Keep the phone near the logger. It takes about 2 minutes.',
      button: sync.loggerRolledBack ? 'Try again' : 'Update now',
      onPressed: update,
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.title,
    this.body,
    this.button,
    this.onPressed,
    this.onDismiss,
    this.progress,
    this.working = false,
    this.done = false,
    this.error = false,
  });
  final String title;
  final String? body;
  final String? button;
  final VoidCallback? onPressed;
  final VoidCallback? onDismiss;

  /// How far along, or null while [working] if it can't say.
  final double? progress;
  final bool working;
  final bool done;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Card(
        color: error ? cs.errorContainer : cs.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(error
                  ? Icons.error_outline_rounded
                  : done
                      ? Icons.check_circle_rounded
                      : Icons.system_update_rounded),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: t.titleSmall),
                  if (body != null) ...[const SizedBox(height: 2), Text(body!, style: t.bodySmall)],
                ]),
              ),
              if (onDismiss != null)
                IconButton(tooltip: 'Dismiss', icon: const Icon(Icons.close_rounded), onPressed: onDismiss),
            ]),
            if (working)
              Padding(
                padding: const EdgeInsets.only(top: 10, right: 4),
                child: LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(4)),
              ),
            if (button != null) ...[
              const SizedBox(height: 10),
              FilledButton(onPressed: onPressed, child: Text(button!)),
            ],
          ]),
        ),
      ),
    );
  }
}
