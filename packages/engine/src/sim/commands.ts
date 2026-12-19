/**
 * Player command layer: the single entry point the GUI uses to act on the world.
 * Every command is plain data (so it can be logged/replayed) and dispatch
 * returns a result object instead of throwing.
 */
import type { Id, Jurisdiction, OptionType, Seniority, Side, SwapKind, WorldState } from '../core/types';
import { EngineError, getEntity } from '../core/world';
import { submitOrder, type OrderRequest } from '../market/exchange';
import { listOptionSeries, seriesId, tradeOption } from '../instruments/optionsMath';
import { buyCds } from '../instruments/cds';
import { enterSwap } from '../instruments/swaps';
import { originateLoan, repayLoan } from '../instruments/credit';
import { buyProperty } from '../instruments/realEstate';
import { leaseStorage } from '../instruments/commodityMath';
import { createEtfUnits, redeemEtfUnits } from '../instruments/etf';
import {
  incorporate,
  issueDebt,
  leveragedMerger,
  setDividend,
  stripAssets,
  tenderOffer,
  transferCash,
} from '../corporate/actions';

type Acct = { accountId?: Id };

export type Command =
  | { type: 'ORDER'; order: OrderRequestLoose }
  | ({ type: 'TRADE_OPTION'; underlyingId: Id; optionType: OptionType; strike: number; expiryTick: number; side: Side; contracts: number } & Acct)
  | ({ type: 'BUY_CDS'; referenceCompanyId: Id; notional: number; years: number } & Acct)
  | ({ type: 'ENTER_SWAP'; kind: SwapKind; notional: number; years: number; economyId?: Id; fxInstrumentId?: Id; fixedRate?: number } & Acct)
  | ({ type: 'BORROW'; lenderAccountId: Id; principal: number; spread?: number; years?: number; seniority?: Seniority } & Acct)
  | { type: 'REPAY_LOAN'; loanId: Id; amount?: number }
  | ({ type: 'BUY_PROPERTY'; economyId: Id; units: number } & Acct)
  | ({ type: 'LEASE_STORAGE'; commodityId: Id; capacity: number } & Acct)
  | ({ type: 'ETF_CREATE' | 'ETF_REDEEM'; etfId: Id; units: number } & Acct)
  | ({ type: 'INCORPORATE'; name: string; ticker: string; jurisdiction: Jurisdiction; kind?: 'SHELL' | 'HOLDING'; initialCapital: number; shares?: number } & Acct)
  | { type: 'SET_DIVIDEND'; companyId: Id; dps: number; special?: boolean }
  | { type: 'ISSUE_DEBT'; companyId: Id; amount: number; form: 'LOAN' | 'BOND'; years: number; lenderAccountId?: Id; spread?: number; couponRate?: number; kind?: 'COMMERCIAL' | 'LBO' }
  | ({ type: 'TENDER_OFFER'; targetCompanyId: Id; price: number; maxShares: number } & Acct)
  | { type: 'STRIP_ASSETS'; companyId: Id; fraction: number }
  | { type: 'LEVERAGED_MERGER'; shellCompanyId: Id; targetCompanyId: Id }
  | { type: 'TRANSFER_CASH'; fromAccountId: Id; toAccountId: Id; amount: number };

/** OrderRequest with accountId optional (defaults to the player's account). */
export type OrderRequestLoose = OrderRequest extends infer R ? (R extends { accountId: Id } ? Omit<R, 'accountId'> & Acct : never) : never;

export type CommandResult = { ok: true; value: unknown } | { ok: false; error: string; code: string };

/** Execute a command on behalf of an entity (default: the player). */
export function dispatch(w: WorldState, cmd: Command, actorEntityId: Id = w.playerEntityId): CommandResult {
  try {
    return { ok: true, value: execute(w, cmd, actorEntityId) };
  } catch (e) {
    if (e instanceof EngineError) return { ok: false, error: e.message, code: e.code };
    return { ok: false, error: e instanceof Error ? e.message : String(e), code: 'INTERNAL' };
  }
}

function ownAccount(w: WorldState, actor: Id, accountId?: Id): Id {
  const id = accountId ?? getEntity(w, actor).accountId;
  const acct = w.accounts[id];
  if (!acct) throw new EngineError('NO_ACCOUNT', `Unknown account ${id}`);
  if (acct.ownerId !== actor) {
    const owner = w.entities[acct.ownerId];
    // Controlled-company accounts are checked by the corporate layer; trading needs direct ownership or control.
    if (!owner?.companyId) throw new EngineError('NOT_YOUR_ACCOUNT', 'You cannot trade this account');
  }
  return id;
}

