import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/widgets/sabai_ui.dart';
import '../../state/app_state.dart';
import '../admin/admin_console_screen.dart';
import '../auth/login_screen.dart';
import '../coupons/coupons_screen.dart';
import '../finance/finance_screen.dart';
import '../partner/partner_screen.dart';
import '../reviews/my_reviews_screen.dart';
import '../staff/moderation_screen.dart';
import '../staff/staff_queues_screen.dart';
import '../support/help_screen.dart';
import '../settings/settings_screen.dart';
import '../wallet/wallet_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  /// The module menu, in one place. A module appears only when /me says this person may use it; the server checks every
  /// call anyway. Sections without a visible entry are not shown.
  static List<(String, List<_Module>)> _menu(AppState state) {
    final signedIn = state.signedIn;
    final account = state.account;
    return [
      ('บัญชีของฉัน', [
        // Wallet is closed (owner decision 2026-12-07): refunds go back to the original payment method only.
        if (signedIn && walletEnabled)
          _Module('walletTile', Icons.account_balance_wallet_outlined, 'กระเป๋าเงิน', 'เครดิตเงินคืน',
              () => Scaffold(appBar: AppBar(title: const Text('กระเป๋าเงิน')), body: const WalletScreen())),
        if (signedIn) ...[
          const _Module('couponsTile', Icons.local_offer_outlined, 'คูปองของฉัน', 'บันทึกรหัสและดูสถานะ', CouponsScreen.new),
          const _Module('myReviewsTile', Icons.star_outline, 'รีวิวของฉัน', 'รีวิวที่เขียนจากการจอง', MyReviewsScreen.new),
        ],
      ]),
      ('ร้านและงานเจ้าหน้าที่', [
        if (signedIn && account.isPartnerUser)
          const _Module('partnerTile', Icons.storefront_outlined, 'ร้านของฉัน', 'สินค้า การจอง รอบจ่ายของร้าน', PartnerScreen.new),
        if (signedIn && account.hasStaffQueues)
          const _Module('staffQueuesTile', Icons.assignment_outlined, 'คิวงานเจ้าหน้าที่', 'การจอง ข้อพิพาท ตั๋วช่วยเหลือ พาร์ตเนอร์', StaffQueuesScreen.new),
        if (signedIn && account.canModerateCommunity)
          const _Module('moderationTile', Icons.shield_outlined, 'ตรวจสอบรายงานชุมชน', 'โพสต์ที่สมาชิกรายงาน', ModerationScreen.new),
        if (signedIn && account.hasFinance)
          const _Module('financeTile', Icons.payments_outlined, 'การเงิน', 'คำขอคืนเงิน รอบจ่ายพาร์ตเนอร์', FinanceScreen.new),
        if (signedIn && account.hasAdminConsole)
          const _Module('adminConsoleTile', Icons.admin_panel_settings_outlined, 'คอนโซลผู้ดูแล', 'ผู้ใช้ ประวัติตรวจสอบ ภาพรวมระบบ', AdminConsoleScreen.new),
      ]),
      ('ทั่วไป', [
        const _Module('helpTile', Icons.help_outline, 'ช่วยเหลือ', 'คำถามที่พบบ่อยและการแจ้งปัญหา', HelpScreen.new),
        const _Module('settingsTile', Icons.settings_outlined, 'การตั้งค่า', 'ธีมและการเตือน', SettingsScreen.new),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final s = state.session;
    final name = s == null ? '' : (s.displayName.isEmpty ? s.email : s.displayName);
    return ContentWidth(
      child: ListView(
        padding: const EdgeInsets.all(SabaiSpace.page),
        children: [
          Row(children: [
            CircleAvatar(
              radius: 28,
              child: s == null ? const Icon(Icons.person_outline) : Text(name.isEmpty ? '?' : name.characters.first.toUpperCase()),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: s == null
                  ? FilledButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LoginScreen())),
                    child: const Text('เข้าสู่ระบบ / สมัครสมาชิก'),
                  )
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, key: const Key('profileName'), style: Theme.of(context).textTheme.titleLarge),
                    if (s.email.isNotEmpty) Text(s.email, style: Theme.of(context).textTheme.bodySmall),
                  ]),
            ),
          ]),
          const SizedBox(height: 8),
          for (final (title, modules) in _menu(state))
            MenuSection(title: title, children: [
              for (final m in modules)
                MenuTile(
                  key: Key(m.key),
                  icon: m.icon,
                  title: m.title,
                  subtitle: m.subtitle,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => m.screen())),
                ),
            ]),
          if (state.signedIn) ...[
            const SizedBox(height: 8),
            MenuSection(children: [
              MenuTile(key: const Key('logoutTile'), icon: Icons.logout, title: 'ออกจากระบบ', danger: true, onTap: state.logout),
            ]),
          ],
        ],
      ),
    );
  }
}

class _Module {
  const _Module(this.key, this.icon, this.title, this.subtitle, this.screen);

  final String key;
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget Function() screen;
}
