import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/format.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../state/app_state.dart';

/// Read-only: the wallet holds refund credit only; it cannot be topped up, transferred or used to pay.

/// Sabai Wallet is closed by the owner decision of 2026-12-07: refunds go back to the original payment method only,
/// and stored value would need Bank of Thailand e-Money review first. The screen stays in the code, unreachable, so
/// it can be switched back on once that review and the consent wording are approved.
const bool walletEnabled = false;

class WalletScreen extends StatelessWidget {
  const WalletScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final w = context.watch<AppState>().wallet;
    return ContentWidth(
      child: ListView(padding: const EdgeInsets.all(SabaiSpace.page), children: [
        RecordCard(title: 'เครดิตเงินคืน', children: [
          Text(formatBaht(w.balance), style: Theme.of(context).textTheme.headlineMedium),
        ]),
        if (w.transactions.isEmpty) const EmptyState(icon: Icons.receipt_long_outlined, message: 'ยังไม่มีรายการ'),
        MenuSection(title: 'รายการ', children: [
          for (final t in w.transactions)
            ListTile(
              title: Text(t.label),
              subtitle: Text(t.date),
              trailing: Text('${t.isCredit ? '+' : '-'}${formatBaht(t.amount)}'),
            ),
        ]),
      ]),
    );
  }
}
