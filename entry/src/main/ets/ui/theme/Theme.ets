import { t } from '../models/Localizer';
export type ThemeMode = 'system' | 'light' | 'dark';

export const PAGE_GAP = 14;
export const CARD_RADIUS = 16;
export const CHIP_RADIUS = 12;
export const CARD_PADDING = 16;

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
