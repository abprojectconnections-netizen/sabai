import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/errors/api_error.dart';
import '../../core/util/dates.dart';
import '../../core/util/format.dart';
import '../../data/models/models.dart';
import '../../state/app_state.dart';
import '../auth/login_screen.dart';
import '../booking/checkout_screen.dart';

/// Item detail with a date and quantity picker fed by GET /catalog/items/{id}/availability.
/// Remaining units are a server snapshot; the booking request stays the authority (it can still answer "sold out").
class ListingDetailScreen extends StatefulWidget {
  const ListingDetailScreen({super.key, required this.listing});

  final Listing listing;

  @override
  State<ListingDetailScreen> createState() => _ListingDetailScreenState();
}

class _ListingDetailScreenState extends State<ListingDetailScreen> {
  List<AvailabilityDay> _days = const [];
  bool _loading = false;
  String? _error;
  AvailabilityDay? _selected;
  int _quantity = 1;

  @override
  void initState() {
    super.initState();
    if (widget.listing.isAvailable) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final days = await context.read<AppState>().repository.availability(widget.listing.id);
      if (!mounted) return;
      setState(() {
        _days = days;
        // keep the customer's date if it still has units, otherwise the first day that does
        final keep = _selected == null ? null : days.where((d) => d.date == _selected!.date && d.isAvailable).firstOrNull;
        _selected = keep ?? days.where((d) => d.isAvailable).firstOrNull;
        _quantity = _selected == null ? 1 : _quantity.clamp(1, _selected!.maxQuantity);
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeApiErrorTh(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _select(AvailabilityDay d) => setState(() {
        _selected = d;
        _quantity = _quantity.clamp(1, d.maxQuantity);
      });

  Future<void> _book(AppState state) async {
    final day = _selected;
    if (day == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => state.signedIn
          ? CheckoutScreen(listing: widget.listing, day: day, quantity: _quantity)
          : const LoginScreen(),
    ));
    // stock may have changed (our own booking, or someone else's): refresh the calendar
    if (mounted && widget.listing.isAvailable) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final listing = widget.listing;
    final theme = Theme.of(context);
    final day = _selected;
    final canBook = listing.isAvailable && day != null && !_loading;
    return Scaffold(
      appBar: AppBar(title: Text(listing.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(listing.title, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(listing.location),
          const SizedBox(height: 16),
          Text('ราคาเริ่มต้น ${formatBaht(listing.price)}', style: theme.textTheme.titleLarge),
          if (!listing.isAvailable) const Text('เต็มแล้ว'),
          if (listing.isAvailable) ...[
            const SizedBox(height: 16),
            Text('เลือกวันที่ใช้บริการ', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_loading && _days.isEmpty)
              const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
            else if (_error != null)
              Row(children: [
                Expanded(child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
                TextButton(key: const Key('availabilityRetry'), onPressed: _load, child: const Text('ลองอีกครั้ง')),
              ])
            else if (_days.isEmpty)
              const Text('ยังไม่มีวันที่เปิดขายในช่วงนี้', key: Key('noAvailability'))
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final d in _days)
                    ChoiceChip(
                      key: Key('day-${d.date}'),
                      label: Text('${formatDate(d.date)}\n${d.isAvailable ? 'เหลือ ${d.remaining}' : 'เต็ม'}',
                          textAlign: TextAlign.center),
                      selected: day?.date == d.date,
                      onSelected: d.isAvailable ? (_) => _select(d) : null,
                    ),
                ],
              ),
            if (day != null) ...[
              const SizedBox(height: 16),
              Row(children: [
                Text('จำนวน', style: theme.textTheme.titleMedium),
                const Spacer(),
                IconButton(
                  key: const Key('qtyMinus'),
                  tooltip: 'ลดจำนวน',
                  onPressed: _quantity > 1 ? () => setState(() => _quantity -= 1) : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text('$_quantity', key: const Key('qtyValue'), style: theme.textTheme.titleMedium),
                IconButton(
                  key: const Key('qtyPlus'),
                  tooltip: 'เพิ่มจำนวน',
                  onPressed: _quantity < day.maxQuantity ? () => setState(() => _quantity += 1) : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ]),
              Text('ราคาต่อหน่วยวันที่ ${formatDate(day.date)}: ${formatBaht(day.price)}', key: const Key('unitPrice')),
            ],
          ],
          const SizedBox(height: 4),
          const Text('ราคาสุดท้ายคำนวณโดยเซิร์ฟเวอร์ ไม่มีค่าบริการเพิ่ม'),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            key: const Key('bookButton'),
            onPressed: canBook ? () => _book(state) : null,
            child: Text(state.signedIn ? 'จองและชำระเงิน' : 'เข้าสู่ระบบเพื่อจอง'),
          ),
        ),
      ),
    );
  }
}
