// coverage:ignore-file
import 'package:margin_call/ui/app.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MarginCallApp(store: await SaveStore.open()));
}
