import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/errors/api_error.dart';
import '../../core/util/format.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/models.dart';

/// Shows the provider's PromptPay QR and waits for the SERVER to report the booking as paid, by polling [check].
/// Scanning, the countdown and the "check now" button never mark anything as paid on their own.
/// [onFinal] receives the server's snapshot once it is paid, failed or expired (exactly once).
class PromptPayWait extends StatefulWidget {
  const PromptPayWait({
    super.key,
    required this.result,
    required this.check,
    required this.onFinal,
    this.pollInterval = const Duration(seconds: 4),
    this.clock = DateTime.now,
  });

  final CheckoutResult result;
  final Future<BookingStatusSnapshot> Function(String bookingId) check;
  final void Function(BookingStatusSnapshot snapshot) onFinal;
  final Duration pollInterval;
  final DateTime Function() clock;

  @override
  State<PromptPayWait> createState() => _PromptPayWaitState();
}

class _PromptPayWaitState extends State<PromptPayWait> {
  Timer? _poll;
  Timer? _tick;
  bool _done = false;
  bool _inFlight = false;
  String? _checkError;
  DateTime? _expiresAt;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = widget.clock();
    _expiresAt = DateTime.tryParse(widget.result.expiresAt);
    _poll = Timer.periodic(widget.pollInterval, (_) => _check());
    if (_expiresAt != null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _now = widget.clock());
        if (_secondsLeft == 0) _check(); // the server expires the booking: ask it once more
      });
      if (_secondsLeft == 0) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  int? get _secondsLeft {
    final e = _expiresAt;
    if (e == null) return null;
    final s = e.difference(_now).inSeconds;
    return s < 0 ? 0 : s;
  }

  Future<void> _check() async {
    if (_done || _inFlight) return;
    _inFlight = true;
    try {
      final s = await widget.check(widget.result.bookingId);
      if (!mounted || _done) return;
      setState(() => _checkError = null);
      if (s.outcome != PaymentOutcome.waiting) {
        _stop();
        widget.onFinal(s);
      }
    } catch (e) {
      // a network blip is not a failed payment: keep waiting
      if (mounted && !_done) setState(() => _checkError = describeApiErrorTh(e));
    } finally {
      _inFlight = false;
    }
  }

  void _stop() {
    _done = true;
    _poll?.cancel();
    _tick?.cancel();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = _secondsLeft;
    final amount = formatBaht(widget.result.payableTotal);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text('ชำระเงินด้วยพร้อมเพย์', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        const Text('สแกน QR นี้ด้วยแอปธนาคารของคุณ'),
        const SizedBox(height: 12),
        Container(
          // always white, also in dark mode: scanners need the contrast
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(SabaiRadius.card),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          padding: const EdgeInsets.all(16),
          child: QrImageView(
            key: const Key('promptpayQr'),
            data: widget.result.qrPayload,
            size: 220,
            backgroundColor: Colors.white,
            errorCorrectionLevel: QrErrorCorrectLevel.M,
            semanticsLabel: 'QR พร้อมเพย์ ยอด $amount',
            errorStateBuilder: (context, error) => const Text('แสดง QR ไม่ได้ กรุณาลองใหม่'),
          ),
        ),
        const SizedBox(height: 12),
        Text(amount, key: const Key('qrAmount'), style: theme.textTheme.headlineMedium),
        if (left != null)
          Text('ชำระภายใน ${formatCountdown(left)} นาที', key: const Key('qrCountdown')),
        const SizedBox(height: 8),
        Text('กำลังรอการยืนยันการชำระเงินจากธนาคาร...',
            style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w600)),
        if (_checkError != null)
          FormError('ตรวจสอบสถานะไม่สำเร็จ ($_checkError) ระบบจะลองใหม่อัตโนมัติ', textKey: const Key('qrCheckError')),
        const SizedBox(height: 8),
        const Text('การจองจะยืนยันเมื่อได้รับการยืนยันจากผู้ให้บริการชำระเงินเท่านั้น', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        OutlinedButton(key: const Key('qrCheckNow'), onPressed: _check, child: const Text('ตรวจสอบสถานะตอนนี้')),
      ],
    );
  }
}

/// "m:ss"
String formatCountdown(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}
