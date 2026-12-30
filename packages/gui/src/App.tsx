import { useState } from 'react';
import { useSim } from './useSim';
import { readSave } from './saves';
import { ScenarioPicker } from './components/ScenarioPicker';
import { TopBar } from './components/TopBar';
import { MarketWatch } from './components/MarketWatch';
import { InstrumentPanel } from './components/InstrumentPanel';
import { Portfolio } from './components/Portfolio';
import { NewsFeed } from './components/NewsFeed';
import { MacroPanel } from './components/MacroPanel';
import { CorporatePanel } from './components/CorporatePanel';
import { OptionsChain } from './components/OptionsChain';
import { SaveDialog } from './components/SaveDialog';

type Tab = 'portfolio' | 'corporate' | 'options' | 'macro';
const TABS: { id: Tab; label: string }[] = [
  { id: 'portfolio', label: 'Portfolio' },
  { id: 'corporate', label: 'Corporate' },
  { id: 'options', label: 'Options' },
  { id: 'macro', label: 'Macro' },
];

export function App() {
  const sim = useSim();
  const [inGame, setInGame] = useState(false);
  const [tab, setTab] = useState<Tab>('portfolio');
  const [saving, setSaving] = useState(false);
  const s = sim.snapshot;

  const load = (slot: string) => {
    const data = readSave(slot);
    if (!data) return sim.toast(false, `Empty: "${slot}"`);
    sim.send({ type: 'LOAD', data });
    setInGame(true);
    setSaving(false);
  };
  const select = (instrumentId: string) => sim.send({ type: 'SELECT', instrumentId });

  return (
    <>
      {!inGame || !s ? (
        <ScenarioPicker
          onPick={(scenarioId) => {
            sim.send({ type: 'LOAD_SCENARIO', scenarioId });
            setInGame(true);
          }}
          onLoad={load}
        />
      ) : (
        <div className="game">
          <TopBar
            s={s}
            running={sim.running}
            tps={sim.tps}
            onPlay={() => sim.send({ type: 'PLAY' })}
            onPause={() => sim.send({ type: 'PAUSE' })}
            onStep={(ticks) => sim.send({ type: 'STEP', ticks })}
            onSpeed={(ticksPerSecond) => sim.send({ type: 'SPEED', ticksPerSecond })}
            onSaves={() => setSaving(true)}
            onExit={() => {
              sim.send({ type: 'PAUSE' });
              setInGame(false);
            }}
          />
          <main className="layout">
            <MarketWatch s={s} onSelect={select} />
            <InstrumentPanel key={s.selected ?? ''} s={s} run={sim.run} />
            <div className="side">
              <div className="tabs" role="tablist">
                {TABS.map((t) => (
                  <button key={t.id} role="tab" aria-selected={tab === t.id} onClick={() => setTab(t.id)}>
                    {t.label}
                  </button>
                ))}
              </div>
              {tab === 'portfolio' && <Portfolio s={s} run={sim.run} onSelect={select} />}
              {tab === 'corporate' && <CorporatePanel s={s} run={sim.run} />}
              {tab === 'options' && <OptionsChain s={s} run={sim.run} />}
              {tab === 'macro' && <MacroPanel s={s} />}
              <NewsFeed s={s} />
            </div>
          </main>
          {s.tick >= s.maxTicks && (
            <div className="card ending">
              <div className="list-row is-info">
                🏁 Over: ✓ {s.objectives.filter((o) => o.reached).length}/{s.objectives.length}
              </div>
            </div>
          )}
        </div>
      )}
      {saving && (
        <SaveDialog
          version={sim.savesVersion}
          onSave={(slot) => sim.send({ type: 'SAVE', slot, label: s?.scenarioName })}
          onLoad={load}
          onClose={() => setSaving(false)}
        />
      )}
      <div className="toasts">
        {sim.toasts.map((t) => (
          <div key={t.id} className={`toast ${t.ok ? 'is-success' : 'is-danger'}`}>{t.text}</div>
        ))}
      </div>
    </>
  );
}
