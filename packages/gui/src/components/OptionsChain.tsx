import { useState } from 'react';
import type { Command } from '@margin-call/engine';
import type { Snapshot } from '../snapshot';
import { pct, px, qty } from '../format';

export function OptionsChain({ s, run }: { s: Snapshot; run(c: Command, label: string): void }) {
  const [n, setN] = useState('10');
  if (s.optionables.length === 0) return <section className="card"><h3>Options chain</h3><p className="muted">No options dealer in this scenario.</p></section>;
  const contracts = Number(n);
  const trade = (o: Snapshot['options'][number], side: 'BUY' | 'SELL') =>
    run(
      { type: 'TRADE_OPTION', underlyingId: o.underlyingId, optionType: o.type as 'CALL' | 'PUT', strike: o.strike, expiryTick: o.expiryTick, side, contracts },
      `${side} ${contracts} ${o.type} ${o.strike}`,
    );
  const rows = [...s.options].sort((a, b) => a.expiryTick - b.expiryTick || a.strike - b.strike || a.type.localeCompare(b.type));
  return (
    <section className="card">
      <div className="row between">
        <h3>Options chain</h3>
        <label className="row">Contracts <input type="number" min={1} value={n} onChange={(e) => setN(e.target.value)} style={{ width: 70 }} /></label>
      </div>
      <NewSeries s={s} contracts={contracts} run={run} />
      {rows.length === 0 ? <p className="muted">No series open yet. Open one above.</p> : <table className="grid">
        <thead>
          <tr><th>Series</th><th className="num">Bid</th><th className="num">Ask</th><th className="num">IV</th><th className="num">Δ</th><th className="num">Held</th><th /></tr>
        </thead>
        <tbody>
          {rows.map((o) => (
            <tr key={o.id}>
              <td>{o.underlyingId.replace(/^\w+:/, '')} {o.type} {o.strike} <span className="tiny muted">exp {Math.max(0, Math.ceil((o.expiryTick - s.tick) / 8))}d</span></td>
              <td className="num">{px(o.bid)}</td>
              <td className="num">{px(o.ask)}</td>
              <td className="num">{pct(o.iv, 0)}</td>
              <td className="num">{o.delta.toFixed(2)}</td>
              <td className="num">{o.held ? qty(o.held) : ''}</td>
              <td><div className="row">
                <button className="btn-primary btn-small" disabled={!(contracts > 0)} onClick={() => trade(o, 'BUY')}>Buy</button>
                <button className="btn-small" disabled={!(contracts > 0)} onClick={() => trade(o, 'SELL')}>Write</button>
              </div></td>
            </tr>
          ))}
        </tbody>
      </table>}
    </section>
  );
}

function NewSeries({ s, contracts, run }: { s: Snapshot; contracts: number; run(c: Command, label: string): void }) {
  const [und, setUnd] = useState('');
  const [type, setType] = useState<'CALL' | 'PUT'>('CALL');
  const [money, setMoney] = useState('1.1');
  const [days, setDays] = useState('5');
  const u = s.optionables.find((o) => o.id === und) ?? s.optionables[0]!;
  const strike = Math.max(1, Math.round(u.price * Number(money)));
  const expiryTick = s.tick + Math.max(1, Math.round(Number(days))) * 8;
  const go = (side: 'BUY' | 'SELL') =>
    run({ type: 'TRADE_OPTION', underlyingId: u.id, optionType: type, strike, expiryTick, side, contracts }, `${side} ${contracts} ${u.symbol} ${type} ${strike}`);
  return (
    <div className="form-row">
      <select value={u.id} onChange={(e) => setUnd(e.target.value)}>
        {s.optionables.map((o) => <option key={o.id} value={o.id}>{o.symbol}</option>)}
      </select>
      <select value={type} onChange={(e) => setType(e.target.value as 'CALL' | 'PUT')}>
        <option value="CALL">Call</option>
        <option value="PUT">Put</option>
      </select>
      <label className="row">× spot <input type="number" step="0.05" value={money} onChange={(e) => setMoney(e.target.value)} style={{ width: 88 }} /></label>
      <label className="row">days <input type="number" min={1} value={days} onChange={(e) => setDays(e.target.value)} style={{ width: 80 }} /></label>
      <span className="muted">K={strike}</span>
      <button className="btn-primary btn-small" disabled={!(contracts > 0)} onClick={() => go('BUY')}>Buy</button>
      <button className="btn-small" disabled={!(contracts > 0)} onClick={() => go('SELL')}>Write</button>
    </div>
  );
}
