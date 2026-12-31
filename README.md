# Margin Call lets you wage war on Wall Street

**kuhy retired this app on 31 December 2026.**
This repo is read-only now, and the code stays as it was.

You play one shark in a world of banks, funds, and states.
The game blends two old games: `Wall Street Raider` and `Capitalism Lab`.
Trades on a real LOB set each price.
Luck moves no price; a trade sets each one.
You and the AI bots send each order to the LOB.

Step 1 built the engine and five crisis scenarios.
Step 2 built the GUI, so you play it with the mouse.

## These tools build the game

| Part | Tool | Why |
| --- | --- | --- |
| Engine | TypeScript, strict, with no deps at run time | The engine and the GUI share one tongue |
| Engine host | A web worker in the browser | The game needs no server |
| State | `WorldState`, plain `JSON` with no class or map | A save is just the `JSON` text |
| Dice | A seeded roll kept in the world | The same seed and the same moves give the same world |
| Proof | A hash of the saved world | Two runs match when the hash is the same |
| Tests | Vitest | Fast, and it reads TypeScript as is |
| Scripts | `tsx` | It runs a scenario with no screen |
| GUI | React and Vite in `packages/gui` | Charts, book depth, option chains, firm sheets, and trees of who owns what |

The GUI needs no shell at all.

## These steps run it

| Command | What it does |
| --- | --- |
| `./run.sh` | It serves the game and opens it in the browser in under a second; it fetches the tools only on the first run or when a package file changes (`REINSTALL=1` forces it) |
| `npm install` | It fetches the tools |
| `npm run dev` | It serves the game at `localhost:5173` |
| `npm run build` | It checks the types and builds the game in `packages/gui/dist` |
| `npm test` | It tests the math, the LOB, a raid, 5 crises, a load, and the GUI |
| `npm run typecheck` | It checks the types of the engine and the GUI |
| `npm run sim -- crash-1929` | It runs the 1929 crash and prints each goal |
| `npm run sim -- gamma-squeeze-2021 400 42` | It runs the 2021 squeeze for 400 ticks with seed 42 |
| `cd app && flutter run` | It runs the phone app (Flutter) on a device or an emulator |
| `cd app && flutter build apk` | It builds the Android app in `app/build/app/outputs/flutter-apk/` |
| `cd app && flutter test --coverage` | It tests the Dart engine (bit-exact against the TS traces) and the phone screens; `python3 tool/coverage_report.py` lists any line not run (it is at 100%) |

## The GUI plays the game

You run `npm run dev`, then you load `localhost:5173` in the browser.

1. You pick a crisis card on the first screen.
2. You press Play to start the clock.
3. You pick a speed from the four speed tabs.
4. You click a stock in the market list, and its chart and book load.
5. You click a price in the book, and it goes to the order form.
6. You pick the kind of order: market, limit, stop, or iceberg.
7. You press Buy, or you press Sell to sell or short.

The top bar shows the date, your cash, your worth, and your margin.
It lights each crisis goal once the world hits it.
The side tabs hold four more views:

| Tab | What you do there |
| --- | --- |
| Portfolio | You see each stake, close it, and take or pay back a loan |
| Corporate | You found a firm, bid for a firm, set its pay out, or merge |
| Options | You buy or sell calls and puts from the dealer |
| Macro | You watch the base rate, the price trend, and the slack of each land |

The news wire lists each shock and each fall in grade.
The Save and Load box keeps games in the store of the browser.

A web worker runs the engine, and the screen stays smooth at top speed.
The worker sends a small view of the world ten times a second.
The screen sends each move back as a plain command.

## The engine runs the world

### The engine keeps time in ticks

| Ticks | Time |
| --- | --- |
| 1 | One hour |
| 8 | One day |
| 60 | One term (a quarter of a year) |
| 240 | One year |

The `step(w)` call moves the world one tick.
Each tick runs these steps in this fixed list:

1. The script fires its shocks for this tick.
2. Once a day, the macro model moves the rates and the home costs.
3. The engine books the cost of loans, short fees, bonds, `CDS`, and tanks.
4. Each bot acts, and the seed picks the turn of each bot.
5. The engine checks the margin of each account.
6. The engine pays out each option and future that hits its end tick.
7. At the end of each term of 60 ticks, firms close their books.

### The LOB fills orders

The LOB fills the best price first.
At one price, it fills the first order first.

| Order | What it does |
| --- | --- |
| `LIMIT` | It waits in the book at your price |
| `MARKET` | It takes the best price at once |
| `STOP_LOSS` | It turns to a sell when the price drops to your stop |
| `ICEBERG` | It shows one slice; each new slice goes to the back of the line |
| `CANCEL` | It pulls your order from the book |

The LOB also fills in parts and stops self trades.
It shows `L2` depth.

### The rates drive the margin

The Taylor rule sets the base rate.

```text
r_base = r_neutral + inflation + 0.5 * (inflation - target) + 0.5 * output_gap
```

The base rate feeds bank loans, home loans, and bond yields.
It sets the cost of margin and of short fees too.
A state that guards a peg can set the rate by hand.
A long spell of high rates cuts the `GDP`.
It makes home loans fail too.

The engine checks each margin account on each tick.

```text
margin_ratio = (assets - debt) / assets
```

A breach sends forced `MARKET` sells to the LOB.

### The game has nine kinds of deal

