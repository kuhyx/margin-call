import { useState } from 'react';
import type { Command } from '@margin-call/engine';
import type { Snapshot } from '../snapshot';
import { pct, px, qty, signClass } from '../format';
import { PriceChart } from './PriceChart';
import { DepthLadder } from './DepthLadder';
import { OrderTicket } from './OrderTicket';

export function InstrumentPanel({ s, run }: { s: Snapshot; run(c: Command, label: string): void }) {
  const inst = s.instruments.find((i) => i.id === s.selected);
  const [picked, setPicked] = useState<{ price: number; seq: number } | null>(null);
  if (!inst) return <section className="panel">Select an instrument.</section>;
  return (
    <section className="panel instrument">
      <div className="inst-head">
        <h3>
          {inst.symbol} <span className="muted">{inst.name}</span>
        </h3>
        <div className="big">{px(inst.price)}</div>
        <div className={signClass(inst.change)}>{pct(inst.change)} today</div>
        {inst.held !== 0 && <div className="muted">You hold {qty(inst.held)}</div>}
      </div>
      <PriceChart candles={s.candles} />
      <div className="inst-body">
        <div>
          <h4>Order book (L2)</h4>
          <DepthLadder depth={s.depth} onPrice={(price) => setPicked((o) => ({ price, seq: (o?.seq ?? 0) + 1 }))} />
        </div>
        <div>
          <h4>Order ticket</h4>
          <OrderTicket inst={inst} pickedPrice={picked} run={run} />
        </div>
      </div>
    </section>
  );
}
