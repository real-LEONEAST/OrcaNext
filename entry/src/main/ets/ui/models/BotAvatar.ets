import type { DesktopBot } from '../../rpc/RuntimeRpc';

// The mascot order is also the cell order in the upstream outfit sheets.
const MASCOTS: string[] = [
  'A1', 'B1', 'D1', 'E1', 'F1', 'G1', 'H1', 'H2', 'I1', 'J1',
  'K2', 'L2', 'M1', 'N1', 'O1', 'P3', 'Q1', 'R3', 'S2', 'T1'
];
const OUTFITS: string[] = ['tie', 'detective', 'hard-hat', 'reviewer', 'night-shift', 'artist', 'scientist',
  'party', 'security'];
const FALLBACK_COLORS: string[] = ['#b3dbf4', '#c9b8e8', '#f4c4cf', '#f8cfa8', '#f6e3a1', '#c5dfb5', '#b5e3d8'];

export interface BotAvatarAppearance {
  text: string;
  color: string;
  dark: boolean;
  mascot: string;
  outfit: string;
  outfitColumn: number;
  outfitRow: number;
  upload: string;
}

function fallbackColor(hostId: string, botId: string): string {
  const key = hostId + ':' + botId;
  let hash = 0;
  for (let index = 0; index < key.length; index++) {
    hash = (Math.imul(hash, 31) + key.charCodeAt(index)) >>> 0;
  }
  return FALLBACK_COLORS[hash % FALLBACK_COLORS.length];
}

function linearChannel(color: string, offset: number): number {
  const channel = Number.parseInt(color.slice(offset, offset + 2), 16) / 255;
  return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
}

export function botAvatarAppearance(bot: DesktopBot, hostId: string): BotAvatarAppearance {
  const value = typeof bot.avatar === 'string' ? bot.avatar.trim() : '';
  const index = value.startsWith('mascot:') ? MASCOTS.indexOf(value.slice(7)) : -1;
  const mascot = index >= 0 ? MASCOTS[index] : '';
  const outfit = mascot && typeof bot.avatarOutfit === 'string' && OUTFITS.includes(bot.avatarOutfit)
    ? bot.avatarOutfit : '';
  const upload = value.startsWith('upload:') && value.length > 7 && value.length <= 160 ? value : '';
  const initial = Array.from(bot.name.trim())[0] ?? '?';
  const text = value && value.length <= 24 && !value.includes(':') ? value : initial.toUpperCase();
  const color = typeof bot.avatarColor === 'string' && /^#[a-f0-9]{6}$/i.test(bot.avatarColor) ? bot.avatarColor
    : mascot ? '#b3dbf4' : fallbackColor(hostId, bot.id);
  const luminance = 0.2126 * linearChannel(color, 1) + 0.7152 * linearChannel(color, 3) +
    0.0722 * linearChannel(color, 5);
  return {
    text, color, dark: luminance < 0.18, mascot, outfit,
    outfitColumn: index % 5 - (mascot === 'G1' && outfit === 'hard-hat' ? 0.125 : 0),
    outfitRow: Math.floor(index / 5),
    upload
  };
}
