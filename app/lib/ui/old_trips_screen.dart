import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/my_maps.dart';
import '../core/place_time.dart';
import '../data/repository.dart';
import '../main.dart';
import 'format.dart';
import 'trip_screen.dart';

/// Settings > Old trips: pick GPX files or paste a Google My Maps link, check
/// what's in it, add it as a trip. Each one can be removed again on its own.
class OldTripsScreen extends StatefulWidget {
  const OldTripsScreen({super.key, this.pickFiles = _pick});

  /// Opens the phone's file picker. No type filter: phones disagree on what a
  /// GPX file is. Tests pass their own.
  final Future<List<XFile>> Function() pickFiles;
  static Future<List<XFile>> _pick() => openFiles();

  static Route<void> route() => MaterialPageRoute(builder: (_) => const OldTripsScreen());

  @override
  State<OldTripsScreen> createState() => _OldTripsScreenState();
}

class _OldTripsScreenState extends State<OldTripsScreen> {
  final _link = TextEditingController();
  bool _started = false;
  late AppServices _services;
  List<OldTripFile>? _have;
  bool _busy = false;
  String? _error;

  /// The trips found, each waiting for "Add trip".
  List<_Found> _found = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _services = AppScope.of(context);
    _reload();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final have = await _services.repo.oldTrips();
    if (mounted) setState(() => _have = have);
  }

  /// Runs [work] with the buttons off, showing what went wrong if it fails.
  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted) setState(() => _error = e is MyMapsException ? e.message : "That didn't work: $e");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find() async {
    FocusScope.of(context).unfocus();
    setState(() => _found = []);
    await _run(() async {
      final mid = myMapsId(_link.text);
      if (mid == null) {
        throw const MyMapsException("That isn't a My Maps link. It should start with google.com/maps/d/ and have mid= in it.");
      }
      await _show([await fetchMyMap(_services.httpClient, mid)]);
    });
  }

  Future<void> _pickGpx() async {
    setState(() => _found = []);
    await _run(() async {
      final files = await widget.pickFiles();
      if (files.isEmpty) return;
      await _show(parseGpx([
        for (final f in files) (f.name, utf8.decode(await f.readAsBytes(), allowMalformed: true)),
      ]));
    });
  }

  /// Shows [trips] to check. The same file or map again keeps the start it was
  /// given before, if that was changed.
  Future<void> _show(List<OldTrip> trips) async {
    final found = <_Found>[];
    for (final t in trips) {
      final copy = await _services.repo.sameOldTrip(t);
      final again = copy?.mid == t.mid;
      found.add(_Found(t, copy, again ? copy!.start?.difference(t.start) ?? Duration.zero : Duration.zero));
    }
    if (mounted) setState(() => _found = found);
  }

  /// Asks for the day, then the time, the trip really started.
  Future<void> _changeStart(_Found f) async {
    final was = f.trip.local(f.trip.start.add(f.shift));
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      helpText: 'Day the trip started',
      initialDate: was,
      firstDate: DateTime(2000),
      lastDate: now.isAfter(was) ? now : was,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      helpText: 'Time the trip started',
      initialTime: TimeOfDay.fromDateTime(was),
    );
    if (time == null || !mounted) return;
    final (lat, lon) = f.trip.tracks.first.points.first;
    setState(() => f.shift = fromPlaceClock(lat, lon, day.year, day.month, day.day, time.hour, time.minute, was.second)
        .difference(f.trip.start));
  }

  Future<void> _add(_Found f) => _run(() async {
        final r = await _services.repo.addOldTrip(f.trip, shift: f.shift);
        await _reload();
        if (!mounted) return;
        setState(() {
          _found = [for (final x in _found) if (x != f) x];
          if (_found.isEmpty) _link.clear();
        });
        if (r.tripIds.isNotEmpty) {
          await Navigator.of(context).push(TripScreen.route(r.tripIds.reduce((a, b) => a < b ? a : b)));
        }
      });

  Future<void> _remove(OldTripFile f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove ${f.title}?'),
        content: const Text('It goes from this app only. The file or map it came from stays, so you can add it again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await _services.repo.removeOldTrip(f.fileId);
      await _reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final have = _have;
    return Scaffold(
      appBar: AppBar(title: const Text('Old trips')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          Text(
            'Pick a trip\'s GPX files, all together if it has more than one.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _pickGpx,
            child: const Text('Pick GPX files'),
          ),
          const SizedBox(height: 24),
          Text(
            'Or paste a Google My Maps link. The map must be shared by link.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _link,
            decoration: const InputDecoration(labelText: 'My Maps link', border: OutlineInputBorder()),
            keyboardType: TextInputType.url,
            autocorrect: false,
            onSubmitted: _busy ? null : (_) => _find(),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _busy ? null : _find,
            child: const Text('Find trip'),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!, style: t.bodyMedium?.copyWith(color: cs.error)),
            ),
          for (final f in _found) _preview(f),
          if (have != null && have.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text('On this phone', style: t.titleMedium),
            for (final f in have)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(f.title),
                subtitle: f.start == null ? null : Text('${Fmt.date(f.start!)}, ${Fmt.time(f.start!)}'),
                trailing: IconButton(
                  tooltip: 'Remove ${f.title}',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: _busy ? null : () => _remove(f),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _preview(_Found f) {
    final trip = f.trip;
    final t = Theme.of(context).textTheme;
    final start = trip.local(trip.start.add(f.shift)), end = trip.local(trip.end.add(f.shift));
    final catches = trip.catchesByAngler.entries.map((e) => '${e.key} ${e.value}').join(', ');
    return Card(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(trip.title, style: t.titleLarge),
            const SizedBox(height: 4),
            Text(Fmt.dayLong(start), style: t.bodyLarge),
            Text('${Fmt.time(start)} – ${Fmt.time(end)}', style: t.bodyMedium),
            const SizedBox(height: 8),
            Text(catches.isEmpty ? 'No catch pins' : 'Catches: $catches', style: t.bodyMedium),
            const SizedBox(height: 8),
            Text(
              [
                trip.fromGpx
                    ? 'Is the start time right? Old loggers sometimes had the wrong clock.'
                    : 'My Maps doesn\'t keep the time of each point, so catch times and speeds will be estimates.',
                if (trip.lostPins > 0)
                  '${trip.lostPins} ${trip.lostPins == 1 ? 'pin has' : 'pins have'} no GPS position, so the app leaves ${trip.lostPins == 1 ? 'it' : 'them'} out.',
                if (f.copy case final c?) 'This replaces ${c.title}, which is already here.',
              ].join('\n'),
              style: t.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: _busy ? null : () => _add(f), child: Text(f.copy == null ? 'Add trip' : 'Replace trip')),
                TextButton(onPressed: _busy ? null : () => _changeStart(f), child: const Text('Change start')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A trip found, the copy of it already in the app if there is one, and how
/// far its times are moved.
class _Found {
  _Found(this.trip, this.copy, this.shift);
  final OldTrip trip;
  final OldTripFile? copy;
  Duration shift;
}
