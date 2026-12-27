import { http } from '@kit.NetworkKit';
import { RelayRoute } from '../../protocol/PairingOffer';
import { RelayAssignment, RelayError, epochMs, networkCode, updatedRoute } from './RelayProtocol';

export const DIRECTOR_TIMEOUT_MS = 15000;
const HTTP_TIMEOUT = 2300028;
const HTTP_REDIRECT_LIMIT = 2300047;

interface ResolveRequest {
  v: number;
  relayHostId: string;
  resumeToken: string;
}

interface ResolveResponse extends RelayAssignment {
  leaseExpiresAt: number;
}

function retryAfter(headers: Object): number {
  if (!headers) return 0;
  const values = headers as Record<string, string>;
  const name = Object.keys(values).find(key => key.toLowerCase() === 'retry-after');
  const value = name ? values[name] : undefined;
  if (typeof value !== 'string') {
    return 0;
  }
  const delay = /^\d+$/.test(value) ? Number(value) * 1000 : Date.parse(value) - Date.now();
  return Number.isFinite(delay) ? Math.max(0, Math.min(120000, delay)) : 0;
}

type StopLookup = (stop: () => void) => void;

async function requestAssignment(route: RelayRoute, token: string, registerStop?: StopLookup): Promise<http.HttpResponse> {
  const request = http.createHttp();
  const body: ResolveRequest = { v: 1, relayHostId: route.relayHostId, resumeToken: token };
  let timer = -1;
  const deadline = new Promise<http.HttpResponse>((_resolve, reject) => {
    timer = setTimeout(() => reject(new RelayError('director_timeout')), DIRECTOR_TIMEOUT_MS);
    registerStop?.(() => reject(new RelayError('director_connect')));
  });
  try {
    return await Promise.race([deadline, request.request(route.directorUrl + '/v1/resolve', {
      method: http.RequestMethod.POST,
      header: { 'content-type': 'application/json' },
      extraData: JSON.stringify(body),
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: DIRECTOR_TIMEOUT_MS, readTimeout: DIRECTOR_TIMEOUT_MS, maxLimit: 16384, maxRedirects: 0
    })]);
  } catch (error) {
    if (error instanceof RelayError) {
      throw error;
    }
    const code = networkCode(error as Error);
    switch (code) {
      case HTTP_TIMEOUT: throw new RelayError('director_timeout', 0, code, true);
      case HTTP_REDIRECT_LIMIT: throw new RelayError('route', 0, code, true);
      default: throw new RelayError('director_connect', 0, code, true);
    }
  } finally {
    clearTimeout(timer);
    request.destroy();
  }
}

export async function resolveRelayResume(route: RelayRoute, token: string, registerStop?: StopLookup): Promise<RelayRoute> {
  const response = await requestAssignment(route, token, registerStop);
  const status = response.responseCode;
  if (status === 401) {
    throw new RelayError('credential', 0, status, true);
  }
  const wait = retryAfter(response.header);
  if (status === 429 || status === 503 && wait > 0) {
    throw new RelayError('rate_limit', wait, status, true);
  }
  if (status === 408 || status === 504) {
    throw new RelayError('director_timeout', 0, status, true);
  }
  if (status === 403 || status >= 500) {
    throw new RelayError('director_connect', 0, status, true);
  }
  if (status !== 200 || typeof response.result !== 'string' || response.result.length > 16384) {
    throw new RelayError('route', 0, status, true);
  }
  let value: ResolveResponse;
  try {
    value = JSON.parse(response.result) as ResolveResponse;
  } catch {
    throw new RelayError('route', 0, undefined, true);
  }
  if (!value || !epochMs(value.leaseExpiresAt)) {
    throw new RelayError('route', 0, undefined, true);
  }
  return updatedRoute(route, value, true);
}
