/**
 * @margin-call/engine public API.
 *
 * The GUI (Step 2) talks to the engine only through this barrel:
 *  - build a world from a scenario (`SCENARIOS`, `getScenario`, or the builder helpers),
 *  - advance it with `step` / `run`,
 *  - mutate it with player `dispatch(Command)`,
 *  - read prices, depth, greeks and valuations through the query helpers,
 *  - persist with `SaveManager`.
 */
export * from './core/types';
export * from './core/clock';
export * from './core/rng';
export * from './core/math';
export * from './core/world';

export * from './sim/engine';
export * from './sim/commands';
export * from './save/saveManager';

export * from './scenarios/schema';
export * from './scenarios/registry';
export * from './scenarios/builder';

export * from './market/orderbook';
export * from './market/exchange';
export * from './market/pricing';
export * from './market/risk';

export * from './macro/centralBank';
export * from './macro/fx';

export * from './instruments/blackScholes';
export * from './instruments/optionsMath';
export * from './instruments/commodityMath';
export * from './instruments/cds';
export * from './instruments/swaps';
export * from './instruments/credit';
export * from './instruments/realEstate';
export * from './instruments/etf';

export * from './corporate/actions';
export * from './corporate/ownership';
export * from './corporate/tax';
export * from './corporate/ratings';
export * from './corporate/accounting';
export * from './corporate/bankruptcy';

export * from './accounts/valuation';
export * from './accounts/margin';
