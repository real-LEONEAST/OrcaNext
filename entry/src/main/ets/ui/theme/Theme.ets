export type ThemeMode = 'system' | 'light' | 'dark';

export const PAGE_GAP = 14;
export const CARD_RADIUS = 18;
export const CHIP_RADIUS = 12;
export const CARD_PADDING = 16;

export function parseThemeMode(value: string): ThemeMode {
  return value === 'light' || value === 'dark' ? value : 'system';
}

export function themeLabel(mode: ThemeMode): string {
  switch (mode) {
    case 'light': return '浅色';
    case 'dark': return '深色';
    default: return '跟随系统';
  }
}

export function contentMaxWidth(viewport: number): number | string {
  return viewport >= 840 ? 800 : '100%';
}
