import type { Snapshot } from '../snapshot';
import { px } from '../format';

const W = 640;
const H = 220;
const PAD = 36;

/** SVG high/low bars with a close line, drawn from the tape candles. */
export function PriceChart({ candles }: { candles: Snapshot['candles'] }) {
  if (candles.length < 2) return <div className="chart empty muted">Waiting for trades…</div>;
  const lo = Math.min(...candles.map((c) => c.low));
  const hi = Math.max(...candles.map((c) => c.high));
  const span = hi - lo || Math.abs(hi) * 0.01 || 1;
  const x = (i: number) => PAD + (i / (candles.length - 1)) * (W - PAD - 8);
  const y = (v: number) => 8 + (1 - (v - lo) / span) * (H - 24);
  const line = candles.map((c, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(c.close).toFixed(1)}`).join('');
  const first = candles[0]!.close;
  const last = candles[candles.length - 1]!.close;
  const ticks = [lo, lo + span / 2, hi];
  return (
    <svg className="chart" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" role="img" aria-label="Price chart">
      {ticks.map((t) => (
        <g key={t}>
          <line x1={PAD} x2={W} y1={y(t)} y2={y(t)} className="gridline" />
          <text x={2} y={y(t) + 4} className="axis">{px(t)}</text>
        </g>
      ))}
      {candles.map((c, i) => (
        <line key={c.tick} x1={x(i)} x2={x(i)} y1={y(c.high)} y2={y(c.low)} className="wick" />
      ))}
      <path d={line} className={last >= first ? 'pline up' : 'pline down'} />
    </svg>
  );
}
