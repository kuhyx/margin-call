import type { Snapshot } from '../snapshot';

export function NewsFeed({ s }: { s: Snapshot }) {
  return (
    <section className="panel news">
      <h3>News wire</h3>
      {s.events.length === 0 && <p className="muted">Quiet so far.</p>}
      <ul>
        {s.events.map((e) => (
          <li key={e.seq} className={`sev-${e.severity}`}>
            <span className="tiny muted">{e.date} · {e.type}</span>
            <div>{e.headline}</div>
          </li>
        ))}
      </ul>
    </section>
  );
}
