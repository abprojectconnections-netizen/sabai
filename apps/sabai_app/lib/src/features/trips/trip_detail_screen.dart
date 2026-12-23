import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/util/external_links.dart';
import '../../core/util/map_links.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/trip_models.dart';
import '../../state/trips_controller.dart';

class TripDetailScreen extends StatefulWidget {
  const TripDetailScreen({super.key, required this.tripId});

  final String tripId;

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen> {
  Trip? _trip;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  Future<void> _reload() async {
    final t = await context.read<TripsController>().open(widget.tripId);
    if (!mounted) return;
    setState(() {
      _trip = t ?? _trip;
      _loading = false;
    });
  }

  Future<void> _addActivity() async {
    final trip = _trip;
    if (trip == null) return;
    final c = context.read<TripsController>();
    final input = await showDialog<_ActivityInput>(
      context: context,
      builder: (_) => _ActivityDialog(trip: trip),
    );
    if (input == null) return;
    final ok = await c.addActivity(trip.id,
        title: input.title, date: input.date, startTime: input.startTime, endTime: input.endTime);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(c.error ?? 'เพิ่มกิจกรรมไม่สำเร็จ')));
      return;
    }
    await _reload();
  }

  Future<void> _removeActivity(Activity a) async {
    final c = context.read<TripsController>();
    final ok = await c.removeActivity(widget.tripId, a.id);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(c.error ?? 'ลบกิจกรรมไม่สำเร็จ')));
      return;
    }
    await _reload();
  }

  Future<void> _open(Uri uri) async {
    final opener = context.read<UrlOpener>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await opener(uri);
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('เปิดแผนที่ไม่สำเร็จ')));
  }

  void _openRoute(TripDay d) {
    final titles = d.activities.map((a) => a.title).toList();
    final uri = mapsRouteUri(titles);
    if (uri == null) return;
    if (titles.length > maxMapWaypoints + 1) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Google Maps รองรับสูงสุด 10 จุดต่อเส้นทาง จึงแสดง 10 จุดแรกของวันนี้')));
    }
    _open(uri);
  }

  Future<void> _deleteTrip() async {
    final c = context.read<TripsController>();
    final navigator = Navigator.of(context);
    final sure = await confirmDialog(
      context,
      title: 'ลบทริปนี้?',
      message: 'กิจกรรมทั้งหมดในทริปจะถูกลบด้วย',
      confirmLabel: 'ลบ',
      confirmKey: const Key('confirmDeleteTrip'),
      destructive: true,
    );
    if (!sure) return;
    if (await c.delete(widget.tripId) && mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    return Scaffold(
      appBar: AppBar(
        title: Text(trip?.name ?? 'ทริป'),
        actions: [
          if (trip != null)
            IconButton(key: const Key('deleteTripButton'), tooltip: 'ลบทริป', icon: const Icon(Icons.delete_outline), onPressed: _deleteTrip),
        ],
      ),
      body: _loading
          ? const LoadingState()
          : trip == null
              ? ErrorState(message: context.watch<TripsController>().error ?? 'ไม่พบทริป', onRetry: _reload)
              : ContentWidth(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(SabaiSpace.page, SabaiSpace.page, SabaiSpace.page, SabaiSpace.fabClearance),
                  children: [
                    Text(trip.name, style: Theme.of(context).textTheme.headlineSmall),
                    Text(formatRange(trip.startDate, trip.endDate).isEmpty
                        ? 'ยังไม่กำหนดวันเดินทาง'
                        : formatRange(trip.startDate, trip.endDate)),
                    if (trip.days.isEmpty) const EmptyState(icon: Icons.event_note_outlined, message: 'ยังไม่มีกิจกรรม เพิ่มกิจกรรมแรกได้เลย'),
                    for (final d in trip.days) ...[
                      SectionTitle(
                        'วันที่ ${d.dayNumber} · ${formatDate(d.date)}',
                        trailing: d.activities.length < 2
                            ? null
                            : TextButton.icon(
                              key: Key('route-day-${d.dayNumber}'),
                              onPressed: () => _openRoute(d),
                              icon: const Icon(Icons.alt_route),
                              label: const Text('ดูเส้นทางทั้งวัน'),
                            ),
                      ),
                      MenuSection(children: [
                        for (final a in d.activities)
                          ListTile(
                            leading: const Icon(Icons.place_outlined),
                            title: Text(a.title),
                            subtitle: a.startTime.isEmpty ? null : Text(a.endTime.isEmpty ? a.startTime : '${a.startTime} – ${a.endTime}'),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                key: Key('map-${a.id}'),
                                tooltip: 'เปิดใน Google Maps',
                                icon: const Icon(Icons.map_outlined),
                                onPressed: () => _open(mapsSearchUri(a.title)),
                              ),
                              IconButton(tooltip: 'ลบกิจกรรม', icon: const Icon(Icons.close), onPressed: () => _removeActivity(a)),
                            ]),
                          ),
                      ]),
                    ],
                  ],
                ),
              ),
      floatingActionButton: trip == null
          ? null
          : FloatingActionButton.extended(
            key: const Key('addActivityButton'),
            onPressed: _addActivity,
            icon: const Icon(Icons.add),
            label: const Text('เพิ่มกิจกรรม'),
          ),
    );
  }
}

