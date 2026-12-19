/// Small building blocks shared by the tabs.
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Runs a command and reports it in a snack bar.
typedef RunCommand = void Function(Command command, String label);

/// Green / red / neutral text colour for a signed value.
Color? signColor(BuildContext context, double v) {
  if (v > 0) return Theme.of(context).extension<AppStatusColors>()!.success;
  if (v < 0) return Theme.of(context).colorScheme.error;
  return null;
}

/// Parses a number field; null when empty or not a number.
double? parseNum(String s) => double.tryParse(s.trim());

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, 0, AppSpacing.sm),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

/// A muted hint line.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Label on the left, value on the right.
class KvRow extends StatelessWidget {
  const KvRow(this.label, this.value, {this.color, super.key});
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Text(value, style: TextStyle(color: color)),
      ],
    ),
  );
}

/// A compact number input.
class NumField extends StatelessWidget {
  const NumField({
    required this.controller,
    required this.label,
    this.onChanged,
    super.key,
  });
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: onChanged,
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    decoration: InputDecoration(labelText: label, isDense: true),
  );
}

/// A rounded card around a tab section.
class Panel extends StatelessWidget {
  const Panel({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: AppSpacing.md),
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// Children laid out in a wrapping row with even gaps.
class Gap extends StatelessWidget {
  const Gap({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
    child: Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    ),
  );
}

/// A number field that takes a fixed width inside a [Gap].
class SizedNum extends StatelessWidget {
  const SizedNum(this.controller, this.label, {this.width = 120, super.key});
  final TextEditingController controller;
  final String label;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: NumField(controller: controller, label: label),
  );
}
