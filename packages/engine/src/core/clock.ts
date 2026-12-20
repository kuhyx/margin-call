/** 1 tick = 1 trading hour. */
export const TICKS_PER_DAY = 8;
export const TICKS_PER_QUARTER = 60;
export const TICKS_PER_YEAR = 240;
/** Fraction of a year represented by one tick (for annual-rate accruals). */
export const YEAR_FRACTION_PER_TICK = 1 / TICKS_PER_YEAR;
/** Per-tick divisor of the annual short-borrow rate: one year of ticks, so a short pays r_base + spread a year (the carry it earns accrues on the same clock). */
export const BORROW_FEE_DIVISOR = TICKS_PER_YEAR;

export interface GameDate {
  year: number;
  quarter: number;
  day: number;
  hour: number;
}

export function tickToDate(tick: number, startYear: number): GameDate {
  const year = startYear + Math.floor(tick / TICKS_PER_YEAR);
  const inYear = tick % TICKS_PER_YEAR;
  const quarter = Math.floor(inYear / TICKS_PER_QUARTER) + 1;
  const inQuarter = inYear % TICKS_PER_QUARTER;
  const day = Math.floor(inQuarter / TICKS_PER_DAY) + 1;
  const hour = inQuarter % TICKS_PER_DAY;
  return { year, quarter, day, hour };
}

export function formatDate(tick: number, startYear: number): string {
  const d = tickToDate(tick, startYear);
  return `${d.year} Q${d.quarter} D${String(d.day).padStart(2, '0')} ${String(9 + d.hour).padStart(2, '0')}:00`;
}

export const isDayStart = (tick: number): boolean => tick % TICKS_PER_DAY === 0;
export const isQuarterEnd = (tick: number): boolean => tick > 0 && tick % TICKS_PER_QUARTER === 0;
export const isYearEnd = (tick: number): boolean => tick > 0 && tick % TICKS_PER_YEAR === 0;