function execute(w: WorldState, cmd: Command, actor: Id): unknown {
  switch (cmd.type) {
    case 'ORDER': {
      const req = { ...cmd.order, accountId: ownAccount(w, actor, cmd.order.accountId) } as OrderRequest;
      return submitOrder(w, req);
    }
    case 'TRADE_OPTION': {
      const sid = seriesId(cmd.underlyingId, cmd.optionType, cmd.strike, cmd.expiryTick);
      if (!w.options[sid]) listOptionSeries(w, cmd.underlyingId, [cmd.strike], [cmd.expiryTick], [cmd.optionType]);
      return tradeOption(w, ownAccount(w, actor, cmd.accountId), sid, cmd.side, cmd.contracts);
    }
    case 'BUY_CDS':
      return buyCds(w, { buyerAccountId: ownAccount(w, actor, cmd.accountId), referenceCompanyId: cmd.referenceCompanyId, notional: cmd.notional, years: cmd.years });
    case 'ENTER_SWAP':
      return enterSwap(w, {
        kind: cmd.kind,
        partyAAccountId: ownAccount(w, actor, cmd.accountId),
        notional: cmd.notional,
        years: cmd.years,
        ...(cmd.economyId !== undefined ? { economyId: cmd.economyId } : {}),
        ...(cmd.fxInstrumentId !== undefined ? { fxInstrumentId: cmd.fxInstrumentId } : {}),
        ...(cmd.fixedRate !== undefined ? { fixedRate: cmd.fixedRate } : {}),
      });
    case 'BORROW':
      return originateLoan(w, {
        kind: 'CREDIT_LINE',
        lenderAccountId: cmd.lenderAccountId,
        borrowerAccountId: ownAccount(w, actor, cmd.accountId),
        principal: cmd.principal,
        rateType: 'VARIABLE',
        spread: cmd.spread ?? 0.03,
        years: cmd.years ?? 1,
        seniority: cmd.seniority ?? 'SENIOR',
      });
    case 'REPAY_LOAN':
      return repayLoan(w, cmd.loanId, cmd.amount);
    case 'BUY_PROPERTY':
      return buyProperty(w, ownAccount(w, actor, cmd.accountId), cmd.economyId, cmd.units);
    case 'LEASE_STORAGE':
      return leaseStorage(w, ownAccount(w, actor, cmd.accountId), cmd.commodityId, cmd.capacity);
    case 'ETF_CREATE':
      return createEtfUnits(w, ownAccount(w, actor, cmd.accountId), cmd.etfId, cmd.units, true);
    case 'ETF_REDEEM':
      return redeemEtfUnits(w, ownAccount(w, actor, cmd.accountId), cmd.etfId, cmd.units, true);
    case 'INCORPORATE':
      return incorporate(w, actor, {
        ownerAccountId: ownAccount(w, actor, cmd.accountId),
        name: cmd.name,
        ticker: cmd.ticker,
        jurisdiction: cmd.jurisdiction,
        kind: cmd.kind ?? 'SHELL',
        initialCapital: cmd.initialCapital,
        ...(cmd.shares !== undefined ? { shares: cmd.shares } : {}),
      });
    case 'SET_DIVIDEND':
      return setDividend(w, actor, cmd.companyId, cmd.dps, cmd.special ?? false);
    case 'ISSUE_DEBT': {
      const { type: _t, ...o } = cmd;
      return issueDebt(w, actor, o);
    }
    case 'TENDER_OFFER':
      return tenderOffer(w, actor, { bidderAccountId: ownAccount(w, actor, cmd.accountId), targetCompanyId: cmd.targetCompanyId, price: cmd.price, maxShares: cmd.maxShares });
    case 'STRIP_ASSETS':
      return stripAssets(w, actor, cmd.companyId, cmd.fraction);
    case 'LEVERAGED_MERGER':
      return leveragedMerger(w, actor, cmd.shellCompanyId, cmd.targetCompanyId);
    case 'TRANSFER_CASH':
      return transferCash(w, actor, cmd.fromAccountId, cmd.toAccountId, cmd.amount);
  }
}
