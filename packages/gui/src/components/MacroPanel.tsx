import type { Snapshot } from '../snapshot';
import { pct, signClass } from '../format';

export function MacroPanel({ s }: { s: Snapshot }) {
  const counters = Object.entries(s.counters).filter(([, v]) => v > 0);
  return (
    <section className="card">
      <h3>Macro</h3>
      <table className="grid">
        <thead>
          <tr><th>Economy</th><th className="num">Rate</th><th className="num">Inflation</th><th className="num">Output</th></tr>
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
      <p className="tiny muted">Taylor: r = r* + π + 0.5(π − π*) + 0.5·y</p>
      {counters.length > 0 && (
        <>
          <h4>Counters</h4>
          <div className="pills">
            {counters.map(([k, v]) => <span key={k} className="pill">{k}: {v}</span>)}
          </div>
        </>
      )}
    </section>
  );
}
