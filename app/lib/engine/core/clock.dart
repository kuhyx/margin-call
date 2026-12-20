/// Game clock: 1 tick = 1 trading hour.
library;

const int ticksPerDay = 8;
const int ticksPerQuarter = 60;
const int ticksPerYear = 240;

/// Fraction of a year represented by one tick (for annual-rate accruals).
const double yearFractionPerTick = 1 / ticksPerYear;

/// Per-tick divisor of the annual short-borrow rate: one year of ticks, so a
/// short pays r_base + spread a year (the carry it earns accrues on the same
/// clock).
const int borrowFeeDivisor = ticksPerYear;

typedef GameDate = ({int year, int quarter, int day, int hour});

GameDate tickToDate(int tick, int startYear) {
  final inYear = tick % ticksPerYear;
  final inQuarter = inYear % ticksPerQuarter;
  return (
    year: startYear + tick ~/ ticksPerYear,
    quarter: inYear ~/ ticksPerQuarter + 1,
    day: inQuarter ~/ ticksPerDay + 1,
    hour: inQuarter % ticksPerDay,
  );
}

String formatDate(int tick, int startYear) {
  final d = tickToDate(tick, startYear);
  final day = d.day.toString().padLeft(2, '0');
  final hour = (9 + d.hour).toString().padLeft(2, '0');
  return '${d.year} Q${d.quarter} D$day $hour:00';
}

bool isDayStart(int tick) => tick % ticksPerDay == 0;
bool isQuarterEnd(int tick) => tick > 0 && tick % ticksPerQuarter == 0;
bool isYearEnd(int tick) => tick > 0 && tick % ticksPerYear == 0;
