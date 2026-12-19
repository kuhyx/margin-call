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

/// Content of any height that never scrolls: laid out at full width and, if
/// taller than the space it is given, scaled down to fit.
class FitBox extends StatelessWidget {
  const FitBox({
    required this.children,
    this.padding = const EdgeInsets.all(AppSpacing.md),
    super.key,
  });
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: c.maxWidth,
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}

/// A layout that fills its space (Expanded children) but needs at least
/// [minHeight]: with less room (e.g. the keyboard is up) it is laid out at
/// [minHeight] and scaled down instead of overflowing or scrolling.
class MinFit extends StatelessWidget {
  const MinFit({required this.minHeight, required this.child, super.key});
  final double minHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => c.maxHeight >= minHeight
        ? child
        : FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topCenter,
            child: SizedBox(width: c.maxWidth, height: minHeight, child: child),
          ),
  );
}

/// A list without scrolling: shows the rows that fit in its height and pages
/// through the rest with ‹ › buttons. With an unbounded height it shows at
/// most [maxRows] rows per page.
class PagedList extends StatefulWidget {
  const PagedList({
    required this.count,
    required this.rowHeight,
    required this.builder,
    this.maxRows = 3,
    super.key,
  });
  final int count;
  final double rowHeight;
  final IndexedWidgetBuilder builder;
  final int maxRows;

  @override
  State<PagedList> createState() => _PagedListState();
}

class _PagedListState extends State<PagedList> {
  static const _pager = 40.0;
  int _page = 0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final n = widget.count;
      final rh = widget.rowHeight;
      final bounded = c.hasBoundedHeight;
      final fit = bounded ? (c.maxHeight / rh).floor() : widget.maxRows;
      final paged = n > fit;
      final per = !paged
          ? n
          : bounded
          ? ((c.maxHeight - _pager) / rh).floor().clamp(1, n)
          : fit.clamp(1, n);
      final pages = per == 0 ? 1 : (n / per).ceil();
      final page = _page.clamp(0, pages - 1);
      final from = page * per;
      final to = (from + per).clamp(0, n);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = from; i < to; i++)
            SizedBox(height: rh, child: widget.builder(context, i)),
          if (paged)
            SizedBox(
              height: _pager,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous page',
                    onPressed: page > 0
                        ? () => setState(() => _page = page - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${from + 1}–$to of $n'),
                  IconButton(
                    tooltip: 'Next page',
                    onPressed: page < pages - 1
                        ? () => setState(() => _page = page + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
