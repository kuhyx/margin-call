/// margin_call engine public API (port of `@margin-call/engine`).
///
/// The GUI talks to the engine only through this barrel:
///  - build a world from a scenario (`scenarios`, `getScenario`, or the
///    builder helpers),
///  - advance it with `step` / `run`,
///  - mutate it with player `dispatch(Command)`,
///  - read prices, depth, greeks and valuations through the query helpers,
///  - persist with `SaveManager`.
library;

export 'package:margin_call/engine/accounts/margin.dart';
export 'package:margin_call/engine/accounts/valuation.dart';
export 'package:margin_call/engine/core/clock.dart';
export 'package:margin_call/engine/core/math.dart';
export 'package:margin_call/engine/core/rng.dart';
export 'package:margin_call/engine/core/types.dart';
export 'package:margin_call/engine/core/world.dart';
export 'package:margin_call/engine/corporate/accounting.dart';
export 'package:margin_call/engine/corporate/actions.dart';
export 'package:margin_call/engine/corporate/bankruptcy.dart';
export 'package:margin_call/engine/corporate/ownership.dart';
export 'package:margin_call/engine/corporate/ratings.dart';
export 'package:margin_call/engine/corporate/tax.dart';
export 'package:margin_call/engine/instruments/black_scholes.dart';
export 'package:margin_call/engine/instruments/cds.dart';
export 'package:margin_call/engine/instruments/commodity_math.dart';
export 'package:margin_call/engine/instruments/credit.dart';
export 'package:margin_call/engine/instruments/etf.dart';
export 'package:margin_call/engine/instruments/options_math.dart';
export 'package:margin_call/engine/instruments/real_estate.dart';
export 'package:margin_call/engine/instruments/swaps.dart';
export 'package:margin_call/engine/macro/central_bank.dart';
export 'package:margin_call/engine/macro/fx.dart';
export 'package:margin_call/engine/market/exchange.dart';
export 'package:margin_call/engine/market/orderbook.dart';
export 'package:margin_call/engine/market/pricing.dart';
export 'package:margin_call/engine/market/risk.dart';
export 'package:margin_call/engine/save/save_manager.dart';
export 'package:margin_call/engine/scenarios/builder.dart';
export 'package:margin_call/engine/scenarios/registry.dart';
export 'package:margin_call/engine/scenarios/schema.dart';
export 'package:margin_call/engine/sim/commands.dart';
export 'package:margin_call/engine/sim/engine.dart';
