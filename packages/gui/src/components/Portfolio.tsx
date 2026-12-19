import { useState } from 'react';
import type { Command } from '@margin-call/engine';
import type { Snapshot } from '../snapshot';
import { money, pct, px, qty, signClass } from '../format';

export function Portfolio({ s, run, onSelect }: { s: Snapshot; run(c: Command, label: string): void; onSelect(id: string): void }) {
  const p = s.player;
  const [lender, setLender] = useState('');
  const [amount, setAmount] = useState('100000');
  const lenderId = lender || s.lenders[0]?.accountId || '';
  return (
    <section className="panel">
      <h3>Portfolio</h3>
      <div className="kv">
        <span>Total assets</span><span>{money(p.totalAssets)}</span>
        <span>Total debt</span><span>{money(p.totalDebt)}</span>
        <span>Equity</span><span className={signClass(p.equity)}>{money(p.equity)}</span>
        <span>Margin ratio</span><span>{p.totalAssets > 0 ? pct(p.marginRatio, 1) : '—'}</span>
      </div>
      {s.positions.length === 0 ? (
        <p className="muted">No positions yet. Pick a market and place an order.</p>
      ) : (
        <table className="grid clickable">
          <thead>
            <tr><th>Symbol</th><th className="num">Qty</th><th className="num">Avg</th><th className="num">Last</th><th className="num">P&amp;L</th><th /></tr>
          </thead>
          <tbody>
            {s.positions.map((pos) => (
              <tr key={pos.id} onClick={() => onSelect(pos.id)}>
                <td>{pos.symbol}</td>
                <td className={`num ${signClass(pos.qty)}`}>{qty(pos.qty)}</td>
                <td className="num">{px(pos.avgCost)}</td>
                <td className="num">{px(pos.price)}</td>
                <td className={`num ${signClass(pos.pnl)}`}>{money(pos.pnl)}</td>
                <td>
                  <button
                    className="btn tiny"
                    onClick={(e) => {
                      e.stopPropagation();
                      run({ type: 'ORDER', order: { type: 'MARKET', instrumentId: pos.id, side: pos.qty > 0 ? 'SELL' : 'BUY', qty: Math.abs(pos.qty) } }, `Close ${pos.symbol}`);
                    }}
                  >
                    Close
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      <h4>Credit</h4>
      {s.loans.map((l) => (
        <div key={l.id} className="row between">
          <span>{l.id} · {money(l.principal)} @ {pct(l.rate)}</span>
          <button className="btn tiny" onClick={() => run({ type: 'REPAY_LOAN', loanId: l.id }, `Repay ${l.id}`)}>Repay</button>
        </div>
      ))}
      {s.lenders.length > 0 ? (
        <div className="row">
          <select value={lenderId} onChange={(e) => setLender(e.target.value)}>
            {s.lenders.map((b) => <option key={b.accountId} value={b.accountId}>{b.name}</option>)}
          </select>
          <input type="number" min={1} value={amount} onChange={(e) => setAmount(e.target.value)} />
          <button className="btn" disabled={!(Number(amount) > 0)} onClick={() => run({ type: 'BORROW', lenderAccountId: lenderId, principal: Number(amount) }, 'Borrow')}>Borrow</button>
        </div>
      ) : (
        <p className="tiny muted">No bank lends in this scenario.</p>
      )}
    </section>
  );
}
