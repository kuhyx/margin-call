/// Root widget: picker <-> game, saves in shared_preferences.
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/controller.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:margin_call/ui/screens/game_screen.dart';
import 'package:margin_call/ui/screens/picker_screen.dart';
import 'package:margin_call/ui/screens/save_sheet.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

class MarginCallApp extends StatelessWidget {
  const MarginCallApp({required this.store, super.key});
  final SaveStore store;

  @override
  Widget build(BuildContext context) => MaterialApp(
    // No title: on web it becomes the tab text.
    debugShowCheckedModeBanner: false,
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    home: Home(store: store),
  );
}

class Home extends StatefulWidget {
  const Home({required this.store, super.key});
  final SaveStore store;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final _sim = SimController();
  bool _inGame = false;

  @override
  void dispose() {
    _sim.dispose();
    super.dispose();
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _load(String slot) {
    final data = widget.store.read(slot);
    if (data == null) return _toast('Slot "$slot" is empty');
    try {
      _sim.loadSave(data);
    } on EngineError catch (e) {
      return _toast('Cannot load "$slot": ${e.message}');
    }
    setState(() => _inGame = true);
  }

  Future<void> _openSaves() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SaveSheet(
      store: widget.store,
      onSave: (slot) async {
        await widget.store.write(slot, _sim.save());
        _toast('Saved to "$slot"');
      },
      onLoad: (slot) {
        Navigator.of(sheet).pop();
        _load(slot);
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!_inGame) {
      return PickerScreen(
        saves: widget.store.list(),
        onPick: (id) {
          _sim.loadScenario(id);
          setState(() => _inGame = true);
        },
        onLoad: _load,
      );
    }
    return GameScreen(
      sim: _sim,
      onSaves: _openSaves,
      onExit: () => setState(() => _inGame = false),
    );
  }
}
