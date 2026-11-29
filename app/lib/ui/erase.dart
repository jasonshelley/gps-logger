import 'package:flutter/material.dart';


/// The word to type before "Erase all data" goes ahead.
const eraseWord = 'ERASE';

/// Asks twice before erasing everything on the phone: first what goes, then
/// typing ERASE. Returns true only if the person typed it and tapped Erase.
Future<bool> confirmEraseAll(BuildContext context, {required int trips, required int catches}) async {
  final step1 = await showDialog<bool>(
    context: context,
    builder: (c) {
      final t = Theme.of(c).textTheme;
      return AlertDialog(
        icon: Icon(Icons.delete_forever_rounded, color: Theme.of(c).colorScheme.error),
        title: const Text('Erase all data?'),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('This deletes from this phone:', style: t.bodyMedium),
            const SizedBox(height: 8),
            for (final line in [
              '$trips ${trips == 1 ? 'trip' : 'trips'}, real and sample',
              '$catches ${catches == 1 ? 'catch' : 'catches'}, and which photos go with them',
              'The trip meter and the all-time totals',
              'Cached weather and tides',
              'The data received from the logger',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('•  ', style: t.bodyMedium),
                  Expanded(child: Text(line, style: t.bodyMedium)),
                ]),
              ),
            const SizedBox(height: 8),
            Text('Your photos stay in the gallery. The logger keeps everything it has logged, '
                'so the next sync brings it all back.', style: t.bodyMedium),
            const SizedBox(height: 8),
            Text('This can\'t be undone.', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
        ],
      );
    },
  );
  if (step1 != true || !context.mounted) return false;
  final step2 = await showDialog<bool>(context: context, builder: (_) => const _TypeToErase());
  return step2 == true;
}

class _TypeToErase extends StatefulWidget {
  const _TypeToErase();
  @override
  State<_TypeToErase> createState() => _TypeToEraseState();
}

class _TypeToEraseState extends State<_TypeToErase> {
  final _text = TextEditingController();
  bool get _ok => _text.text.trim().toUpperCase() == eraseWord;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Type $eraseWord to confirm'),
      content: SingleChildScrollView(
        child: TextField(
          controller: _text,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(hintText: eraseWord, border: OutlineInputBorder()),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_ok) Navigator.pop(context, true);
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: _ok ? () => Navigator.pop(context, true) : null,
          child: const Text('Erase'),
        ),
      ],
    );
  }
}
