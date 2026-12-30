import { useEffect, useState } from 'react';
import type { Command } from '@margin-call/engine';
import type { InstrumentRow } from '../snapshot';
import { px } from '../format';

type OType = 'MARKET' | 'LIMIT' | 'STOP_LOSS' | 'ICEBERG';
const TYPES: { id: OType; label: string; tip: string; demo: string }[] = [
  { id: 'MARKET', label: 'Market', tip: 'Now', demo: 'done' },
  { id: 'LIMIT', label: 'Limit', tip: 'Wait', demo: 'later' },
  { id: 'STOP_LOSS', label: 'Stop', tip: 'Trigger', demo: 'timer' },
  { id: 'ICEBERG', label: 'Iceberg', tip: 'Hidden', demo: 'hide' },
];

interface Props {
  inst: InstrumentRow;
  pickedPrice: { price: number; seq: number } | null;
  run(c: Command, label: string): void;
}

export function OrderTicket({ inst, pickedPrice, run }: Props) {
  const [type, setType] = useState<OType>('MARKET');
  const [qtyS, setQty] = useState('100');
  const [priceS, setPrice] = useState(px(inst.price));
  const [showS, setShow] = useState('20');

  useEffect(() => setPrice(px(inst.price)), [inst.id]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (pickedPrice != null) {
      setPrice(String(pickedPrice.price));
      if (type === 'MARKET') setType('LIMIT');
    }
  }, [pickedPrice]); // eslint-disable-line react-hooks/exhaustive-deps

  const q = Number(qtyS);
  const p = Number(priceS);
  const valid = q > 0 && (type === 'MARKET' || Number.isFinite(p)) && (type !== 'ICEBERG' || Number(showS) > 0);

  const submit = (side: 'BUY' | 'SELL') => {
    const base = { instrumentId: inst.id, side, qty: q };
    const order =
      type === 'MARKET'
        ? { ...base, type }
        : type === 'LIMIT'
          ? { ...base, type, price: p }
          : type === 'STOP_LOSS'
            ? { ...base, type, stopPrice: p }
            : { ...base, type, price: p, displaySize: Number(showS) };
    run({ type: 'ORDER', order } as Command, `${side} ${q} ${inst.symbol} ${type}`);
  };

  return (
    <div className="ticket">
      <div className="segmented">
        {TYPES.map((t) => (
          <button key={t.id} aria-pressed={type === t.id} onClick={() => setType(t.id)} data-tip={t.tip} data-demo={t.demo}>
            {t.label}
          </button>
        ))}
      </div>
      <label className="field">
        Quantity
        <input type="number" min={1} value={qtyS} onChange={(e) => setQty(e.target.value)} />
      </label>
      {type !== 'MARKET' && (
        <label className="field">
          {type === 'STOP_LOSS' ? 'Stop' : 'Limit'}
          <input type="number" step="any" value={priceS} onChange={(e) => setPrice(e.target.value)} />
        </label>
      )}
      {type === 'ICEBERG' && (
        <label className="field">
          Visible
          <input type="number" min={1} value={showS} onChange={(e) => setShow(e.target.value)} />
        </label>
      )}
      <div className="row">
        <button className="btn-primary" disabled={!valid} onClick={() => submit('BUY')}>Buy</button>
        <button disabled={!valid} onClick={() => submit('SELL')}>{inst.held <= 0 ? 'Short' : 'Sell'}</button>
      </div>
    </div>
  );
}
