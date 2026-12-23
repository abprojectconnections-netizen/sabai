import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/config/app_config.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../state/app_state.dart';
import '../auth/login_screen.dart';
import '../booking/my_bookings_screen.dart';
import '../catalog/catalog_screen.dart';
import '../community/community_screen.dart';
import '../notifications/notifications_screen.dart';
import '../profile/profile_screen.dart';
import '../trips/trips_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.config});

  final AppConfig config;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  /// The main menu. Phones show it at the bottom, wide windows at the side: same entries, same order.
  static const _tabs = <(IconData, IconData, String)>[
    (Icons.search, Icons.search, 'ค้นหา'),
    (Icons.luggage_outlined, Icons.luggage, 'ทริป'),
    (Icons.forum_outlined, Icons.forum, 'ชุมชน'),
    (Icons.confirmation_number_outlined, Icons.confirmation_number, 'การจอง'),
    (Icons.person_outline, Icons.person, 'โปรไฟล์'),
  ];

  /// From this width the side menu replaces the bottom bar (Material "expanded" window).
  static const double _wide = 840;

  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pages = <Widget>[
      const CatalogScreen(),
      const TripsScreen(),
      state.signedIn ? const CommunityScreen() : const SignInPrompt(),
      state.signedIn ? const MyBookingsScreen() : const SignInPrompt(),
      const ProfileScreen(),
    ];
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    final page = state.booting ? const LoadingState() : pages[_index];
    void select(int i) => setState(() => _index = i);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sabai'),
        actions: [
          if (state.signedIn) const NotificationBell(),
          if (widget.config.appEnv != AppEnv.production)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: StatusChip(widget.config.apiMode.name.toUpperCase(), tone: StatusTone.warning),
            ),
        ],
      ),
      body: wide
          ? Row(children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: select,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final (icon, selected, label) in _tabs)
                  NavigationRailDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: Text(label)),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: page),
          ])
          : page,
      bottomNavigationBar: wide
          ? null
          : DecoratedBox(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
            child: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: select,
              destinations: [
                for (final (icon, selected, label) in _tabs)
                  NavigationDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: label),
              ],
            ),
          ),
    );
  }
}
