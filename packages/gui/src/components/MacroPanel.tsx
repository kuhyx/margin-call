import type { Snapshot } from '../snapshot';
import { pct, signClass } from '../format';

export function MacroPanel({ s }: { s: Snapshot }) {
  const counters = Object.entries(s.counters).filter(([, v]) => v > 0);
  return (
    <section className="panel">
      <h3>Macro &amp; central banks</h3>
      <table className="grid">
        <thead>
          <tr><th>Economy</th><th className="num">Base rate</th><th className="num">Inflation</th><th className="num">Output gap</th></tr>
        </thead>
        <tbody>
          {s.economies.map((e) => (
            <tr key={e.id}>
              <td>{e.name} <span className="muted">{e.currency}</span></td>
              <td className="num">{pct(e.baseRate)}</td>
              <td className="num">{pct(e.inflation)}</td>
              <td className={`num ${signClass(e.outputGap)}`}>{pct(e.outputGap)}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="tiny muted">Base rate follows the Taylor rule: r = r* + π + 0.5(π − π*) + 0.5·gap.</p>
      {counters.length > 0 && (
        <>
          <h4>Crisis counters</h4>
          <div className="chips">
            {counters.map(([k, v]) => <span key={k} className="chip">{k}: {v}</span>)}
          </div>
        </>
      )}
    </section>
  );
}
