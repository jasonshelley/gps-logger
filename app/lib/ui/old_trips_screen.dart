import 'package:flutter/material.dart';

import '../core/my_maps.dart';
import '../data/repository.dart';
import '../main.dart';
import 'format.dart';
import 'trip_screen.dart';

/// Settings > Old trips: paste a Google My Maps link, check what's in it, add
/// it as a trip. Each one can be removed again on its own.
class OldTripsScreen extends StatefulWidget {
  const OldTripsScreen({super.key});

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

  /// The map found, waiting for "Add trip", and the days its date is moved by.
  OldTrip? _found;
  int _shiftDays = 0;

  Duration get _shift => Duration(days: _shiftDays);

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
    setState(() => _found = null);
    await _run(() async {
      final mid = myMapsId(_link.text);
      if (mid == null) {
        throw const MyMapsException("That isn't a My Maps link. It should start with google.com/maps/d/ and have mid= in it.");
      }
      final trip = await fetchMyMap(_services.httpClient, mid);
      if (mounted) {
        setState(() {
          _found = trip;
          _shiftDays = 0;
        });
      }
    });
  }

  Future<void> _changeDate() async {
    final was = _found!.start.toLocal();
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: was.add(_shift),
      firstDate: DateTime(2000),
      lastDate: now.isAfter(was) ? now : was,
    );
    if (picked == null || !mounted) return;
    // Counted in UTC days, so daylight saving can't make a day 23 hours.
    setState(() => _shiftDays = DateTime.utc(picked.year, picked.month, picked.day)
        .difference(DateTime.utc(was.year, was.month, was.day))
        .inDays);
  }

  Future<void> _add() => _run(() async {
        final r = await _services.repo.addOldTrip(_found!, shift: _shift);
        await _reload();
        if (!mounted) return;
        setState(() {
          _found = null;
          _link.clear();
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
        content: const Text('It goes from this phone only. The map in Google My Maps stays, so you can add it again.'),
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
            'Paste the link to a Google My Maps map made from GPS tracks. The map must be shared by link.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _link,
            decoration: const InputDecoration(labelText: 'My Maps link', border: OutlineInputBorder()),
            keyboardType: TextInputType.url,
            autocorrect: false,
            onSubmitted: _busy ? null : (_) => _find(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _find,
            child: const Text('Find trip'),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!, style: t.bodyMedium?.copyWith(color: cs.error)),
            ),
          if (_found != null) _preview(_found!),
          if (have != null && have.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text('On this phone', style: t.titleMedium),
            for (final f in have)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(f.title),
                subtitle: f.start == null ? null : Text(Fmt.date(f.start!)),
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

  Widget _preview(OldTrip trip) {
    final t = Theme.of(context).textTheme;
    final start = trip.start.add(_shift), end = trip.end.add(_shift);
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
              'My Maps doesn\'t keep the time of each point, so catch times and speeds will be estimates.',
              style: t.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: _busy ? null : _add, child: const Text('Add trip')),
                TextButton(onPressed: _busy ? null : _changeDate, child: const Text('Change date')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
