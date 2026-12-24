/// Save / load slots (port of SaveDialog.tsx) as a bottom sheet.
library;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class SaveSheet extends StatefulWidget {
  const SaveSheet({
    required this.store,
    required this.onSave,
    required this.onLoad,
    super.key,
  });
  final SaveStore store;

  /// Writes the current game to a slot.
  final Future<void> Function(String slot) onSave;
  final ValueChanged<String> onLoad;

  @override
  State<SaveSheet> createState() => _SaveSheetState();
}

class _SaveSheetState extends State<SaveSheet> {
  final _slot = TextEditingController(text: 'slot-1');

  @override
  void dispose() {
    _slot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final saves = widget.store.list();
    final slot = _slot.text.trim();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Save / Load', style: Theme.of(context).textTheme.titleLarge),
            Gap(
              children: [
                SizedBox(
                  width: 200,
                  child: TextField(
                    key: const ValueKey('slot-name'),
                    controller: _slot,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Slot name'),
                  ),
                ),
                FilledButton(
                  onPressed: slot.isEmpty
                      ? null
                      : () async {
                          await widget.onSave(slot);
                          setState(() {});
                        },
                  child: const Text('Save here'),
                ),
              ],
            ),
            if (saves.isEmpty) const Hint('No saves yet.'),
            PagedList(
              count: saves.length,
              rowHeight: 64,
              maxRows: 4,
              builder: (context, i) {
                final s = saves[i];
                return ListTile(
                  key: ValueKey('slot-${s.slot}'),
                  title: Text(s.slot),
                  subtitle: Text(
                    '${s.savedAt.replaceFirst('T', ' ').split('.').first}'
                    ' · ${jsFixed(s.size / 1024, 0)} KB',
                  ),
                  trailing: Wrap(
                    children: [
                      TextButton(
                        style: AppButton.small,
                        onPressed: () => widget.onLoad(s.slot),
                        child: const Text('Load'),
                      ),
                      TextButton(
                        style: AppButton.small,
                        onPressed: () => setState(() => _slot.text = s.slot),
                        child: const Text('Overwrite…'),
                      ),
                      IconButton(
                        tooltip: 'Delete',
                        onPressed: () async {
                          await widget.store.remove(s.slot);
                          setState(() {});
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
