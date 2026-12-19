/// All built-in historical crisis presets.
library;

import 'package:margin_call/engine/scenarios/presets/black_wednesday_1992.dart';
import 'package:margin_call/engine/scenarios/presets/crash_1929.dart';
import 'package:margin_call/engine/scenarios/presets/gamma_squeeze_2021.dart';
import 'package:margin_call/engine/scenarios/presets/negative_oil_2020.dart';
import 'package:margin_call/engine/scenarios/presets/subprime_2008.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

final List<ScenarioDef> scenarios = [
  crash1929,
  blackWednesday1992,
  subprime2008,
  negativeOil2020,
  gammaSqueeze2021,
];

ScenarioDef? getScenario(String id) {
  for (final s in scenarios) {
    if (s.id == id) return s;
  }
  return null;
}
