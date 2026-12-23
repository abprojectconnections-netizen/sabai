import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Full width on phones, a centred readable column on wide windows. Every screen body goes through this.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child}) : maxWidth = SabaiSpace.contentMax;

  /// Narrower column for forms and checkout.
  const ContentWidth.form({super.key, required this.child}) : maxWidth = SabaiSpace.formMax;

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
      );
}

/// Heading of a group of content inside a page.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
          if (trailing != null) trailing!,
        ]),
      );
}

/// Action area pinned under a page (pay, book): same padding and width everywhere, buttons fill the column.
class BottomActions extends StatelessWidget {
  const BottomActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: scheme.surface, border: Border(top: BorderSide(color: scheme.outlineVariant))),
      child: SafeArea(
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: SabaiSpace.formMax),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: SabaiSpace.page, vertical: 12),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Tabs of a module. They scroll instead of cutting long Thai labels; the key of each tab is [keyPrefix]-id.
class ModuleTabBar extends StatelessWidget implements PreferredSizeWidget {
  const ModuleTabBar({super.key, required this.keyPrefix, required this.tabs});

  final String keyPrefix;

  /// (id, label)
  final List<(String, String)> tabs;

  @override
  Size get preferredSize => const Size.fromHeight(kTextTabBarHeight);

  @override
  Widget build(BuildContext context) => TabBar(
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: [for (final (id, label) in tabs) Tab(key: Key('$keyPrefix-$id'), text: label)],
      );
}
