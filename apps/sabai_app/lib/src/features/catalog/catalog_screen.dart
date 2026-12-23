import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/format.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/models.dart';
import '../../state/app_state.dart';
import '../flights/flights_screen.dart';
import 'listing_detail_screen.dart';

class CatalogScreen extends StatelessWidget {
  const CatalogScreen({super.key});

  static IconData iconFor(ListingType t) => switch (t) {
    ListingType.hotel => Icons.hotel,
    ListingType.flight => Icons.flight,
    ListingType.attraction => Icons.attractions,
  };

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    void open(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    return ContentWidth(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 10, SabaiSpace.page, 0),
          child: MenuSection(children: [
            MenuTile(
              key: const Key('flightsDemoTile'),
              icon: Icons.flight_takeoff,
              title: 'ค้นหาเที่ยวบิน',
              subtitle: 'ระบบทดสอบ ไม่ใช่ตั๋วจริง',
              onTap: () => open(const FlightsScreen()),
            ),
          ]),
        ),
        Expanded(
          child: state.listings.isEmpty
              ? (state.error != null
                  ? ErrorState(
                    message: state.error!,
                    onRetry: () {
                      state.clearError();
                      state.boot();
                    },
                  )
                  : const EmptyState(icon: Icons.travel_explore, message: 'ยังไม่มีรายการให้จอง'))
              : ListView.builder(
                padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 0, SabaiSpace.page, SabaiSpace.page),
                itemCount: state.listings.length,
                itemBuilder: (context, i) {
                  final l = state.listings[i];
                  return Card(
                    child: ListTile(
                      leading: LeadingIcon(iconFor(l.type)),
                      title: Text(l.title),
                      subtitle: Text(l.location),
                      trailing: l.isAvailable ? Text('เริ่มต้น ${formatBaht(l.price)}') : const StatusChip('เต็ม'),
                      onTap: () => open(ListingDetailScreen(listing: l)),
                    ),
                  );
                },
              ),
        ),
      ]),
    );
  }
}
