import type { Snapshot } from '../snapshot';
import { px, qty } from '../format';

export function DepthLadder({ depth, onPrice }: { depth: Snapshot['depth']; onPrice(p: number): void }) {
  if (!depth) return <div className="muted">No order book.</div>;
  const asks = [...depth.asks].reverse();
  const max = Math.max(1, ...depth.asks.map((l) => l.qty), ...depth.bids.map((l) => l.qty));
  const row = (side: 'ask' | 'bid', l: { price: number; qty: number; orders: number }) => (
    <tr key={`${side}${l.price}`} className={`tap ${side}`} onClick={() => onPrice(l.price)} title="Click to use this price">
      <td className="num">{side === 'bid' ? qty(l.qty) : ''}</td>
      <td className="num price">
        <div className="depth-fill" style={{ width: `${(l.qty / max) * 100}%` }} />
        {px(l.price)}
      </td>
      <td className="num">{side === 'ask' ? qty(l.qty) : ''}</td>
    </tr>
  );
  return (
    <table className="grid ladder">
      <thead>
        <tr>
          <th className="num">Bid size</th>
          <th className="num">Price</th>
          <th className="num">Ask size</th>
        </tr>
      </thead>
      <tbody>
        {asks.map((l) => row('ask', l))}
        <tr className="spread">
          <td colSpan={3}>
            {depth.spread != null ? `Spread ${px(depth.spread)}` : 'One-sided book'} · Last {depth.last != null ? px(depth.last) : '—'}
          </td>
        </tr>
        {depth.bids.map((l) => row('bid', l))}
      </tbody>
    </table>
  );
}
