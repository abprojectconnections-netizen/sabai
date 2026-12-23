import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class LoadingState extends StatelessWidget {
  const LoadingState({super.key});

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator(semanticsLabel: 'กำลังโหลด')),
      );
}

/// Nothing to show yet: icon, one sentence and, when there is one, the next step.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.message, this.messageKey, this.action});

  final IconData icon;
  final String message;
  final Key? messageKey;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _StateBody(icon: icon, fg: scheme.onPrimaryContainer, bg: scheme.primaryContainer, message: message, messageKey: messageKey, action: action);
  }
}

/// Something failed to load. Always offers a retry when the caller can do one.
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, this.messageKey, this.onRetry});

  final String message;
  final Key? messageKey;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = SabaiStatusColors.of(context).danger;
    return _StateBody(
      icon: Icons.error_outline,
      fg: c.fg,
      bg: c.bg,
      message: message,
      messageKey: messageKey,
      action: onRetry == null ? null : OutlinedButton(onPressed: onRetry, child: const Text('ลองอีกครั้ง')),
    );
  }
}

class _StateBody extends StatelessWidget {
  const _StateBody({required this.icon, required this.fg, required this.bg, required this.message, this.messageKey, this.action});

  final IconData icon;
  final Color fg;
  final Color bg;
  final String message;
  final Key? messageKey;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(radius: 30, backgroundColor: bg, foregroundColor: fg, child: Icon(icon, size: 26)),
            const SizedBox(height: 12),
            Text(message, key: messageKey, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ]),
        ),
      );
}
