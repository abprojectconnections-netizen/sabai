import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Information the user should read before acting (sandbox, limits). Not an error.
class NoticeCard extends StatelessWidget {
  const NoticeCard(this.text, {super.key, this.textKey});

  final String text;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final c = SabaiStatusColors.of(context).warning;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(SabaiRadius.field)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.info_outline, size: 20, color: c.fg),
        const SizedBox(width: 10),
        Expanded(child: Text(text, key: textKey, style: TextStyle(color: Theme.of(context).colorScheme.onTertiaryContainer))),
      ]),
    );
  }
}

/// Problem with what was entered or sent, shown next to the button that failed.
class FormError extends StatelessWidget {
  const FormError(this.message, {super.key, this.textKey});

  final String message;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline, size: 20, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(message, key: textKey, style: TextStyle(color: color))),
      ]),
    );
  }
}

/// Search box with the same submit button in every list.
class SearchField extends StatelessWidget {
  const SearchField({super.key, this.fieldKey, this.buttonKey, required this.controller, required this.hint, this.icon = Icons.search, this.tooltip = 'ค้นหา', required this.onSearch});

  final Key? fieldKey;
  final Key? buttonKey;
  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final String tooltip;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) => TextField(
        key: fieldKey,
        controller: controller,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: Icon(icon),
          suffixIcon: IconButton(key: buttonKey, icon: const Icon(Icons.arrow_forward), tooltip: tooltip, onPressed: () => onSearch(controller.text)),
        ),
        onSubmitted: onSearch,
      );
}

/// Single-choice filter chips above a list. [keyPrefix] plus the value (or `all`) is the key of each chip.
class FilterChips extends StatelessWidget {
  const FilterChips({super.key, required this.keyPrefix, required this.options, required this.selected, required this.onSelected});

  final String keyPrefix;
  final List<(String, String)> options;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Wrap(spacing: 8, runSpacing: 4, children: [
          for (final (value, label) in options)
            ChoiceChip(
              key: Key('$keyPrefix-${value.isEmpty ? 'all' : value}'),
              label: Text(label),
              selected: selected == value,
              onSelected: (_) => onSelected(value),
            ),
        ]),
      );
}

/// A date or time that opens a picker: looks like the other fields of the form.
class PickerField extends StatelessWidget {
  const PickerField({super.key, required this.icon, required this.label, this.value, required this.onTap});

  final IconData icon;
  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(SabaiRadius.field),
            onTap: onTap,
            child: InputDecorator(
              isEmpty: value == null,
              decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
              child: value == null ? null : Text(value!),
            ),
          ),
        ),
      );
}

/// Minus / value / plus. A null callback disables that side.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({
    super.key,
    required this.label,
    this.hint,
    required this.value,
    this.valueKey,
    this.minusKey,
    this.plusKey,
    required this.minusTooltip,
    required this.plusTooltip,
    required this.onMinus,
    required this.onPlus,
  });

  final String label;
  final String? hint;
  final int value;
  final Key? valueKey;
  final Key? minusKey;
  final Key? plusKey;
  final String minusTooltip;
  final String plusTooltip;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final style = IconButton.styleFrom(side: BorderSide(color: scheme.outlineVariant, width: 1.5));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: text.titleMedium),
            if (hint != null) Text(hint!, style: text.bodySmall),
          ]),
        ),
        IconButton(key: minusKey, tooltip: minusTooltip, style: style, onPressed: onMinus, icon: const Icon(Icons.remove)),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44),
          child: Text('$value', key: valueKey, textAlign: TextAlign.center, style: text.titleLarge),
        ),
        IconButton(key: plusKey, tooltip: plusTooltip, style: style, onPressed: onPlus, icon: const Icon(Icons.add)),
      ]),
    );
  }
}

/// Reply box of a conversation.
class ReplyBar extends StatelessWidget {
  const ReplyBar({super.key, this.fieldKey, this.sendKey, required this.controller, required this.label, required this.onSend});

  final Key? fieldKey;
  final Key? sendKey;
  final TextEditingController controller;
  final String label;

  /// Null while a reply is being sent.
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: TextField(
            key: fieldKey,
            controller: controller,
            maxLength: 2000,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(labelText: label, counterText: ''),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          key: sendKey,
          tooltip: 'ส่ง',
          style: IconButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            minimumSize: const Size(48, 48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(SabaiRadius.button)),
          ),
          onPressed: onSend,
          icon: const Icon(Icons.send),
        ),
      ]);
}
