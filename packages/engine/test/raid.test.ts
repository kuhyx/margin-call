import { describe, expect, it } from 'vitest';
import { addCompany, addEconomy, addEntity, emptyWorld } from '../src/scenarios/builder';
import { incorporate, issueDebt, leveragedMerger, tenderOffer } from '../src/corporate/actions';
import { controls, stakeFraction } from '../src/corporate/ownership';

function raidWorld() {
  const w = emptyWorld({ scenarioId: 'raid', scenarioName: 'raid', startYear: 1985, seed: 3, durationTicks: 240, numeraire: 'USD' });
  addEconomy(w, { id: 'US', name: 'US', currency: 'USD', isNumeraire: true });
  addCompany(w, {
    id: 'BANK',
    name: 'First Bank',
    ticker: 'FB',
    kind: 'BANK',
    economyId: 'US',
    shares: 1_000_000,
    price: 50,
    cash: 500_000_000,
    bank: { deposits: 400_000_000 },
  });
  const target = addCompany(w, {
    id: 'TGT',
    name: 'Target Industries',
    ticker: 'TGT',
    economyId: 'US',
    shares: 1_000_000,
    price: 20,
    cash: 2_000_000,
    operatingAssets: 25_000_000,
    revenue: 30_000_000,
    ebitdaMargin: 0.2,
  });
  const player = addEntity(w, { id: 'PLAYER', kind: 'PLAYER', name: 'Raider', economyId: 'US', cash: 10_000_000 });
  return { w, target, player };
}

describe('corporate raid: holding haven -> LBO shell -> tender -> leveraged merger', () => {
  it('pushes LBO debt down onto the target', () => {
    const { w, target, player } = raidWorld();
    const me = w.playerEntityId;

    const holdco = incorporate(w, me, { ownerAccountId: player, name: 'Raider Holdings', ticker: 'RHLD', jurisdiction: 'HOLDING_HAVEN', kind: 'HOLDING', initialCapital: 8_000_000 });
    expect(controls(w, me, holdco.id)).toBe(true);

    const shell = incorporate(w, me, { ownerAccountId: holdco.accountId, name: 'Raider Acquisition Corp', ticker: 'RACQ', jurisdiction: 'ONSHORE_HIGH_TAX', kind: 'SHELL', initialCapital: 7_000_000 });
    expect(controls(w, me, shell.id)).toBe(true);

    const loanId = issueDebt(w, me, { companyId: shell.id, amount: 30_000_000, form: 'LOAN', years: 7, kind: 'LBO', spread: 0.05 });
    expect(w.loans[loanId]!.borrowerAccountId).toBe(shell.accountId);
    expect(w.accounts[shell.accountId]!.cash).toBeGreaterThan(30_000_000);

    const tr = tenderOffer(w, me, { bidderAccountId: shell.accountId, targetCompanyId: target.id, price: 30, maxShares: 1_000_000 });
    expect(tr.finalStake).toBeGreaterThanOrEqual(0.5);
    expect(tr.controlAchieved).toBe(true);
    expect(controls(w, me, target.id)).toBe(true);

    const targetCashBefore = w.accounts[target.accountId]!.cash;
    const m = leveragedMerger(w, me, shell.id, target.id);
    expect(m.debtTransferred).toBeCloseTo(30_000_000, 0);
    expect(w.loans[loanId]!.borrowerAccountId).toBe(target.accountId);
    expect(w.companies[shell.id]!.status).toBe('MERGED');
    expect(w.accounts[target.accountId]!.cash).toBeCloseTo(targetCashBefore + m.cashTransferred, 6);
    // Target shares flow up to the holding company, which the player still controls.
    expect(w.accounts[holdco.accountId]!.positions[target.equityId]!.qty).toBeCloseTo(m.sharesDistributed, 6);
    expect(stakeFraction(w, w.accounts[holdco.accountId]!.ownerId, target.id)).toBeGreaterThanOrEqual(0.5);
    expect(controls(w, me, target.id)).toBe(true);
  });

  it('refuses a merger without a majority stake', () => {
    const { w, target, player } = raidWorld();
    const me = w.playerEntityId;
    const shell = incorporate(w, me, { ownerAccountId: player, name: 'Small Shell', ticker: 'SML', jurisdiction: 'ONSHORE_HIGH_TAX', initialCapital: 1_000_000 });
    expect(() => leveragedMerger(w, me, shell.id, target.id)).toThrow();
  });
});
