import 'package:flutter/material.dart';

import '../update/app_update.dart';
import 'format.dart';

/// Menu > App updates: the installed version, stable or beta, and installing
/// a newer build from GitHub (docs/releases.md, "App updates").
class AppUpdateScreen extends StatefulWidget {
  const AppUpdateScreen({super.key, required this.updater});
  final AppUpdater updater;

  static Route<void> route(AppUpdater updater) =>
      MaterialPageRoute(builder: (_) => AppUpdateScreen(updater: updater));

  @override
  State<AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<AppUpdateScreen> with WidgetsBindingObserver {
  AppUpdater get u => widget.updater;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    u.addListener(_changed);
    if (!u.busy && u.phase != UpdatePhase.available) u.check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    u.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Android's "Install unknown apps" switch.
    if (state == AppLifecycleState.resumed) u.resumed();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final installed = u.installed;
    final r = u.update;
    return Scaffold(
      appBar: AppBar(title: const Text('App updates')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.phone_android_rounded),
            title: const Text('This phone has'),
            subtitle: Text(installed == null ? '…' : installed.versionName),
          ),
        ),
        const SizedBox(height: 8),
        Text('Updates to get', style: t.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Stable'), icon: Icon(Icons.verified_outlined)),
            ButtonSegment(value: true, label: Text('Beta too'), icon: Icon(Icons.science_outlined)),
          ],
          selected: {u.beta},
          onSelectionChanged: u.busy ? null : (s) => u.setBeta(s.first),
        ),
        const SizedBox(height: 6),
        Text(
            u.beta
                ? 'Beta builds come from pull requests, before they\'re merged. Android can\'t go back to an '
                    'older build, so after a beta you stay on it until a newer build comes out.'
                : 'Stable builds come from main.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 16),
        _status(context),
        if (r != null && (u.phase == UpdatePhase.available || u.phase == UpdatePhase.failed)) ...[
          const SizedBox(height: 12),
          _releaseCard(context, r),
        ],
        const SizedBox(height: 24),
        Row(children: [
          TextButton.icon(
            onPressed: u.busy ? null : () => u.check(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Check now'),
          ),
          const Spacer(),
          TextButton(onPressed: u.openReleasesPage, child: const Text('Releases page')),
        ]),
        if (u.checkedAt != null)
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text('Last checked ${Fmt.time(u.checkedAt!.toLocal())}, ${Fmt.dayShort(u.checkedAt!.toLocal())}',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: 16),
        Text('If an update ever breaks this screen, download the APK from the releases page in the browser '
            'and open it. Your trips are kept.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _status(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    switch (u.phase) {
      case UpdatePhase.idle:
      case UpdatePhase.checking:
        return const ListTile(
            leading: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            title: Text('Checking GitHub…'));
      case UpdatePhase.upToDate:
        return ListTile(
            leading: Icon(Icons.check_circle_rounded, color: cs.primary), title: const Text('This is the newest build'));
      case UpdatePhase.available:
        return const SizedBox.shrink();
      case UpdatePhase.downloading:
        final total = u.update?.apkSize ?? 0;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Downloading ${_mb(u.received)} of ${_mb(total)}'),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: total == 0 ? null : u.received / total),
        ]);
      case UpdatePhase.needsPermission:
        return Card(
          color: cs.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Android needs your OK, once, for Catch Log to install its own updates. '
                  'Turn on "Allow from this source", then come back here.'),
              const SizedBox(height: 12),
              FilledButton(onPressed: u.openInstallSettings, child: const Text('Open settings')),
            ]),
          ),
        );
      case UpdatePhase.installing:
        return const ListTile(
            leading: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            title: Text('Installing'),
            subtitle: Text('Tap Update if Android asks. The app closes and opens on the new build.'));
      case UpdatePhase.failed:
        return ListTile(
            leading: Icon(Icons.error_outline_rounded, color: cs.error),
            title: const Text('That didn\'t work'),
            subtitle: Text(u.error ?? ''));
    }
  }

  Widget _releaseCard(BuildContext context, AppRelease r) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(r.beta ? 'Beta ${r.tag}' : r.tag, style: t.titleMedium)),
            if (r.beta) Chip(label: const Text('Beta'), visualDensity: VisualDensity.compact),
          ]),
          const SizedBox(height: 6),
          Text(r.notes.trim().isEmpty ? 'No notes.' : r.notes.trim(), style: t.bodyMedium),
          const SizedBox(height: 6),
          Text(
              '${_mb(r.apkSize)}'
              '${r.published == null ? '' : ' · built ${Fmt.dayShort(r.published!.toLocal())} ${Fmt.time(r.published!.toLocal())}'}',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: u.busy ? null : u.install,
            icon: const Icon(Icons.system_update_rounded),
            label: Text(u.phase == UpdatePhase.failed ? 'Try again' : 'Download and install'),
          ),
        ]),
      ),
    );
  }

  static String _mb(int bytes) => '${(bytes / 1e6).toStringAsFixed(1)} MB';
}

/// The banner on the home screen when an update is waiting.
class UpdateWaitingCard extends StatelessWidget {
  const UpdateWaitingCard({super.key, required this.updater});
  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    final r = updater.update!;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      // The trip meter card below has no top padding of its own.
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Card(
        color: cs.primaryContainer,
        child: ListTile(
          leading: const Icon(Icons.system_update_rounded),
          title: Text('Update ready: ${r.beta ? 'beta ' : ''}build ${r.build}'),
          subtitle: Text(r.summary.isEmpty ? 'Tap to see what\'s new' : r.summary, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(AppUpdateScreen.route(updater)),
        ),
      ),
    );
  }
}