class _ActivityInput {
  const _ActivityInput(this.title, this.date, this.startTime, this.endTime);
  final String title;
  final String date;
  final String startTime;
  final String endTime;
}

class _ActivityDialog extends StatefulWidget {
  const _ActivityDialog({required this.trip});

  final Trip trip;

  @override
  State<_ActivityDialog> createState() => _ActivityDialogState();
}

class _ActivityDialogState extends State<_ActivityDialog> {
  final _title = TextEditingController();
  late DateTime _date;
  TimeOfDay? _start;
  TimeOfDay? _end;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _date = parseIsoDate(widget.trip.startDate) ?? DateTime.now();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final first = parseIsoDate(widget.trip.startDate) ?? DateTime.now().subtract(const Duration(days: 365));
    final last = parseIsoDate(widget.trip.endDate) ?? DateTime.now().add(const Duration(days: 365 * 3));
    return AlertDialog(
      title: const Text('เพิ่มกิจกรรม'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('activityTitleField'),
              controller: _title,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'ชื่อกิจกรรม'),
            ),
            PickerField(
              icon: Icons.event,
              label: 'วันที่',
              value: formatDate(toIsoDate(_date)),
              onTap: () async {
                final p = await showDatePicker(
                  context: context,
                  initialDate: _date.isBefore(first) ? first : (_date.isAfter(last) ? last : _date),
                  firstDate: first,
                  lastDate: last,
                );
                if (p != null) setState(() => _date = p);
              },
            ),
            PickerField(
              icon: Icons.schedule,
              label: 'เวลาเริ่ม (ไม่บังคับ)',
              value: _start == null ? null : _hhmm(_start!),
              onTap: () async {
                final p = await showTimePicker(context: context, initialTime: _start ?? const TimeOfDay(hour: 9, minute: 0));
                if (p != null) setState(() => _start = p);
              },
            ),
            PickerField(
              icon: Icons.schedule,
              label: 'เวลาสิ้นสุด (ไม่บังคับ)',
              value: _end == null ? null : _hhmm(_end!),
              onTap: () async {
                final p = await showTimePicker(context: context, initialTime: _end ?? _start ?? const TimeOfDay(hour: 10, minute: 0));
                if (p != null) setState(() => _end = p);
              },
            ),
            if (_problem != null) FormError(_problem!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('ยกเลิก')),
        FilledButton(
          key: const Key('saveActivityButton'),
          onPressed: () {
            if (_title.text.trim().isEmpty) return setState(() => _problem = 'กรุณากรอกชื่อกิจกรรม');
            if (_end != null && _start == null) return setState(() => _problem = 'ต้องระบุเวลาเริ่มก่อนเวลาสิ้นสุด');
            if (_end != null && _start != null && _hhmm(_end!).compareTo(_hhmm(_start!)) < 0) {
              return setState(() => _problem = 'เวลาสิ้นสุดต้องไม่ก่อนเวลาเริ่ม');
            }
            Navigator.pop(context, _ActivityInput(_title.text.trim(), toIsoDate(_date), _start == null ? '' : _hhmm(_start!), _end == null ? '' : _hhmm(_end!)));
          },
          child: const Text('เพิ่ม'),
        ),
      ],
    );
  }
}
