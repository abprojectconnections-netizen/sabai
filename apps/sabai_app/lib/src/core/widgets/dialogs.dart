import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Asks before an action. Cancel is always on the left, the action on the right, and destructive actions are red.
/// Returns true only when the person pressed the action button.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  String confirmLabel = 'ยืนยัน',
  Key? confirmKey,
  Key? cancelKey,
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: message == null ? null : Text(message),
        actions: [
          TextButton(key: cancelKey, onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
          FilledButton(
            key: confirmKey,
            style: destructive ? SabaiButtons.danger(ctx) : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ??
    false;

/// Like [confirmDialog] with a text field for the reason or note. Returns the trimmed text (possibly empty when it is
/// optional), or null when cancelled.
Future<String?> reasonDialog(
  BuildContext context, {
  required String title,
  String? message,
  required String label,
  required String confirmLabel,
  Key? fieldKey,
  Key? errorKey,
  Key? confirmKey,
  Key? cancelKey,
  int minLength = 0,
  required int maxLength,
  String tooShort = '',
  int maxLines = 3,
  bool destructive = false,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _ReasonDialog(
        title: title,
        message: message,
        label: label,
        confirmLabel: confirmLabel,
        fieldKey: fieldKey,
        errorKey: errorKey,
        confirmKey: confirmKey,
        cancelKey: cancelKey,
        minLength: minLength,
        maxLength: maxLength,
        tooShort: tooShort,
        maxLines: maxLines,
        destructive: destructive,
      ),
    );

/// Owns its text controller so it is disposed with the dialog, after the close animation.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.message,
    required this.label,
    required this.confirmLabel,
    required this.fieldKey,
    required this.errorKey,
    required this.confirmKey,
    required this.cancelKey,
    required this.minLength,
    required this.maxLength,
    required this.tooShort,
    required this.maxLines,
    required this.destructive,
  });

  final String title;
  final String? message;
  final String label;
  final String confirmLabel;
  final Key? fieldKey;
  final Key? errorKey;
  final Key? confirmKey;
  final Key? cancelKey;
  final int minLength;
  final int maxLength;
  final String tooShort;
  final int maxLines;
  final bool destructive;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _text = TextEditingController();
  bool _short = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _text.text.trim();
    if (t.length < widget.minLength) return setState(() => _short = true);
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(widget.title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.message != null) ...[Text(widget.message!), const SizedBox(height: 16)],
          TextField(
            key: widget.fieldKey,
            controller: _text,
            maxLength: widget.maxLength,
            minLines: 1,
            maxLines: widget.maxLines,
            decoration: InputDecoration(
              labelText: widget.label,
              error: _short ? Text(widget.tooShort, key: widget.errorKey, style: TextStyle(color: Theme.of(context).colorScheme.error)) : null,
            ),
          ),
        ]),
        actions: [
          TextButton(key: widget.cancelKey, onPressed: () => Navigator.pop(context), child: const Text('ยกเลิก')),
          FilledButton(
            key: widget.confirmKey,
            style: widget.destructive ? SabaiButtons.danger(context) : null,
            onPressed: _submit,
            child: Text(widget.confirmLabel),
          ),
        ],
      );
}
