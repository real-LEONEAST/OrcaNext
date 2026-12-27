export const APP_AUTHOR = 'real-LEONEAST';
export const APP_AUTHOR_NAME = 'LEONEAST';
export const APP_AUTHOR_URL = 'https://github.com/' + APP_AUTHOR;
export const APP_REPOSITORY = 'https://github.com/' + APP_AUTHOR + '/OrcaNext';
export const APP_UPSTREAM_REPO = 'https://github.com/stablyai/orca';
export const APP_QINGQI_STORE = 'qingqi-installer://app/690?preview=0';
export const APP_STORE = 'https://www.sydxky.cn/detail.php?id=1432';
export const APP_RELEASES = APP_REPOSITORY + '/releases';
export const LATEST_RELEASE_API = 'https://api.github.com/repos/' + APP_AUTHOR + '/OrcaNext/releases/latest';

interface Version {
  core: string[];
  pre: string[];
}

interface GitHubRelease {
  tag_name?: string;
  body?: string;
  draft?: boolean;
}

export interface AppRelease {
  newer: boolean;
  tag: string;
  summary: string;
  url: string;
}

function parseVersion(raw: string): Version | undefined {
  if (typeof raw !== 'string' || raw.length > 128) return undefined;
  const match = /^[vV]?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/.exec(raw);
  if (!match) return undefined;
  const pre = match[4] ? match[4].split('.') : [];
  if (pre.some(part => /^0\d+$/.test(part))) return undefined;
  return { core: match.slice(1, 4), pre };
}

// Compare numeric identifiers as strings to avoid integer rounding.
function comparePart(left: string, right: string): number {
  if (left === right) return 0;
  const a = /^\d+$/.test(left);
  const b = /^\d+$/.test(right);
  if (a !== b) return a ? -1 : 1;
  if (a && left.length !== right.length) return left.length < right.length ? -1 : 1;
  return left < right ? -1 : 1;
}

export function compareVersions(left: string, right: string): number | undefined {
  const a = parseVersion(left);
  const b = parseVersion(right);
  if (!a || !b) return undefined;
  for (let i = 0; i < 3; i++) {
    const order = comparePart(a.core[i], b.core[i]);
    if (order) return order;
  }
  if (!a.pre.length || !b.pre.length) return Math.sign(b.pre.length - a.pre.length);
  for (let i = 0; i < Math.min(a.pre.length, b.pre.length); i++) {
    const order = comparePart(a.pre[i], b.pre[i]);
    if (order) return order;
  }
  return Math.sign(a.pre.length - b.pre.length);
}

export function parseRelease(current: string, body: string): AppRelease | undefined {
  try {
    const release = JSON.parse(body) as GitHubRelease;
    const tag = release?.tag_name;
    if (typeof tag !== 'string' || release.draft) return undefined;
    const order = compareVersions(tag, current);
    if (order === undefined) return undefined;
    const plain = typeof release.body === 'string' ?
      release.body.replace(/[\u0000-\u0009\u000B-\u001F\u007F\u202A-\u202E\u2066-\u2069]/g, '').trim() : '';
    const chars = Array.from(plain.slice(0, 602));
    const summary = chars.length > 300 ? chars.slice(0, 300).join('') + '…' : plain;
    // Never navigate to a URL supplied by the response.
    return { newer: order > 0, tag, summary, url: APP_RELEASES + '/tag/' + encodeURIComponent(tag) };
  } catch {
    return undefined;
  }
}
