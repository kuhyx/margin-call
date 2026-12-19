import type { Snapshot } from '../snapshot';
import { pct, px, qty, signClass } from '../format';

export function MarketWatch({ s, onSelect }: { s: Snapshot; onSelect(id: string): void }) {
  return (
    <section className="panel watch">
      <h3>Market watch</h3>
      <table className="grid clickable">
        <thead>
          <tr>
            <th>Symbol</th>
            <th className="num">Last</th>
            <th className="num">1d</th>
            <th className="num">Held</th>
          </tr>
        </thead>
        <tbody>
          {s.instruments.map((i) => (
            <tr key={i.id} className={i.id === s.selected ? 'sel' : ''} onClick={() => onSelect(i.id)} title={`${i.name} (${i.kind})`}>
              <td>
                <div>{i.symbol}</div>
                <div className="tiny muted">{i.kind}</div>
              </td>
              <td className="num">{px(i.price)}</td>
              <td className={`num ${signClass(i.change)}`}>{pct(i.change, 1)}</td>
              <td className="num">{i.held ? qty(i.held) : ''}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  );
}
