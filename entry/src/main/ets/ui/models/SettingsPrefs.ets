import { TransportPreference } from '../../transport/Transport';

export type SettingsPrefsGroup = 'terminal' | 'chat' | 'browser';
export type TerminalInputMode = 'line' | 'direct';
export type ChatEnterAction = 'send' | 'newline';

export interface SettingsPrefs {
  terminalFontSize: number;
  terminalInputMode: TerminalInputMode;
  terminalSendEnter: boolean;
  terminalKeepScreenOn: boolean;
  chatWrapCode: boolean;
  chatEnterAction: ChatEnterAction;
  chatSuggestions: boolean;
  chatAutoFollow: boolean;
  chatShowElapsed: boolean;
  browserConnection: TransportPreference;
  browserAddressDetails: boolean;
  browserConfirmExternal: boolean;
}

export const SETTINGS_PREFS_KEY = 'settingsPrefs';
export const TERMINAL_FONT_SIZES: readonly number[] = [12, 13, 14, 15, 16];

// Separate AppStorage values let each pane subscribe just to the options it uses.
export class SettingsKeys {
  static readonly terminalFontSize = 'orcaTerminalFontSize';
  static readonly terminalInputMode = 'orcaTerminalInputMode';
  static readonly terminalSendEnter = 'orcaTerminalSendEnter';
  static readonly terminalKeepScreenOn = 'orcaTerminalKeepScreenOn';
  static readonly chatWrapCode = 'orcaChatWrapCode';
  static readonly chatSuggestions = 'orcaChatSuggestions';
  static readonly chatEnterAction = 'orcaChatEnterAction';
  static readonly chatAutoFollow = 'orcaChatAutoFollow';
  static readonly chatShowElapsed = 'orcaChatShowElapsed';
  static readonly browserConnection = 'orcaBrowserConnection';
  static readonly browserAddressDetails = 'orcaBrowserAddressDetails';
  static readonly browserConfirmExternal = 'orcaBrowserConfirmExternal';
}

export const DEFAULT_SETTINGS_PREFS: Readonly<SettingsPrefs> = {
  terminalFontSize: 14,
  terminalInputMode: 'line',
  terminalSendEnter: true,
  terminalKeepScreenOn: false,
  chatWrapCode: false,
  chatEnterAction: 'send',
  chatSuggestions: true,
  chatAutoFollow: true,
  chatShowElapsed: true,
  browserConnection: 'auto',
  browserAddressDetails: false,
  browserConfirmExternal: true
};

function flag(value: boolean | undefined, fallback: boolean): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

// Only known, well-typed fields may replace the defaults (or the previous snapshot for a partial edit).
export function normalizeSettingsPrefs(input?: Partial<SettingsPrefs> | null,
  base: Readonly<SettingsPrefs> = DEFAULT_SETTINGS_PREFS): SettingsPrefs {
  const size = input?.terminalFontSize;
  const mode = input?.terminalInputMode;
  const enter = input?.chatEnterAction;
  const channel = input?.browserConnection;
  return {
    terminalFontSize: typeof size === 'number' && Number.isFinite(size) ?
      Math.max(TERMINAL_FONT_SIZES[0], Math.min(TERMINAL_FONT_SIZES[TERMINAL_FONT_SIZES.length - 1], Math.round(size))) :
      base.terminalFontSize,
    terminalInputMode: mode === 'line' || mode === 'direct' ? mode : base.terminalInputMode,
    terminalSendEnter: flag(input?.terminalSendEnter, base.terminalSendEnter),
    terminalKeepScreenOn: flag(input?.terminalKeepScreenOn, base.terminalKeepScreenOn),
    chatWrapCode: flag(input?.chatWrapCode, base.chatWrapCode),
    chatSuggestions: flag(input?.chatSuggestions, base.chatSuggestions),
    chatEnterAction: enter === 'send' || enter === 'newline' ? enter : base.chatEnterAction,
    chatAutoFollow: flag(input?.chatAutoFollow, base.chatAutoFollow),
    chatShowElapsed: flag(input?.chatShowElapsed, base.chatShowElapsed),
    browserConnection: channel === 'auto' || channel === 'lan' || channel === 'relay' ? channel : base.browserConnection,
    browserAddressDetails: flag(input?.browserAddressDetails, base.browserAddressDetails),
    browserConfirmExternal: flag(input?.browserConfirmExternal, base.browserConfirmExternal)
  };
}

export function serializeSettingsPrefs(value: Partial<SettingsPrefs>): string {
  return JSON.stringify(normalizeSettingsPrefs(value));
}

export function parseSettingsPrefs(raw: Object | null | undefined): SettingsPrefs {
  if (typeof raw === 'string' && raw.trim()) {
    try {
      const decoded: Object | null = JSON.parse(raw);
      if (decoded !== null && typeof decoded === 'object' && !Array.isArray(decoded)) {
        return normalizeSettingsPrefs(decoded as Partial<SettingsPrefs>);
      }
    } catch {
      // A corrupt preference must not prevent the other appearance settings from loading.
    }
  }
  return normalizeSettingsPrefs();
}
