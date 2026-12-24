import { SCENARIOS } from '@margin-call/engine';
import { listSaves } from '../saves';

interface Props {
  onPick(id: string, seed?: number): void;
  onLoad(slot: string): void;
}

export function ScenarioPicker({ onPick, onLoad }: Props) {
  const saves = listSaves();
  return (
    <div className="picker">
      <header className="picker-head">
        <h1>Margin Call</h1>
        <p>Pick a crisis. Trade through it, or cause it.</p>
      </header>
      <div className="cards">
        {SCENARIOS.map((s) => (
          <button key={s.id} className="card scenario" onClick={() => onPick(s.id)}>
            <div className="scenario-year">{s.year}</div>
            <h2>{s.name}</h2>
            <p>{s.description}</p>
            <ul>
              {s.objectives.map((o) => (
                <li key={o.id}>{o.description}</li>
              ))}
            </ul>
            <div className="scenario-foot">{Math.round(s.durationTicks / 8)} trading days · Play</div>
          </button>
        ))}
      </div>
      {saves.length > 0 && (
        <section className="card saves-start">
          <h3>Continue a saved game</h3>
          {saves.map((s) => (
            <button key={s.slot} className="btn-small" onClick={() => onLoad(s.slot)}>
              {s.slot} <span className="muted">{s.savedAt.replace('T', ' ').slice(0, 16)}</span>
            </button>
          ))}
        </section>
      )}
    </div>
  );
}
