export const DEFAULT_KEYS = 'Esc Tab ↑ ↓ ← → Enter Ctrl+C Ctrl+D Ctrl+L Backspace Home End PgUp PgDn';

const CODES: Record<string, string> = {
  'Esc': '\x1b', 'Tab': '\t', 'Enter': '\r', 'Backspace': '\x7f', 'Space': ' ',
  '↑': '\x1b[A', '↓': '\x1b[B', '→': '\x1b[C', '←': '\x1b[D',
  'Home': '\x1b[H', 'End': '\x1b[F', 'PgUp': '\x1b[5~', 'PgDn': '\x1b[6~',
  'Del': '\x1b[3~', 'Shift+Tab': '\x1b[Z'
};

export function keyBytes(key: string, application: boolean): string {
  if (/^Ctrl\+[A-Z]$/.test(key)) {
    return String.fromCharCode(key.charCodeAt(5) - 64);
  }
  if (/^Alt\+[A-Z]$/.test(key)) {
    return '\x1b' + key.charAt(4).toLowerCase();
  }
  if (!Object.keys(CODES).includes(key)) {
    return '';
  }
  const bytes = CODES[key];
  return application ? bytes.replace(/^\x1b\[([ABCDHF])$/, '\x1bO$1') : bytes;
}

export function parseKeys(value: string): string[] {
  const keys = value.trim().split(/[\s,，]+/);
  if (keys.length > 24 || keys.some((key: string, i: number) => !keyBytes(key, false) || keys.indexOf(key) !== i)) {
    return [];
  }
  return keys;
}

// A renderer may answer PTY status queries, never supply ordinary keystrokes.
export function isTerminalReply(data: string): boolean {
  return typeof data === 'string' && data.length <= 128 &&
    /^\x1b\[(?:0n|\??\d{1,4};\d{1,4}R|[?>]\d{1,4}(?:;\d{1,4}){0,16}c)$/.test(data);
}
