export const PAIRING_CODE_MAX = 128 * 1024;
const PAIRING_INPUT_MAX = PAIRING_CODE_MAX + 1024;

export interface PairingUri {
  code: string;
}

export function parsePairingUri(input: string): PairingUri | null {
  if (input.length > PAIRING_INPUT_MAX) {
    return null;
  }
  const value = input.trim();
  let code = value;
  const uri = /^orca:\/\/pair\/?(?:\?([^#]*))?(?:#(.*))?$/i.exec(value);
  if (uri) {
    code = uri[2] ?? '';
    try {
      const params = (uri[1] ?? '').split('&');
      for (const param of params) {
        const index = param.indexOf('=');
        if (index >= 0 && decodeURIComponent(param.slice(0, index)) === 'code') {
          code = decodeURIComponent(param.slice(index + 1).replace(/\+/g, ' ')) || code;
          break;
        }
      }
    } catch {
      return null;
    }
  }
  return code.length <= PAIRING_CODE_MAX && /^[A-Za-z0-9+/_-]+={0,2}$/.test(code) ? { code } : null;
}
