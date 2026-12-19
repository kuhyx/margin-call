import { useState } from 'react';
import type { Command, Jurisdiction } from '@margin-call/engine';
import type { Snapshot } from '../snapshot';
import { money, pct, px } from '../format';

type Co = Snapshot['companies'][number];
type Run = (c: Command, label: string) => void;

export function CorporatePanel({ s, run }: { s: Snapshot; run: Run }) {
  const [focus, setFocus] = useState<string | null>(null);
  const co = s.companies.find((c) => c.id === focus) ?? null;
  return (
    <section className="panel">
      <h3>Companies</h3>
      <table className="grid clickable">
        <thead>
          <tr><th>Company</th><th className="num">Price</th><th className="num">Your stake</th><th>Status</th></tr>
        </thead>
        <tbody>
          {s.companies.map((c) => (
            <tr key={c.id} className={c.id === focus ? 'sel' : ''} onClick={() => setFocus(c.id)}>
              <td>{c.ticker} <span className="muted">{c.name}</span> {c.controlled && <span className="badge ok">controlled</span>}</td>
              <td className="num">{px(c.price)}</td>
              <td className="num">{c.stake > 0 ? pct(c.stake, 1) : ''}</td>
              <td>{c.status === 'ACTIVE' ? c.kind : <span className="badge crit">{c.status}</span>}</td>
            </tr>
          ))}
        </tbody>
      </table>
      {co && <CompanyActions co={co} s={s} run={run} />}
      <Incorporate run={run} />
    </section>
  );
}

function CompanyActions({ co, s, run }: { co: Co; s: Snapshot; run: Run }) {
  const [tenderPx, setTenderPx] = useState(px(co.price * 1.3));
  const [tenderQty, setTenderQty] = useState(String(Math.round(co.shares * 0.51)));
  const [dps, setDps] = useState(String(co.dps));
  const [debt, setDebt] = useState('1000000');
  const [strip, setStrip] = useState('0.25');
  const [target, setTarget] = useState('');
  const others = s.companies.filter((c) => c.id !== co.id && c.status === 'ACTIVE' && !c.controlled);
  const tgt = target || others[0]?.id || '';
  return (
    <div className="actions">
      <h4>{co.name}</h4>
      <div className="kv">
        <span>Shares out</span><span>{co.shares.toLocaleString()}</span>
        <span>Company cash</span><span>{money(co.cash)}</span>
        <span>Dividend / qtr</span><span>{px(co.dps)}</span>
      </div>
      {!co.controlled && co.status === 'ACTIVE' && (
        <div className="form-row">
          <span>Tender offer</span>
          <input type="number" step="any" value={tenderPx} onChange={(e) => setTenderPx(e.target.value)} title="Price per share" />
          <input type="number" value={tenderQty} onChange={(e) => setTenderQty(e.target.value)} title="Max shares" />
          <button className="btn" onClick={() => run({ type: 'TENDER_OFFER', targetCompanyId: co.id, price: Number(tenderPx), maxShares: Number(tenderQty) }, `Tender for ${co.ticker}`)}>Launch</button>
        </div>
      )}
      {co.controlled && (
        <>
          <div className="form-row">
            <span>Set dividend</span>
            <input type="number" step="any" value={dps} onChange={(e) => setDps(e.target.value)} />
            <button className="btn" onClick={() => run({ type: 'SET_DIVIDEND', companyId: co.id, dps: Number(dps) }, 'Set dividend')}>Set</button>
            <button className="btn" onClick={() => run({ type: 'SET_DIVIDEND', companyId: co.id, dps: Number(dps), special: true }, 'Special dividend')}>Pay special</button>
          </div>
          <div className="form-row">
            <span>Issue debt</span>
            <input type="number" value={debt} onChange={(e) => setDebt(e.target.value)} />
            <button className="btn" onClick={() => run({ type: 'ISSUE_DEBT', companyId: co.id, amount: Number(debt), form: 'BOND', years: 5 }, 'Issue bond')}>5y bond</button>
            <button className="btn" onClick={() => run({ type: 'ISSUE_DEBT', companyId: co.id, amount: Number(debt), form: 'LOAN', years: 3, kind: 'LBO' }, 'LBO loan')}>LBO loan</button>
          </div>
          <div className="form-row">
            <span>Strip assets</span>
            <input type="number" step="0.05" min={0} max={1} value={strip} onChange={(e) => setStrip(e.target.value)} />
            <button className="btn" onClick={() => run({ type: 'STRIP_ASSETS', companyId: co.id, fraction: Number(strip) }, 'Strip assets')}>Sell off</button>
          </div>
          {others.length > 0 && (
            <div className="form-row">
              <span>Leveraged merger</span>
              <select value={tgt} onChange={(e) => setTarget(e.target.value)}>
                {others.map((o) => <option key={o.id} value={o.id}>{o.ticker}</option>)}
              </select>
              <button className="btn" onClick={() => run({ type: 'LEVERAGED_MERGER', shellCompanyId: co.id, targetCompanyId: tgt }, 'Leveraged merger')}>Merge</button>
            </div>
          )}
        </>
      )}
    </div>
  );
}

function Incorporate({ run }: { run: Run }) {
  const [name, setName] = useState('Raider Holdings');
  const [ticker, setTicker] = useState('RAID');
  const [jur, setJur] = useState<Jurisdiction>('HOLDING_HAVEN');
  const [cap, setCap] = useState('250000');
  return (
    <div className="actions">
      <h4>Incorporate a company</h4>
      <div className="form-row">
        <input value={name} onChange={(e) => setName(e.target.value)} placeholder="Name" />
        <input value={ticker} onChange={(e) => setTicker(e.target.value.toUpperCase())} placeholder="Ticker" style={{ width: 80 }} />
      </div>
      <div className="form-row">
        <select value={jur} onChange={(e) => setJur(e.target.value as Jurisdiction)}>
          <option value="ONSHORE_HIGH_TAX">Onshore (high tax)</option>
          <option value="HOLDING_HAVEN">Holding haven</option>
          <option value="OFFSHORE_HAVEN">Offshore haven</option>
        </select>
        <input type="number" value={cap} onChange={(e) => setCap(e.target.value)} title="Initial capital" />
        <button className="btn" onClick={() => run({ type: 'INCORPORATE', name, ticker, jurisdiction: jur, kind: 'HOLDING', initialCapital: Number(cap) }, `Incorporate ${ticker}`)}>Incorporate</button>
      </div>
    </div>
  );
}
