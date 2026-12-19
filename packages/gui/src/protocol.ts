/**
 * Messages between the UI thread and the simulation worker.
 * The worker cannot reach localStorage, so it only serializes saves; the UI stores them.
 */
import type { Command } from '@margin-call/engine';
import type { Snapshot } from './snapshot';

export type ToWorker =
  | { type: 'LOAD_SCENARIO'; scenarioId: string; seed?: number }
  | { type: 'PLAY' }
  | { type: 'PAUSE' }
  | { type: 'SPEED'; ticksPerSecond: number }
  | { type: 'STEP'; ticks: number }
  | { type: 'SELECT'; instrumentId: string }
  | { type: 'DISPATCH'; command: Command; requestId: number }
  | { type: 'SAVE'; slot: string; label?: string }
  | { type: 'LOAD'; data: string };

export type FromWorker =
  | { type: 'SNAPSHOT'; snapshot: Snapshot; running: boolean; ticksPerSecond: number }
  | { type: 'RESULT'; requestId: number; ok: boolean; message: string }
  | { type: 'SAVE_DATA'; slot: string; data: string }
  | { type: 'ERROR'; message: string };
