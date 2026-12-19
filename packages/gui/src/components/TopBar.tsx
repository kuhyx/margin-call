import type { Snapshot } from '../snapshot';
import { money, pct, signClass } from '../format';

interface Props {
  s: Snapshot;
  running: boolean;
  tps: number;
  onPlay(): void;
  onPause(): void;
  onStep(n: number): void;
  onSpeed(tps: number): void;
  onSaves(): void;
  onExit(): void;
}

const SPEEDS = [
  { label: '1×', tps: 2 },
  { label: '2×', tps: 8 },
  { label: '4×', tps: 24 },
  { label: '8×', tps: 80 },
];

export function TopBar({ s, running, tps, onPlay, onPause, onStep, onSpeed, onSaves, onExit }: Props) {
  const p = s.player;
  const progress = s.tick / Math.max(1, s.maxTicks);
  const done = s.tick >= s.maxTicks;
  return (
    <div className="topbar">
      <div className="brand" title={s.scenarioName}>
        <strong>Margin Call</strong>
        <span className="muted">{s.scenarioName}</span>
      </div>
      <div className="clock">
        <div className="date">{s.date}</div>
        <div className="progress" title={`Tick ${s.tick} of ${s.maxTicks}`}>
          <div style={{ width: `${progress * 100}%` }} />
        </div>
      </div>
      <div className="controls">
        {running ? (
          <button className="btn primary" onClick={onPause} title="Pause">❚❚ Pause</button>
        ) : (
          <button className="btn primary" onClick={onPlay} disabled={done} title="Play">▶ Play</button>
        )}
        <button className="btn" onClick={() => onStep(1)} disabled={running || done} title="Advance one hour">+1h</button>
        <button className="btn" onClick={() => onStep(8)} disabled={running || done} title="Advance one day">+1d</button>
        <div className="seg">
          {SPEEDS.map((sp) => (
            <button key={sp.tps} className={tps === sp.tps ? 'on' : ''} onClick={() => onSpeed(sp.tps)}>
              {sp.label}
            </button>
          ))}
        </div>
      </div>
      <div className="stats">
        <Stat label="Cash" value={money(p.cash)} cls={signClass(p.cash)} />
        <Stat label="Net worth" value={money(p.equity)} cls={signClass(p.equity)} />
        <Stat label="Margin" value={p.totalAssets > 0 ? pct(p.marginRatio, 1) : '—'} cls={p.marginRatio < 0.3 && p.totalDebt > 0 ? 'down' : ''} />
        {p.status !== 'ACTIVE' && <span className="badge crit">{p.status}</span>}
      </div>
      <div className="objectives">
        {s.objectives.map((o) => (
          <span key={o.id} className={`obj ${o.reached ? 'hit' : ''}`} title={o.description}>
            {o.reached ? '✔' : '○'} {o.description}
          </span>
        ))}
      </div>
      <div className="controls">
        <button className="btn" onClick={onSaves}>Save / Load</button>
        <button className="btn ghost" onClick={onExit}>Menu</button>
      </div>
    </div>
  );
}

function Stat({ label, value, cls }: { label: string; value: string; cls?: string }) {
  return (
    <div className="stat">
      <span className="muted">{label}</span>
      <span className={cls}>{value}</span>
    </div>
  );
}