| Kind | What the engine models |
| --- | --- |
| Stock | Votes, cash paid out, `preferred` stock, and stock that bonds turn to |
| Bonds | State and firm bonds, `AAA` to `D`, yield, loan terms, who gets paid first |
| CDS | It pays par less what the bond brings back; you may skip the bond |
| Swaps | Fixed for float, and one cash for a cash from a new land |
| Options | Black and Scholes price and `greeks`; a dealer bot hedges each tick |
| Futures | Each tank has a cap; the tank fee grows as it fills |
| Cash of each land | Spot and forward, in `FREE_FLOATING`, `PEGGED`, or `CURRENCY_BOARD` |
| Homes | Home prices, pools of home loans, and MBS slices |
| ETF | A fund in the LOB; a bot buys and sells to close the gap |

This curve sets the tank fee.
The `u` shows the share of the tank in use.

```text
storage_cost = C0 + k / (1 - u)^2
```

At the end tick, each long with no tank space pays a large fine.
So, near the end tick, the longs sell at a price less than `0`.
The dealer holds `-net_option_delta` shares.
That hedge can drive a gamma squeeze.

### Firms can raid firms

You can found a shell or a holding firm.
You pick one of three tax lands for each firm.

| Land | Tax rule |
| --- | --- |
| `ONSHORE_HIGH_TAX` | It takes 25% of profit and 20% of gains |
| `HOLDING_HAVEN` | It takes 10% of profit; stakes of 10% or more pay no tax on gains |
| `OFFSHORE_HAVEN` | It takes no tax, but cash sent in from onshore pays a 25% toll |

Firms keep joint books and pay tax.
They pay cash to the ones who hold their stock.
A raid can use these moves:

1. A shell takes an `LBO` loan.
2. The shell makes a tender bid for the stock of the prey.
3. The shell sells off parts of the prey.
4. The shell and the prey merge, so the prey now owes the shell's debt.

### The AI bots share the LOB with you

| Bot | What it does |
| --- | --- |
| `MarketMaker` | It quotes both sides and leans its quotes to shed stock |
| `MarketMaker`, ETF arb | It keeps each ETF in line with its basket |
| `OptionsDeltaHedger` | It buys or sells the stock to stay flat on its options |
| `FundamentalValueFund` | It buys cheap and sells dear from its own view of worth |
| `FundamentalValueFund`, CDS | It can buy `CDS` on a firm it fears will fail |
| `MomentumChaser` | It chases the trend, and it can buy calls |
| `CommercialCommodityHedger` | It makes, stores, or burns oil, and it hedges with futures |
| `CommercialBankAI` | It calls in loans and dumps stock when it lacks cash |
| `CentralBankDesk` | It spends its cash to guard the peg |

## The game ships five real crises

| Id | What goes wrong | Goal counts |
| --- | --- | --- |
| `crash-1929` | Bulls buy on 10 to 1 loans; the loans get called; the bank runs | `marginCalls`, `forcedLiquidations`, `bankRuns` |
| `black-wednesday-1992` | Funds short the pound; the rate hike hurts home loans; the peg snaps | `pegSnaps`, `mortgageDefaults` |
| `subprime-2008` | Home loans fail; MBS bonds get cut; a bank fails; a CDS pays | `mortgageDefaults`, `ratingDowngrades`, `bankruptcies` |
| `negative-oil-2020` | Tanks fill up, and the longs dump oil at a price below zero | `negativePriceTrades` |
| `gamma-squeeze-2021` | Crowds buy calls; the dealer's hedge buys drive the shorts to margin calls | `hedgeSharesBought`, `marginCalls` |

The tests check that each crisis hits each goal count.
They also save and load a world in the mid part of a run.
The last hash must match the hash of a plain run.

## The repo has this shape

```
packages/
  engine/                 @margin-call/engine (Step 1)
    src/
      index.ts            the API that the GUI calls
      core/               types, clock, seeded dice, math, world helpers
      market/             book, exchange, prices, risk, tape
      macro/              central bank and FX
      instruments/        Black-Scholes, options, credit, CDS, swaps, oil, homes, ETF
      accounts/           worth and margin checks
      corporate/          raids, who owns what, books, tax, grades, bankruptcy
      agents/             the AI bots
      sim/                tick loop, player moves, scripted shocks
      save/               saves with a version and a checksum
      scenarios/          schema, builder, list, presets
    scripts/run-scenario.ts
    test/                 the Vitest tests
  gui/                    @margin-call/gui (Step 2)
    src/
      main.tsx, App.tsx   the app shell and its tabs
      components/         each panel on the screen
      worker/             the web worker that hosts the engine
      simController.ts    the play loop that the worker runs
      snapshot.ts         the small view of the world for the screen
      protocol.ts         the notes that pass from screen to worker
      saves.ts            save slots in the browser store
    test/                 the Vitest tests
app/                      the phone app (Flutter): the same game in Dart
  lib/engine/             a line-by-line port of packages/engine/src
  lib/ui/                 the phone screens: picker, game, five tabs, saves
  test/                   engine, trace and widget tests (100% line coverage)
```

## The GUI calls the engine like this

```ts
import { getScenario, run, dispatch, SaveManager, l2Depth } from '@margin-call/engine';

const w = getScenario('crash-1929')!.build(/* seed */);
dispatch(w, { type: 'ORDER', order: { type: 'LIMIT', instrumentId: 'EQ:RCA', side: 'BUY', qty: 100, price: 150 } });
run(w, 8); // it runs one day of trades
const depth = l2Depth(w.books['EQ:RCA']!);
new SaveManager().save(w, 'slot1');
```

The browser build can't use the disk.
Node code gets `FileStorage` from `@margin-call/engine/node`.
