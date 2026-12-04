import { url } from '@kit.ArkTS';

export interface PairingUri {
  code: string;
}

// 只提取显式 code 查询参数。配对载荷的解码和校验由后续协议层负责。
export function parsePairingUri(input: string): PairingUri | null {
  const value = input.trim();
  if (!/^orca:\/\/pair\/?\?/i.test(value)) {
    return null;
  }
  try {
    const code = url.URL.parseURL(value).params.get('code');
    return code ? { code } : null;
  } catch {
    return null;
  }
}
