import 'package:flutter/material.dart';

/// The word to type before Start fresh goes ahead.
const freshWord = 'FRESH';

/// Asks twice before Start fresh: first what goes, then typing FRESH. Returns
/// true only if the person typed it and tapped Start fresh.
Future<bool> confirmStartFresh(BuildContext context, {required int trips, required int catches}) async {
  final step1 = await showDialog<bool>(
    context: context,
    builder: (c) {
      final t = Theme.of(c).textTheme;
      Widget bullets(List<String> lines) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('•  ', style: t.bodyMedium),
                  Expanded(child: Text(line, style: t.bodyMedium)),
                ]),
              ),
          ]);
      return AlertDialog(
        icon: Icon(Icons.restart_alt_rounded, color: Theme.of(c).colorScheme.error),
        title: const Text('Start fresh?'),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('On this phone, now:', style: t.titleSmall),
            const SizedBox(height: 6),
            bullets([
              '$trips ${trips == 1 ? 'trip' : 'trips'} and $catches ${catches == 1 ? 'catch' : 'catches'} are deleted, '
                  'with the trip meter, the all-time totals and cached weather',
              'Demo is switched off',
            ]),
            const SizedBox(height: 10),
            Text('On the logger, at the next sync:', style: t.titleSmall),
            const SizedBox(height: 6),
            bullets([
              'Everything it logged before now moves to an archive folder on its card, so it doesn\'t sync or show again',
              'Anything you log after this stays, and still syncs',
            ]),
            const SizedBox(height: 10),
            Text('The anglers, home and other settings stay, and your photos stay in the gallery. '
                'You can bring a day back from the archive later, from Settings.', style: t.bodyMedium),
            const SizedBox(height: 8),
            Text('Old trips you imported can\'t be brought back that way. You\'d import them again.', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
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
  final step2 = await showDialog<bool>(context: context, builder: (_) => const _TypeToConfirm());
  return step2 == true;
}

class _TypeToConfirm extends StatefulWidget {
  const _TypeToConfirm();
  @override
  State<_TypeToConfirm> createState() => _TypeToConfirmState();
}

class _TypeToConfirmState extends State<_TypeToConfirm> {
  final _text = TextEditingController();
  bool get _ok => _text.text.trim().toUpperCase() == freshWord;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Type $freshWord to confirm'),
      content: SingleChildScrollView(
        child: TextField(
          controller: _text,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(hintText: freshWord, border: OutlineInputBorder()),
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
          child: const Text('Start fresh'),
        ),
      ],
    );
  }
}
