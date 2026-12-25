import { t } from '../models/Localizer';
export type ThemeMode = 'system' | 'light' | 'dark';

export interface SpacingScale {
  xxs: number;
  xs: number;
  xsm: number;
  sm: number;
  md: number;
  lg: number;
  lgx: number;
  xl: number;
  xxl: number;
}

export interface RadiusScale {
  mark: number;
  tile: number;
  control: number;
  surface: number;
  bubble: number;
  floating: number;
  pill: number;
}

// Official Orca mobile spacing ladder (J_)
export const SPACING: SpacingScale = {
  xxs: 2,
  xs: 4,
  xsm: 6,
  sm: 8,
  md: 12,
  lg: 16,
  lgx: 20,
  xl: 24,
  xxl: 32
};

export const SCREEN_INSET = SPACING.lg;
export const GROUP_INSET = SPACING.lg;

// Official Orca mobile radius ladder (Sst + bubble)
export const RADIUS: RadiusScale = {
  mark: 4,
  tile: 10,
  control: 12,
  surface: 16,
  bubble: 20,
  floating: 24,
  pill: 999
};

// Existing layout constants kept intact for zero breaking changes.
export const PAGE_GAP = 14;
export const CARD_RADIUS = RADIUS.surface;
export const CHIP_RADIUS = RADIUS.control;
export const CARD_PADDING = SPACING.lg;

// Concentric inner corner radius formula: nestedRadius(outer, pad) = max(4, outer - pad).
export function nestedRadius(outer: number, pad: number): number {
  return Math.max(RADIUS.mark, outer - pad);
}

export function parseThemeMode(value: string): ThemeMode {
  return value === 'light' || value === 'dark' ? value : 'system';
}

export function themeLabel(mode: ThemeMode): string {
  switch (mode) {
    case 'light': return t('pres_theme_light', '浅色');
    case 'dark': return t('pres_theme_dark', '深色');
    default: return t('pres_theme_system', '跟随系统');
  }
}
