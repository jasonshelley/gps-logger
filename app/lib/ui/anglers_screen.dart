import 'package:flutter/material.dart';

import '../ble/protocol.dart';
import '../data/repository.dart';
import '../main.dart';
import 'logger_strip.dart';
import 'theme.dart';

/// Who is on each of the logger's catch buttons. The logger stores it and
/// logs each catch against that person, so a button can change hands over
/// the years without mixing up anyone's history. A change goes to the logger
/// at the next sync.
class AnglersScreen extends StatefulWidget {
  const AnglersScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const AnglersScreen());

  @override
  State<AnglersScreen> createState() => _AnglersScreenState();
}

class _Row {
  _Row(String name, this.colour) : name = TextEditingController(text: name);
  final TextEditingController name;
  int colour;
}

class _AnglersScreenState extends State<AnglersScreen> {
  late Repository _repo;
  List<Person> _people = [];
  final List<_Row> _rows = [];
  bool _loaded = false;
  bool _pending = false;
  bool _dirty = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _repo = AppScope.of(context).repo;
    _repo.addListener(_checkPending);
    _load();
  }

  /// A sync can take the change to the logger while this is open.
  Future<void> _checkPending() async {
    final pending = await _repo.buttonsPending();
    if (mounted && pending != _pending) setState(() => _pending = pending);
  }

  Future<void> _load() async {
    final buttons = await _repo.buttons();
    final people = await _repo.people();
    final pending = await _repo.buttonsPending();
    if (!mounted) return;
    setState(() {
      _people = people;
      _pending = pending;
      _rows
        ..clear()
        ..addAll(buttons.isEmpty
            ? [_Row('Jase', 0), _Row('Matt', 1)] // the logger's own defaults
            : [for (final p in buttons) _Row(p.name, p.colour)]);
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _repo.removeListener(_checkPending);
    for (final r in _rows) {
      r.name.dispose();
    }
    super.dispose();
  }

  String? _problem() {
    final seen = <String>{};
    for (final (i, r) in _rows.indexed) {
      final n = r.name.text.trim();
      if (!validAnglerName(n)) {
        return 'Button ${i + 1}: use 1 to $maxNameLength letters, digits, spaces, - . or \'';
      }
      if (!seen.add(n.toLowerCase())) return 'Two buttons can\'t have the same name';
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    // Someone already known keeps their id, so their catches stay theirs.
    final byName = {for (final p in _people) p.name.toLowerCase(): p.id};
    final list = [
      for (final r in _rows) Person(byName[r.name.text.trim().toLowerCase()] ?? 0, r.name.text.trim(), r.colour),
    ];
    await _repo.setButtons(list);
    if (!mounted) return;
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Saved. ${whenSent(AppScope.of(context).sync)}')));
  }

  void _changed() => setState(() => _dirty = true);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Anglers'),
        actions: [
          TextButton(onPressed: _loaded && _dirty ? _save : null, child: const Text('Save')),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Text(
                'Who is on each catch button. A catch counts for whoever is on the button when it\'s pressed, '
                'so you can hand a button to someone else without mixing up anyone\'s catches.',
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              if (_pending) ...[
                const SizedBox(height: 12),
                Card(
                  color: cs.secondaryContainer,
                  child: const ListTile(
                    leading: Icon(Icons.sync_rounded),
                    title: Text('Waiting for the next sync'),
                    subtitle: Text('The logger gets this list when you next sync.'),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              for (final (i, r) in _rows.indexed) _rowCard(context, i, r),
              if (_rows.length < maxAnglers)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      final used = {for (final r in _rows) r.colour};
                      final colour = List.generate(loggerColours.length, (i) => i).firstWhere(
                          (c) => !used.contains(c),
                          orElse: () => 0);
                      setState(() {
                        _rows.add(_Row('', colour));
                        _dirty = true;
                      });
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add an angler'),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                'The logger has 2 catch buttons (on the coloured keypad, green is 1 and yellow is 2), and its '
                'screen shows each button\'s angler in the colour above. A third or fourth angler shows on its screen but can\'t log a catch until more '
                'buttons are fitted.',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
    );
  }

  Widget _rowCard(BuildContext context, int i, _Row r) {
    final t = Theme.of(context).textTheme;
    final known = [for (final p in _people) p.name];
    return Card(
      key: ObjectKey(r),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (i < AnglerStyle.loggerButtons.length) ...[
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: Color(AnglerStyle.loggerButtons[i]), shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                'Button ${i + 1}',
                style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (i > 0)
              IconButton(
                tooltip: 'Move up',
                icon: const Icon(Icons.arrow_upward_rounded),
                onPressed: () => setState(() {
                  _rows.insert(i - 1, _rows.removeAt(i));
                  _dirty = true;
                }),
              ),
            if (_rows.length > 1)
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() {
                  _rows.removeAt(i).name.dispose();
                  _dirty = true;
                }),
              ),
          ]),
          TextField(
            controller: r.name,
            maxLength: maxNameLength,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Name',
              counterText: '',
              // Pick someone the logger already knows, so they keep their history.
              suffixIcon: known.isEmpty
                  ? null
                  : PopupMenuButton<Person>(
                      tooltip: 'Choose someone',
                      icon: const Icon(Icons.person_search_rounded),
                      itemBuilder: (_) => [for (final p in _people) PopupMenuItem(value: p, child: Text(p.name))],
                      onSelected: (p) => setState(() {
                        r.name.text = p.name;
                        r.colour = p.colour;
                        _dirty = true;
                      }),
                    ),
            ),
            onChanged: (_) => _changed(),
          ),
          // The two buttons' colours are fixed; anyone after them has a choice.
          if (i >= AnglerStyle.loggerButtons.length) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 10, children: [
              for (var c = 0; c < loggerColours.length; c++)
                Semantics(
                  label: loggerColourNames[c],
                  selected: r.colour == c,
                  button: true,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() {
                      r.colour = c;
                      _dirty = true;
                    }),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Color(AnglerStyle.loggerColour(c)),
                        shape: BoxShape.circle,
                        border: r.colour == c
                            ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 3)
                            : null,
                      ),
                      child: r.colour == c ? const Icon(Icons.check_rounded, size: 18, color: Colors.white) : null,
                    ),
                  ),
                ),
            ]),
          ],
        ]),
      ),
    );
  }
}
