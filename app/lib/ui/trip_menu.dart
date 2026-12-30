import 'package:flutter/material.dart';

/// One thing to do from a trip's menu. With no [onTap] it's greyed out.
typedef TripAction = ({IconData icon, String label, VoidCallback? onTap});

/// The one button floating over the trip's map, for everything but going back
/// and the replay's own controls (Jason, 2026-12-30: "there are now too many
/// actions from the replay and they need to go into a floating menu button").
/// Anything new to do with a trip goes in here, not in another button.
class TripMenu extends StatelessWidget {
  const TripMenu({super.key, required this.actions});
  final List<TripAction> actions;

  @override
  Widget build(BuildContext context) {
    // the look of the home screen's floating button
    final t = Theme.of(context), fab = t.floatingActionButtonTheme;
    final shape = fab.shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    return Material(
      color: fab.backgroundColor ?? t.colorScheme.primaryContainer,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      elevation: 4,
      shadowColor: Colors.black54,
      child: PopupMenuButton<TripAction>(
        tooltip: 'Menu',
        icon: Icon(Icons.menu_rounded, color: fab.foregroundColor ?? t.colorScheme.onPrimaryContainer),
        padding: const EdgeInsets.all(14),
        position: PopupMenuPosition.under,
        offset: const Offset(0, 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        onSelected: (a) => a.onTap?.call(),
        itemBuilder: (_) => [
          for (final a in actions)
            PopupMenuItem(
              value: a,
              enabled: a.onTap != null,
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(a.icon),
                  const SizedBox(width: 16),
                  Flexible(child: Text(a.label)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
