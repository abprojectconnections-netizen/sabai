import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/admin_models.dart';
import '../../state/admin_controller.dart';

/// Search and filter accounts; tap one to inspect it and suspend or reactivate it.
class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({super.key});

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AdminController>().loadUsers(query: '', status: '');
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static const _filters = [('', 'ทั้งหมด'), ('ACTIVE', 'ใช้งานอยู่'), ('SUSPENDED', 'ถูกระงับ')];

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AdminController>();
    return Scaffold(
      appBar: AppBar(title: const Text('ผู้ใช้')),
      body: ContentWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 12, SabaiSpace.page, 8),
            child: SearchField(
              fieldKey: const Key('userSearchField'),
              buttonKey: const Key('userSearchButton'),
              controller: _search,
              hint: 'ค้นหาจากอีเมล',
              onSearch: (v) => c.loadUsers(query: v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SabaiSpace.page),
            child: FilterChips(keyPrefix: 'filter', options: _filters, selected: c.userStatus, onSelected: (s) => c.loadUsers(status: s)),
          ),
          Expanded(child: _body(c)),
        ]),
      ),
    );
  }

  Widget _body(AdminController c) {
    if (c.usersLoading && c.users.isEmpty) return const LoadingState();
    if (c.usersError != null && c.users.isEmpty) {
      return ErrorState(message: c.usersError!, messageKey: const Key('usersError'), onRetry: () => c.loadUsers());
    }
    if (c.users.isEmpty) {
      return const EmptyState(icon: Icons.person_search_outlined, message: 'ไม่พบผู้ใช้ที่ตรงกับเงื่อนไข', messageKey: Key('usersEmpty'));
    }
    return RefreshIndicator(
      onRefresh: () => c.loadUsers(),
      child: ListView.builder(
        padding: const EdgeInsets.all(SabaiSpace.page),
        itemCount: c.users.length + 1,
        itemBuilder: (context, i) {
          if (i == c.users.length) {
            return ListFooter(
              shown: c.users.length,
              total: c.usersTotal,
              countKey: const Key('usersCount'),
              moreKey: const Key('usersMore'),
              hasMore: c.hasMoreUsers,
              onMore: c.usersLoading ? null : c.loadMoreUsers,
            );
          }
          final u = c.users[i];
          return Card(
            child: ListTile(
              key: Key('user-${u.id}'),
              leading: LeadingIcon(u.suspended ? Icons.block : Icons.person_outline, danger: u.suspended),
              title: Text(u.email),
              subtitle: Text(u.roles.join(', ')),
              trailing: u.suspended
                  ? StatusChip('ถูกระงับ', key: Key('badge-${u.id}'), tone: StatusTone.danger)
                  : const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AdminUserDetailScreen(userId: u.id))),
            ),
          );
        },
      ),
    );
  }
}

/// One account. Suspending needs a reason and is recorded in the audit trail by the server.
class AdminUserDetailScreen extends StatefulWidget {
  const AdminUserDetailScreen({super.key, required this.userId});

  final String userId;

  @override
  State<AdminUserDetailScreen> createState() => _AdminUserDetailScreenState();
}

class _AdminUserDetailScreenState extends State<AdminUserDetailScreen> {
  AdminUser? _user;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final c = context.read<AdminController>();
    final u = await c.loadUser(widget.userId);
    if (!mounted) return;
    setState(() {
      _user = u;
      _error = u == null ? (c.actionError ?? 'โหลดข้อมูลไม่สำเร็จ') : null;
    });
  }

  Future<void> _change(String status) async {
    final user = _user;
    if (user == null) return;
    String reason = '';
    if (status == 'SUSPENDED') {
      final r = await reasonDialog(
        context,
        title: 'ระงับบัญชีนี้?',
        message: user.email,
        label: 'เหตุผล (จำเป็น)',
        confirmLabel: 'ระงับบัญชี',
        fieldKey: const Key('reasonField'),
        confirmKey: const Key('confirmSuspend'),
        minLength: 3,
        maxLength: 500,
        tooShort: 'กรุณาระบุเหตุผลอย่างน้อย 3 ตัวอักษร',
        destructive: true,
      );
      if (r == null) return;
      reason = r;
    } else {
      final ok = await confirmDialog(
        context,
        title: 'เปิดใช้งานบัญชีอีกครั้ง?',
        message: user.email,
        confirmLabel: 'เปิดใช้งาน',
        confirmKey: const Key('confirmReactivate'),
      );
      if (!ok) return;
    }
    if (!mounted) return;
    final c = context.read<AdminController>();
    setState(() => _busy = true);
    final ok = await c.setStatus(user.id, status, reason: reason);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _user = user.copyWith(status: status);
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? (status == 'SUSPENDED' ? 'ระงับบัญชีแล้ว' : 'เปิดใช้งานบัญชีแล้ว') : (c.actionError ?? 'ดำเนินการไม่สำเร็จ')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final u = _user;
    return Scaffold(
      appBar: AppBar(title: const Text('รายละเอียดผู้ใช้')),
      body: ContentWidth.form(
        child: u == null
              ? (_error == null ? const LoadingState() : ErrorState(message: _error!, messageKey: const Key('userError'), onRetry: _load))
              : ListView(padding: const EdgeInsets.all(SabaiSpace.page), children: [
                Text(u.email, key: const Key('detailEmail'), style: Theme.of(context).textTheme.titleLarge),
                if (u.displayName != null && u.displayName!.isNotEmpty) Text(u.displayName!),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  StatusChip(u.suspended ? 'ถูกระงับ' : 'ใช้งานอยู่', key: const Key('detailStatus'), tone: statusTone(u.status)),
                  for (final r in u.roles) StatusChip(r),
                ]),
                const SizedBox(height: 12),
                Text('สมัครเมื่อ ${formatDate(u.createdAt)}'),
                Text(u.lastLoginAt == null ? 'ยังไม่เคยเข้าสู่ระบบ' : 'เข้าสู่ระบบล่าสุด ${formatDate(u.lastLoginAt!)}'),
                if (u.pendingRoles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('คำขอสิทธิ์ที่รออนุมัติ: ${u.pendingRoles.join(', ')}', key: const Key('pendingRoles')),
                ],
                const SizedBox(height: 24),
                if (u.suspended)
                  FilledButton(key: const Key('reactivateButton'), onPressed: _busy ? null : () => _change('ACTIVE'), child: const Text('เปิดใช้งานบัญชีอีกครั้ง'))
                else
                  FilledButton(
                    key: const Key('suspendButton'),
                    style: SabaiButtons.danger(context),
                    onPressed: _busy ? null : () => _change('SUSPENDED'),
                    child: const Text('ระงับบัญชี'),
                  ),
                const SizedBox(height: 8),
                Text('การเปลี่ยนสถานะมีผลทันทีและถูกบันทึกในประวัติตรวจสอบ ไม่สามารถเปลี่ยนสถานะบัญชีของตัวเองได้',
                    style: Theme.of(context).textTheme.bodySmall),
              ]),
      ),
    );
  }
}
