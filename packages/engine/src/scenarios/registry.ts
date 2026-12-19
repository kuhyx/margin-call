/** All built-in historical crisis presets. */
import type { ScenarioDef } from './schema';
import { crash1929 } from './presets/crash1929';
import { blackWednesday1992 } from './presets/blackWednesday1992';
import { subprime2008 } from './presets/subprime2008';
import { negativeOil2020 } from './presets/negativeOil2020';
import { gammaSqueeze2021 } from './presets/gammaSqueeze2021';

export const SCENARIOS: ScenarioDef[] = [crash1929, blackWednesday1992, subprime2008, negativeOil2020, gammaSqueeze2021];

export function getScenario(id: string): ScenarioDef | undefined {
  return SCENARIOS.find((s) => s.id === id);
}
