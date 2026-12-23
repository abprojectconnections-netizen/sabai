import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/widgets/sabai_ui.dart';
import '../../data/models/admin_models.dart';
import '../../data/models/staff_models.dart' show statusLabelTh;
import '../../state/admin_controller.dart';
import '../../state/app_state.dart';
import '../staff/moderation_screen.dart';
import 'admin_users_screen.dart';
import 'audit_screen.dart';
import 'feature_flags_screen.dart';
import 'ops_alerts_screen.dart';

/// Landing page of the admin console: live counts from the backend and links to the tools this person may use.
/// The server checks every request; the links are only shown when /me says the permission is held.
class AdminConsoleScreen extends StatefulWidget {
  const AdminConsoleScreen({super.key});

  @override
  State<AdminConsoleScreen> createState() => _AdminConsoleScreenState();
}

class _AdminConsoleScreenState extends State<AdminConsoleScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.read<AppState>().account.canViewDashboard) context.read<AdminController>().loadStats();
    });
  }

  void _push(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AdminController>();
    final account = context.watch<AppState>().account;
    return Scaffold(
      appBar: AppBar(title: const Text('คอนโซลผู้ดูแล')),
      body: ContentWidth(
        child: RefreshIndicator(
          onRefresh: c.loadStats,
          child: ListView(
            padding: const EdgeInsets.all(SabaiSpace.page),
            children: [
              if (account.canViewDashboard) ...[
                if (c.statsLoading && c.stats == null)
                  const LoadingState()
                else if (c.statsError != null && c.stats == null)
                  ErrorState(message: c.statsError!, messageKey: const Key('dashboardError'), onRetry: c.loadStats)
                else if (c.stats != null)
                  _Stats(stats: c.stats!),
                const SizedBox(height: 16),
              ],
              MenuSection(title: 'เครื่องมือผู้ดูแล', children: [
                if (account.canViewOpsAlerts)
                  MenuTile(
                    key: const Key('opsAlertsTile'),
                    icon: Icons.notification_important_outlined,
                    title: 'การแจ้งเตือนการปฏิบัติงาน',
                    subtitle: 'ชำระเงินล่าช้า คืนเงินค้างหรือล้มเหลว webhook ถูกปฏิเสธ การจองค้าง',
                    onTap: () => _push(const OpsAlertsScreen()),
                  ),
                if (account.canManageUsers)
                  MenuTile(
                    key: const Key('usersTile'),
                    icon: Icons.people_outline,
                    title: 'ผู้ใช้',
                    subtitle: 'ค้นหา ดูรายละเอียด ระงับหรือเปิดใช้งานบัญชี',
                    onTap: () => _push(const AdminUsersScreen()),
                  ),
                if (account.canManageConfig)
                  MenuTile(
                    key: const Key('flagsTile'),
                    icon: Icons.toggle_on_outlined,
                    title: 'ฟีเจอร์ที่ปิดเปิดได้',
                    subtitle: 'ปิดโพสต์ชุมชนหรือการเก็บคูปองชั่วคราว',
                    onTap: () => _push(const FeatureFlagsScreen()),
                  ),
                if (account.canReadAudit)
                  MenuTile(
                    key: const Key('auditTile'),
                    icon: Icons.fact_check_outlined,
                    title: 'ประวัติตรวจสอบ (Audit)',
                    subtitle: 'อ่านอย่างเดียว เรียงจากใหม่ไปเก่า',
                    onTap: () => _push(const AuditScreen()),
                  ),
                if (account.canModerateCommunity)
                  MenuTile(
                    key: const Key('consoleModerationTile'),
                    icon: Icons.shield_outlined,
                    title: 'ตรวจสอบรายงานชุมชน',
                    subtitle: 'โพสต์ที่สมาชิกรายงาน',
                    onTap: () => _push(const ModerationScreen()),
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.stats});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final cards = <(String, String, int)>[
      ('stat-users-total', 'ผู้ใช้ทั้งหมด', stats.usersTotal),
      ('stat-users-active', 'ใช้งานอยู่', stats.usersActive),
      ('stat-users-suspended', 'ถูกระงับ', stats.usersSuspended),
      ('stat-users-new', 'สมัครใหม่ 7 วัน', stats.usersNew7),
      ('stat-bookings-total', 'การจองทั้งหมด', stats.bookingsTotal),
      ('stat-bookings-new', 'จองใหม่ 7 วัน', stats.bookingsNew7),
    ];
    final queues = <(String, String, int)>[
      ('queue-reports', 'รายงานชุมชนที่รอตรวจ', stats.queue('community_reports_open')),
      ('queue-tickets', 'ตั๋วช่วยเหลือที่เปิดอยู่', stats.queue('tickets_open')),
      ('queue-disputes', 'ข้อพิพาทที่เปิดอยู่', stats.queue('disputes_open')),
      ('queue-refunds', 'คำขอคืนเงินที่ค้าง', stats.queue('refunds_open')),
      ('queue-partners', 'พาร์ตเนอร์รออนุมัติ', stats.queue('partners_pending')),
      ('queue-roles', 'คำขอสิทธิ์ที่รออนุมัติ', stats.queue('role_requests_pending')),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionTitle('ภาพรวมระบบ'),
      _StatGrid(cards),
      const SectionTitle('งานที่รอดำเนินการ'),
      _StatGrid(queues),
      if (stats.bookingsByStatus.isNotEmpty) ...[
        const SectionTitle('การจองตามสถานะ'),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in stats.bookingsByStatus.entries) StatusChip('${statusLabelTh(e.key)} ${e.value}', tone: statusTone(e.key)),
        ]),
      ],
    ]);
  }
}

/// Equal cards that fill the row: two columns on phones, three on wide windows.
class _StatGrid extends StatelessWidget {
  const _StatGrid(this.items);

  final List<(String, String, int)> items;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final columns = box.maxWidth >= 560 ? 3 : 2;
    final width = (box.maxWidth - SabaiSpace.gap * (columns - 1)) / columns;
    return Wrap(spacing: SabaiSpace.gap, children: [
      for (final (id, label, value) in items) SizedBox(width: width, child: _StatCard(id: id, label: label, value: value)),
    ]);
  });
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.id, required this.label, required this.value});

  final String id;
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(SabaiSpace.page),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$value', key: Key(id), style: text.headlineSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 4),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
        ]),
      ),
    );
  }
}
