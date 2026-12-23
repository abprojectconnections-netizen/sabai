import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/format.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/models.dart';
import '../../domain/flight_info.dart';
import '../../state/app_state.dart';
import '../catalog/listing_detail_screen.dart';

/// Flights come from the catalogue like every other product and are booked through the normal checkout.
/// The current catalogue holds simulated flights (fictional carriers) paid through the sandbox provider: no real
/// ticket is issued and no money moves. Real flights need a provider decision first.
class FlightsScreen extends StatefulWidget {
  const FlightsScreen({super.key});

  @override
  State<FlightsScreen> createState() => _FlightsScreenState();
}

class _FlightsScreenState extends State<FlightsScreen> {
  String? _from;
  String? _to;
  FlightSort _sort = FlightSort.cheapest;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final airports = flightAirports(state.listings);
    final flights = selectFlights(state.listings, from: _from, to: _to, sort: _sort);
    return Scaffold(
      appBar: AppBar(title: const Text('เที่ยวบิน')),
      body: ContentWidth(
        child: ListView(
          padding: const EdgeInsets.all(SabaiSpace.page),
          children: [
            const NoticeCard('ระบบทดสอบ (SANDBOX): เที่ยวบินเหล่านี้เป็นข้อมูลจำลอง ไม่ใช่ตั๋วจริง '
                    'การชำระเงินเป็นการจำลอง ไม่มีการตัดเงินจริง', key: Key('flightsSandboxNotice')),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _airportMenu(const Key('flightFrom'), 'ต้นทาง', _from, airports, (v) => setState(() => _from = v))),
              const SizedBox(width: 8),
              Expanded(child: _airportMenu(const Key('flightTo'), 'ปลายทาง', _to, airports, (v) => setState(() => _to = v))),
            ]),
            const SizedBox(height: 8),
            FilterChips(
              keyPrefix: 'sort',
              options: [(FlightSort.cheapest.name, 'ราคาถูกสุด'), (FlightSort.earliest.name, 'ออกเช้าสุด')],
              selected: _sort.name,
              onSelected: (v) => setState(() => _sort = FlightSort.values.byName(v)),
            ),
            const SizedBox(height: 12),
            if (flights.isEmpty)
              const EmptyState(icon: Icons.flight, message: 'ไม่พบเที่ยวบินตามเงื่อนไข', messageKey: Key('noFlights'))
            else
              for (final f in flights) _FlightCard(listing: f),
          ],
        ),
      ),
    );
  }

  Widget _airportMenu(Key key, String label, String? value, List<String> airports, ValueChanged<String?> onChanged) {
    return DropdownButtonFormField<String?>(
      key: key,
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('ทั้งหมด')),
        for (final a in airports) DropdownMenuItem<String?>(value: a, child: Text(a)),
      ],
      onChanged: onChanged,
    );
  }
}

class _FlightCard extends StatelessWidget {
  const _FlightCard({required this.listing});

  final Listing listing;

  @override
  Widget build(BuildContext context) {
    final info = FlightInfo.tryParse(listing);
    return Card(
      child: ListTile(
        key: Key('flight-${listing.id}'),
        leading: const LeadingIcon(Icons.flight),
        title: Text(info == null ? listing.title : '${info.from} → ${info.to}${info.departs.isEmpty ? '' : '  ·  ${info.departs}'}'),
        subtitle: Text(info == null ? listing.location : '${listing.title}\nวันที่ ${listing.serviceDate}'),
        isThreeLine: info != null,
        trailing: listing.isAvailable ? Text(formatBaht(listing.price)) : const StatusChip('เต็ม'),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ListingDetailScreen(listing: listing))),
      ),
    );
  }
}
