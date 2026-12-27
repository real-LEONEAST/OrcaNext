import { util } from '@kit.ArkTS';
import { ConnectionState, HostSession } from '../session/HostSession';
import { RpcError } from './RpcConnection';

export type RememberedMethod = 'bots.create' | 'bots.groups.create' | 'automation.runNow';
export type WriteStatus = 'confirmed' | 'refused' | 'unknown';

export interface ClientWrite {
  requestFor(session: HostSession, method: string, params?: Object): Object;
}

interface AnswerParams {
  method: RememberedMethod;
  clientWriteId: string;
}

interface RefusalData { clientWriteRefused?: boolean }
export type ReceiptReader<T> = (reply: Object | undefined) => T;

export interface RememberedWriteResult<T> {
  status: WriteStatus;
  value?: T;
  method: RememberedMethod;
  connectionEpoch: number;
}

export class RememberedWriteError extends RpcError {
  readonly status: 'refused' | 'unknown';
  readonly method: RememberedMethod;

  constructor(status: 'refused' | 'unknown', method: RememberedMethod) {
    super(status === 'refused' ? 'client_write_refused' : 'client_write_unknown',
      status === 'refused' ? 'The computer refused the write' : 'Check the list or run history before retrying');
    this.status = status;
    this.method = method;
  }
}

export function requireConfirmed<T>(result: RememberedWriteResult<T>): T {
  if (result.status === 'confirmed' && result.value !== undefined) return result.value;
  throw new RememberedWriteError(result.status === 'refused' ? 'refused' : 'unknown', result.method);
}

function uncertain(error: Error): boolean {
  return error instanceof RpcError && !error.remote && (error.code === 'timeout' || error.code === 'disconnected');
}

// Observe only this HostSession. Manual disconnect, removal and re-pairing retire it permanently.
async function awaitConnection(session: HostSession): Promise<boolean> {
  if (session.state !== ConnectionState.Reconnecting && session.state !== ConnectionState.Connecting) {
    return session.state === ConnectionState.Connected;
  }
  return new Promise<boolean>(resolve => {
    const finish = (ready: boolean): void => {
      clearTimeout(timer);
      stop();
      resolve(ready);
    };
    const timer = setTimeout(() => finish(false), 30000);
    const stop = session.observe(state => {
      if (state !== ConnectionState.Connecting && state !== ConnectionState.Reconnecting) {
        finish(state === ConnectionState.Connected);
      }
    });
  });
}

// The only operation exposed for recovery is a read. Repeated observers share the three-query budget.
export class RememberedWriteQuery<T> implements ClientWrite {
  readonly method: RememberedMethod;
  readonly clientWriteId: string;
  readonly connectionEpoch: number;
  private readonly session: HostSession;
  private readonly read: ReceiptReader<T>;
  private pending?: Promise<RememberedWriteResult<T>>;
  private issued = false;

  constructor(session: HostSession, method: RememberedMethod, read: ReceiptReader<T>) {
    this.session = session;
    this.method = method;
    this.read = read;
    this.connectionEpoch = session.connectionEpoch;
    this.clientWriteId = util.generateRandomUUID(true);
  }

  requestFor(session: HostSession, method: string, params?: Object): Object {
    if (this.issued || this.pending || !params || session !== this.session || method !== this.method ||
      session.connectionEpoch !== this.connectionEpoch || session.state !== ConnectionState.Connected) {
      throw new RpcError('invalid_argument', 'Stale or duplicate write');
    }
    this.issued = true;
    // RpcConnection serializes on its outgoing queue. Never add an ID to an object shared by two submissions.
    const fields = params as Record<string, Object>;
    const wire: Record<string, Object> = {};
    Object.keys(fields).forEach(key => { wire[key] = fields[key]; });
    wire['clientWriteId'] = this.clientWriteId;
    return wire;
  }

  answer(): Promise<RememberedWriteResult<T>> {
    if (!this.pending) this.pending = this.lookup();
    return this.pending;
  }

  private async lookup(): Promise<RememberedWriteResult<T>> {
    const params: AnswerParams = { method: this.method, clientWriteId: this.clientWriteId };
    for (let attempt = 0; attempt < 3; attempt++) {
      if (!await awaitConnection(this.session)) break;
      const epoch = this.session.connectionEpoch;
      if (epoch < this.connectionEpoch) break;
      let reply: Object | undefined;
      try {
        reply = await this.session.call('clientWrite.answer', params, 30000, false);
      } catch (error) {
        if (epoch !== this.session.connectionEpoch || uncertain(error as Error)) continue;
        if (error instanceof RpcError && error.remote && this.session.state === ConnectionState.Connected &&
          (error.data as RefusalData | undefined)?.clientWriteRefused === true) {
          return { status: 'refused', method: this.method, connectionEpoch: epoch };
        }
        break;
      }
      if (epoch !== this.session.connectionEpoch || this.session.state !== ConnectionState.Connected) continue;
      try {
        return { status: 'confirmed', method: this.method, connectionEpoch: epoch, value: this.read(reply) };
      } catch {
        break;
      }
    }
    return { status: 'unknown', method: this.method, connectionEpoch: this.connectionEpoch };
  }
}

export async function rememberedWrite<T>(session: HostSession, method: RememberedMethod, params: Object,
  read: ReceiptReader<T>, timeout: number = 30000): Promise<RememberedWriteResult<T>> {
  const query = new RememberedWriteQuery<T>(session, method, read);
  const connectionEpoch = query.connectionEpoch;
  let reply: Object | undefined;
  try {
    // HostSession binds the id to the authenticated epoch when it submits the private request object.
    reply = await session.call(method, params, timeout, false, query);
  } catch (error) {
    if (!uncertain(error as Error)) throw error as Error;
    return query.answer();
  }
  if (connectionEpoch !== session.connectionEpoch) return query.answer();
  return { status: 'confirmed', method, connectionEpoch, value: read(reply) };
}
