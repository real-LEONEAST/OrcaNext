import { http } from '@kit.NetworkKit';
import { RelayRoute } from '../../protocol/PairingOffer';
import { RelayAssignment, RelayError, epochMs, updatedRoute } from './RelayProtocol';

interface ResolveRequest {
  v: number;
  relayHostId: string;
  resumeToken: string;
}

interface ResolveResponse extends RelayAssignment {
  leaseExpiresAt: number;
}

function retryAfter(headers: Object): number {
  const values = headers as Record<string, string>;
  const name = Object.keys(values).find(key => key.toLowerCase() === 'retry-after');
  const value = name ? values[name] : undefined;
  if (typeof value !== 'string') {
    return 0;
  }
  const delay = /^\d+$/.test(value) ? Number(value) * 1000 : Date.parse(value) - Date.now();
  return Number.isFinite(delay) ? Math.max(0, Math.min(120000, delay)) : 0;
}

export async function resolveRelayResume(route: RelayRoute, token: string): Promise<RelayRoute> {
  const request = http.createHttp();
  const body: ResolveRequest = { v: 1, relayHostId: route.relayHostId, resumeToken: token };
  try {
    const response = await request.request(route.directorUrl + '/v1/resolve', {
      method: http.RequestMethod.POST,
      header: { 'content-type': 'application/json' },
      extraData: JSON.stringify(body),
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 5000, readTimeout: 5000, maxLimit: 16384, maxRedirects: 0
    });
    if (response.responseCode === 401 || response.responseCode === 403) {
      throw new RelayError('credential');
    }
    if (response.responseCode === 429 || response.responseCode === 503) {
      throw new RelayError('rate_limit', retryAfter(response.header));
    }
    if (response.responseCode !== 200 || typeof response.result !== 'string' || response.result.length > 16384) {
      throw new RelayError('route');
    }
    const value = JSON.parse(response.result) as ResolveResponse;
    if (!value || !epochMs(value.leaseExpiresAt)) {
      throw new RelayError('route');
    }
    return updatedRoute(route, value);
  } catch (error) {
    throw error instanceof RelayError ? error : new RelayError('route');
  } finally {
    request.destroy();
  }
}
