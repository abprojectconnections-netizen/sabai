import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/widgets/sabai_ui.dart';
import '../../state/settings_controller.dart';

/// Device-only preferences. Password change and account deletion are NOT here: the backend has no such endpoints yet,
/// and the app must not pretend to do them.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    return Scaffold(
      appBar: AppBar(title: const Text('การตั้งค่า')),
      body: ContentWidth.form(
        child: ListView(
          padding: const EdgeInsets.all(SabaiSpace.page),
          children: [
            const SectionTitle('ธีม'),
            const SizedBox(height: 4),
            SegmentedButton<ThemeMode>(
              key: const Key('themeSelector'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ThemeMode.light, label: Text('สว่าง')),
                ButtonSegment(value: ThemeMode.dark, label: Text('มืด')),
                ButtonSegment(value: ThemeMode.system, label: Text('ตามระบบ')),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) => s.setThemeMode(v.first),
            ),
            const SizedBox(height: 12),
            MenuSection(title: 'การเตือนบนอุปกรณ์นี้', children: [
              SwitchListTile(
                key: const Key('notifyTripSwitch'),
                title: const Text('เตือนก่อนเดินทาง'),
                subtitle: const Text('เก็บเฉพาะในเครื่องนี้'),
                value: s.notifyTrip,
                onChanged: s.setNotifyTrip,
              ),
              SwitchListTile(
                key: const Key('notifyPromoSwitch'),
                title: const Text('โปรโมชั่นและคูปอง'),
                subtitle: const Text('เก็บเฉพาะในเครื่องนี้'),
                value: s.notifyPromo,
                onChanged: s.setNotifyPromo,
              ),
            ]),
            const MenuSection(title: 'บัญชี', children: [
              ListTile(
                leading: Icon(Icons.lock_outline),
                title: Text('เปลี่ยนรหัสผ่าน / ลบบัญชี'),
                subtitle: Text('ยังไม่เปิดให้ใช้ เพราะระบบหลังบ้านยังไม่รองรับ'),
                enabled: false,
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
