import 'package:flutter/material.dart';

import '../ble/logger_link.dart';
import '../sync/sync_controller.dart';

/// How to make a logger with older firmware findable (LoggerLink.records is false).
const findOld = 'Hold the logger\'s BOOT button for 2 seconds, until its screen says Transfer.';

/// How to put that logger back to recording.
const backToRecording = 'Hold its BOOT button for 2 seconds to start it again.';

/// When a change made here gets to the logger.
String whenSent(SyncController sync) =>
    sync.link.inReach ? 'It\'s going to the logger now.' : 'The logger gets it at the next sync.';

/// What the app is doing with the logger, at the top of the home screen: the
/// sync that started by itself, what it brought, and whether the logger is
/// recording. Nothing at all when there's no logger about.
class LoggerStrip extends StatelessWidget {
  const LoggerStrip({super.key, required this.sync, required this.onOpen, required this.onTrip});
  final SyncController sync;

  /// Shows the whole sync.
  final VoidCallback onOpen;
  final void Function(int tripId) onTrip;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([sync, sync.link]),
        builder: (context, _) => AnimatedSize(
          duration: const Duration(milliseconds: 250),
          alignment: Alignment.topCenter,
          child: _content(context) ?? const SizedBox(width: double.infinity),
        ),
      );

  Widget? _content(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = sync.summary;
    final here = sync.link.inReach;
    final recording = switch (sync.link.records) {
      true => 'The logger is still recording.',
      false => 'The logger isn\'t recording. $backToRecording',
      null => null,
    };

    if (sync.busy && sync.phase == SyncPhase.transferring) {
      final frac = sync.totalBytes == 0 ? null : sync.receivedBytes / sync.totalBytes;
      return _card(
        context,
        leading: const Icon(Icons.sync_rounded),
        title: frac == null ? 'Syncing' : 'Syncing, ${(frac * 100).floor()}%',
        body: 'Keep the phone near the logger.',
        progress: LinearProgressIndicator(value: frac, borderRadius: BorderRadius.circular(4)),
      );
    }
    if (sync.phase == SyncPhase.failed && !sync.busy) {
      return _card(
        context,
        colour: cs.errorContainer,
        leading: const Icon(Icons.sync_problem_rounded),
        title: 'The sync didn\'t finish',
        body: here && sync.link.records == false ? recording : 'Whatever arrived is saved. The rest comes next time.',
        action: IconButton(
            tooltip: 'Dismiss', icon: const Icon(Icons.close_rounded), onPressed: sync.dismiss),
      );
    }
    if (!here) return null;
    if (sync.busy || sync.link.state == LinkState.connecting || sync.link.state == LinkState.looking) {
      return _card(
        context,
        leading: const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
        title: 'Found the logger',
      );
    }
    final done = sync.phase == SyncPhase.done;
    final trips = s.tripIds.length;
    final trip = s.tripIds.isEmpty ? null : (s.tripIds.toList()..sort()).last;
    return _card(
      context,
      leading: Icon(done && s.unreadFiles > 0 ? Icons.sync_problem_rounded : Icons.check_circle_rounded),
      title: !done
          ? 'The logger is nearby'
          : s.unreadFiles > 0
              ? 'Synced, but something couldn\'t be read'
              : trips > 0
                  ? 'Synced: ${trips == 1 ? '1 trip' : '$trips trips'}, '
                      '${s.newCatches} new ${s.newCatches == 1 ? 'catch' : 'catches'}'
                  : 'Everything is synced',
      body: recording,
      action: done && trip != null ? TextButton(onPressed: () => onTrip(trip), child: const Text('View')) : null,
    );
  }

  Widget _card(BuildContext context,
      {required Widget leading, required String title, String? body, Widget? progress, Widget? action, Color? colour}) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Card(
        color: colour ?? cs.primaryContainer,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(children: [
              leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: t.titleSmall),
                  if (body != null) ...[const SizedBox(height: 2), Text(body, style: t.bodySmall)],
                  if (progress != null) Padding(padding: const EdgeInsets.only(top: 8, right: 8), child: progress),
                ]),
              ),
              ?action,
            ]),
          ),
        ),
      ),
    );
  }
}
