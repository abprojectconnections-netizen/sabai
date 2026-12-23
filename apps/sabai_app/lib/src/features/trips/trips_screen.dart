import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/trip_models.dart';
import '../../state/app_state.dart';
import '../../state/trips_controller.dart';
import '../auth/login_screen.dart';
import '../planner/planner_screen.dart';
import 'create_trip_screen.dart';
import 'trip_detail_screen.dart';

/// "ทริปของฉัน" tab. Loads the signed-in user's trips from the server each time it appears.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key});

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.read<AppState>().signedIn) context.read<TripsController>().load();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AppState>().signedIn) return const SignInPrompt();
    final c = context.watch<TripsController>();
    return Scaffold(
      body: ContentWidth(
        child: RefreshIndicator(
          onRefresh: c.load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 10, SabaiSpace.page, SabaiSpace.fabClearance),
            children: [
              MenuSection(children: [
                MenuTile(
                  key: const Key('plannerTile'),
                  icon: Icons.auto_awesome_outlined,
                  title: 'สร้างแผนจากแม่แบบ',
                  subtitle: 'แผนตัวอย่าง ไม่ใช่ AI',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlannerScreen())),
                ),
              ]),
              if (c.loading && c.trips.isEmpty)
                const LoadingState()
              else if (c.trips.isEmpty && c.error != null)
                ErrorState(message: c.error!, onRetry: c.load)
              else if (c.trips.isEmpty)
                const EmptyState(icon: Icons.luggage_outlined, message: 'คุณยังไม่มีทริป เริ่มสร้างทริปแรกได้เลย'),
              for (final t in c.trips) _TripCard(trip: t),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('newTripButton'),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const CreateTripScreen()),
        ),
        icon: const Icon(Icons.add),
        label: const Text('สร้างทริป'),
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  const _TripCard({required this.trip});

  final Trip trip;

  @override
  Widget build(BuildContext context) {
    final range = formatRange(trip.startDate, trip.endDate);
    return Card(
      child: MenuTile(
        icon: Icons.luggage_outlined,
        title: trip.name,
        subtitle: range.isEmpty ? 'ยังไม่กำหนดวันเดินทาง' : range,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TripDetailScreen(tripId: trip.id))),
      ),
    );
  }
}
