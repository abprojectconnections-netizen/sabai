import 'package:flutter/material.dart';

import 'page.dart';

/// One row that opens a module or tool. All menus in the app are built from this.
class MenuTile extends StatelessWidget {
  const MenuTile({super.key, required this.icon, required this.title, this.subtitle, required this.onTap, this.danger = false});

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  /// Leaves or destroys something (sign out): error colour and no chevron, because it opens nothing.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: LeadingIcon(icon, danger: danger),
      title: Text(title, style: danger ? TextStyle(color: scheme.error) : null),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: danger ? null : Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
      onTap: onTap,
    );
  }
}

/// The tinted square icon in front of menu rows and list cards.
class LeadingIcon extends StatelessWidget {
  const LeadingIcon(this.icon, {super.key, this.danger = false});

  final IconData icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: danger ? scheme.errorContainer : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 22, color: danger ? scheme.onErrorContainer : scheme.onPrimaryContainer),
    );
  }
}

/// A titled card of rows. Shows nothing when [children] is empty, so a role without tools sees no empty heading.
class MenuSection extends StatelessWidget {
  const MenuSection({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (title != null) SectionTitle(title!),
      Card(
        child: Column(children: [
          for (final (i, c) in children.indexed) ...[if (i > 0) const Divider(), c],
        ]),
      ),
    ]);
  }
}
