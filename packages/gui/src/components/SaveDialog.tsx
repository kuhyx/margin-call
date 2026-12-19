import { useState } from 'react';
import { listSaves, removeSave } from '../saves';

interface Props {
  version: number;
  onSave(slot: string): void;
  onLoad(slot: string): void;
  onClose(): void;
}

export function SaveDialog({ version, onSave, onLoad, onClose }: Props) {
  const [slot, setSlot] = useState('slot-1');
  const [, bump] = useState(0);
  const saves = listSaves();
  void version;
  return (
    <div className="modal-back" onClick={onClose}>
      <div className="modal panel" onClick={(e) => e.stopPropagation()}>
        <div className="row between">
          <h3>Save / Load</h3>
          <button className="btn ghost" onClick={onClose}>✕</button>
        </div>
        <div className="row">
          <input value={slot} onChange={(e) => setSlot(e.target.value)} placeholder="Slot name" />
          <button className="btn primary" disabled={!slot.trim()} onClick={() => onSave(slot.trim())}>Save here</button>
        </div>
        {saves.length === 0 && <p className="muted">No saves yet.</p>}
        <ul className="saves">
          {saves.map((s) => (
            <li key={s.slot} className="row between">
              <span>
                <strong>{s.slot}</strong> <span className="tiny muted">{s.savedAt.replace('T', ' ').slice(0, 19)} · {(s.size / 1024).toFixed(0)} KB</span>
              </span>
              <span className="row">
                <button className="btn" onClick={() => onLoad(s.slot)}>Load</button>
                <button className="btn" onClick={() => setSlot(s.slot)}>Overwrite…</button>
                <button className="btn ghost" onClick={() => { removeSave(s.slot); bump((x) => x + 1); }}>Delete</button>
              </span>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}
