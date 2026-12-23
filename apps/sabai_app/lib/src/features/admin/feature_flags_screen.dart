import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/widgets/sabai_ui.dart';
import '../../data/models/admin_models.dart';
import '../../state/admin_controller.dart';

/// Runtime feature switches (config.manage). Turning a feature off needs a reason, which the server writes to the audit
/// trail. The list always reflects what the server holds.
class FeatureFlagsScreen extends StatefulWidget {
  const FeatureFlagsScreen({super.key});

  @override
  State<FeatureFlagsScreen> createState() => _FeatureFlagsScreenState();
}

class _FeatureFlagsScreenState extends State<FeatureFlagsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AdminController>().loadFlags();
    });
  }

  Future<void> _toggle(FeatureFlag flag, bool enabled) async {
    final c = context.read<AdminController>();
    final messenger = ScaffoldMessenger.of(context);
    var reason = '';
    if (!enabled) {
      final r = await reasonDialog(
        context,
        title: 'ปิด ${flag.key}?',
        message: 'มีผลกับผู้ใช้ทุกคนทันที',
        label: 'เหตุผล (จำเป็น)',
        confirmLabel: 'ปิดฟีเจอร์',
        fieldKey: const Key('flagReasonField'),
        confirmKey: const Key('confirmFlagOff'),
        minLength: 3,
        maxLength: 500,
        tooShort: 'กรุณาระบุเหตุผลอย่างน้อย 3 ตัวอักษร',
        destructive: true,
      );
      if (r == null) return;
      reason = r;
    }
    final ok = await c.setFlag(flag.key, enabled, reason: reason);
    messenger.showSnackBar(SnackBar(content: Text(ok ? (enabled ? 'เปิดฟีเจอร์แล้ว' : 'ปิดฟีเจอร์แล้ว') : (c.actionError ?? 'ทำรายการไม่สำเร็จ'))));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AdminController>();
    Widget body;
    if (c.flagsLoading && c.flags.isEmpty) {
      body = const LoadingState();
    } else if (c.flagsError != null && c.flags.isEmpty) {
      body = ErrorState(message: c.flagsError!, messageKey: const Key('flagsError'), onRetry: c.loadFlags);
    } else if (c.flags.isEmpty) {
      body = const EmptyState(icon: Icons.toggle_off_outlined, message: 'ยังไม่มีฟีเจอร์ที่ปิดเปิดได้', messageKey: Key('flagsEmpty'));
    } else {
      body = RefreshIndicator(
        onRefresh: c.loadFlags,
        child: ListView(
          padding: const EdgeInsets.all(SabaiSpace.page),
          children: [
            const NoticeCard('ปิดฟีเจอร์เมื่อเกิดเหตุฉุกเฉิน เช่น สแปมท่วมชุมชน การเปลี่ยนมีผลกับผู้ใช้ทุกคนทันที และถูกบันทึกใน Audit'),
            MenuSection(children: [
              for (final f in c.flags)
                SwitchListTile(
                  key: Key('flag-${f.key}'),
                  value: f.enabled,
                  title: Text(f.key),
                  subtitle: Text([f.description, if (f.updatedBy != null) 'แก้ไขล่าสุดโดย ${f.updatedBy}'].where((s) => s.isNotEmpty).join('\n')),
                  isThreeLine: f.description.isNotEmpty && f.updatedBy != null,
                  onChanged: (v) => _toggle(f, v),
                ),
            ]),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('ฟีเจอร์ที่ปิดเปิดได้')),
      body: ContentWidth(child: body),
    );
  }
}
