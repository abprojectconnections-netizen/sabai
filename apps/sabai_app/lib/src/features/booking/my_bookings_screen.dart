import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/format.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/models.dart';
import '../../state/app_state.dart';
import '../../state/reviews_controller.dart';
import '../reviews/review_form_screen.dart';

class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ReviewsController>().ensureLoaded();
    });
  }

  static String statusLabel(BookingStatus s) => switch (s) {
    BookingStatus.pending => 'รอชำระเงิน',
    BookingStatus.confirmed => 'ยืนยันแล้ว',
    BookingStatus.completed => 'เสร็จสิ้น',
    BookingStatus.cancelled => 'ยกเลิก',
    BookingStatus.refunded => 'คืนเงินแล้ว',
    BookingStatus.unknown => 'ไม่ทราบสถานะ',
  };

  static StatusTone statusToneOf(BookingStatus s) => switch (s) {
    BookingStatus.pending => StatusTone.warning,
    BookingStatus.confirmed || BookingStatus.completed => StatusTone.success,
    BookingStatus.cancelled || BookingStatus.refunded || BookingStatus.unknown => StatusTone.neutral,
  };

  Future<void> _cancel(BuildContext context, Booking b) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: 'ขอคืนเงิน?',
      message: 'ส่งคำขอคืนเงินสำหรับ ${b.code}? เซิร์ฟเวอร์จะคำนวณยอดคืนตามนโยบายยกเลิก',
      confirmLabel: 'ส่งคำขอคืนเงิน',
    );
    if (!ok) return;
    final r = await state.requestRefund(b);
    messenger.showSnackBar(SnackBar(
      content: Text(r != null
          ? 'ส่งคำขอแล้ว ยอดคืน ${formatBaht(r.calculatedAmount)}${r.status == 'UNDER_REVIEW' ? ' รอเจ้าหน้าที่อนุมัติ คืนเข้าช่องทางที่ชำระ' : ''}'
          : (state.error ?? 'ทำรายการไม่สำเร็จ')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final reviews = context.watch<ReviewsController>();
    if (state.bookings.isEmpty) {
      return const EmptyState(icon: Icons.confirmation_number_outlined, message: 'ยังไม่มีการจอง');
    }
    return ContentWidth(
      child: RefreshIndicator(
        onRefresh: state.refreshAccount,
        child: ListView.builder(
          padding: const EdgeInsets.all(SabaiSpace.page),
          itemCount: state.bookings.length,
          itemBuilder: (context, i) {
            final b = state.bookings[i];
            final canReview = b.canRequestRefund && !reviews.hasReviewedBooking(b.id);
            return RecordCard(
              title: b.title,
              status: StatusChip(statusLabel(b.status), tone: statusToneOf(b.status)),
              children: [
                Text(b.code, style: Theme.of(context).textTheme.bodySmall),
                Text(formatBaht(b.amount), style: Theme.of(context).textTheme.titleSmall),
                if (b.canRequestRefund)
                  CardActions(children: [
                    if (canReview)
                      FilledButton(
                        key: Key('review-${b.id}'),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => ReviewFormScreen(booking: b)),
                        ),
                        child: const Text('เขียนรีวิว'),
                      ),
                    OutlinedButton(
                      key: Key('refund-${b.id}'),
                      onPressed: () => _cancel(context, b),
                      child: const Text('ขอคืนเงิน'),
                    ),
                  ]),
              ],
            );
          },
        ),
      ),
    );
  }
}
