import { webSocket } from '@kit.NetworkKit';
import { toBase64Url, utf8 } from '../../protocol/Bytes';
import { RelayRoute, validRelayRoute } from '../../protocol/PairingOffer';
import { Transport, TransportFrame, TransportListener, TransportType } from '../Transport';
import { DIRECTOR_TIMEOUT_MS, resolveRelayResume } from './RelayDirector';
import {
  BAD_CREDENTIAL, RelayAssignment, RelayDialCredential, RelayError, RelayHello, networkCode, relayCloseError,
  updatedRoute, validateHello
} from './RelayProtocol';

interface RelayAuthFrame {
  type: string;
  v: number;
  mode: string;
  credential: string;
}

interface RelayControlFrame extends RelayHello, RelayAssignment {}

const CELL_TIMEOUT_MS = 25000;
const MAX_CELL_DIALS = 4;

export type SaveRelayRoute = (route: RelayRoute) => Promise<void>;

export class RelayWebSocketTransport implements Transport {
  readonly type: string = TransportType.RELAY;
  readonly relayHostId: string;
  private socket?: webSocket.WebSocket;
  private stop?: () => void;
  private started = false;
  private closed = false;
  private ready = false;
  private currentRoute: RelayRoute;
  private readonly credential: RelayDialCredential;
  private readonly saveRoute: SaveRelayRoute;
  private outerHello?: RelayHello;

  constructor(route: RelayRoute, credential: RelayDialCredential, saveRoute: SaveRelayRoute) {
    this.relayHostId = route.relayHostId;
    this.currentRoute = route;
    this.credential = credential;
    this.saveRoute = saveRoute;
  }

  get hello(): RelayHello | undefined {
    return this.outerHello;
  }

  async connect(listener: TransportListener, e2eeHello?: string): Promise<void> {
    if (this.started || this.closed || !e2eeHello || !validRelayRoute(this.currentRoute)) {
      throw new RelayError('protocol');
    }
    this.started = true;
    let queried = false;
    for (let attempt = 1; ; attempt++) {
      let next: RelayRoute;
      try {
        const moved = await this.dial(this.currentRoute.cellUrl, listener, e2eeHello);
        if (!moved) {
          return;
        }
        next = updatedRoute(this.currentRoute, moved);
      } catch (error) {
        if (this.closed || queried || attempt >= MAX_CELL_DIALS || !(error instanceof RelayError) ||
          (error.kind !== 'wrong_cell' && error.kind !== 'connect' && error.kind !== 'timeout' && error.kind !== 'draining')) {
          throw error as Error;
        }
        queried = true;
        if (this.credential.kind === 'resume') {
          try {
            next = await resolveRelayResume(this.currentRoute, this.credential.token, stop => {
              this.stop = stop;
            });
          } finally {
            this.stop = undefined;
          }
        } else {
          const assignment = await this.dial(this.currentRoute.directorUrl, listener);
          next = updatedRoute(this.currentRoute, assignment as RelayAssignment, true);
        }
      }
      if (this.closed) {
        throw new RelayError('connect');
      }
      if (attempt >= MAX_CELL_DIALS) {
        throw new RelayError('route');
      }
      if (next === this.currentRoute) {
        // A Director can confirm the existing assignment after a transient cell failure.
        await this.pauseBeforeRedial();
      } else {
        await this.saveRoute(next);
        this.currentRoute = next;
      }
    }
  }

  async send(frame: TransportFrame): Promise<void> {
    const socket = this.socket;
    if (!this.ready || !socket) {
      throw new RelayError('connect');
    }
    try {
      if (await socket.send(frame)) {
        return;
      }
    } catch (error) {
      throw new RelayError('connect', 0, networkCode(error as Error));
    }
    throw new RelayError('connect');
  }

  async close(): Promise<void> {
    this.closed = true;
    this.stop?.();
  }

  private async pauseBeforeRedial(): Promise<void> {
    await new Promise<void>(resolve => {
      const timer = setTimeout(resolve, 250 + Math.floor(Math.random() * 250));
      this.stop = () => {
        clearTimeout(timer);
        resolve();
      };
    });
    this.stop = undefined;
  }

  private dial(origin: string, listener: TransportListener, e2eeHello?: string): Promise<RelayAssignment | undefined> {
    if (this.closed) {
      return Promise.reject(new RelayError('connect'));
    }
    if (this.credential.expiresAt <= Date.now()) {
      return Promise.reject(relayCloseError(BAD_CREDENTIAL, this.credential.kind));
    }
    let nativeCode: number | undefined;
    const networkFailure = (closeCode?: number): RelayError =>
      new RelayError(e2eeHello ? 'connect' : 'director_connect', 0, nativeCode ?? closeCode, !e2eeHello);
    const socket = webSocket.createWebSocket();
    this.socket = socket;
    return new Promise<RelayAssignment | undefined>((resolve, reject) => {
      let grace = -1;
      let rejectedCode: number | undefined;
      let ready = false;
      const detach = (): void => {
        clearTimeout(grace);
        clearTimeout(deadline);
        this.socket = undefined;
        this.stop = undefined;
        this.ready = false;
        socket.off('open');
        socket.off('message');
        socket.off('error');
        socket.off('close');
        socket.close().catch(() => false);
      };
      const fail = (error: RelayError, code: number = 1006): void => {
        if (this.socket !== socket) {
          return;
        }
        detach();
        reject(error);
        if (ready && !this.closed) {
          if (code !== 4001 && code !== 4002 && code !== 4003) {
            listener.onError?.(error);
          }
          listener.onClose(code, error.kind);
        }
      };
      const waitForClose = (error?: Object): void => {
        nativeCode = networkCode(error) ?? nativeCode;
        if (grace === -1) {
          grace = setTimeout(() => fail(rejectedCode === undefined
            ? networkFailure() : relayCloseError(rejectedCode, this.credential.kind, '', !e2eeHello)), 250);
        }
      };
      const deadline = setTimeout(() => fail(new RelayError(e2eeHello ? 'timeout' : 'director_timeout')),
        e2eeHello ? CELL_TIMEOUT_MS : DIRECTOR_TIMEOUT_MS);
      this.stop = (): void => fail(networkFailure());
      const sendControl = (text: string): void => {
        socket.send(text).then(sent => {
          if (!sent) {
            waitForClose();
          }
        }).catch((error: Error) => waitForClose(error));
      };
      socket.on('open', error => {
        if (error?.code) {
          waitForClose(error);
        } else if (!ready && this.socket === socket) {
          const auth: RelayAuthFrame = { type: 'relay-auth', v: 1, mode: 'connect', credential: this.credential.token };
          sendControl(JSON.stringify(auth));
        }
      });
      socket.on('message', (error, frame) => {
        if (this.socket !== socket) {
          return;
        }
        if (error?.code) {
          waitForClose(error);
        } else if (ready) {
          listener.onFrame(frame);
        } else if (rejectedCode === undefined) {
          try {
            if (typeof frame !== 'string' || frame.length > 8192) {
              throw new RelayError(e2eeHello ? 'protocol' : 'route');
            }
            const control = JSON.parse(frame) as RelayControlFrame;
            if (control.type === 'relay-moved') {
              detach();
              resolve(control);
              return;
            }
            if (control.type === 'relay-hello' && control.ok === false && control.code !== undefined &&
              Number.isInteger(control.code) && control.code >= 4000 && control.code <= 4999) {
              rejectedCode = control.code;
              waitForClose();
              return;
            }
            if (!e2eeHello) {
              throw new RelayError('route');
            }
            validateHello(control, this.credential);
            clearTimeout(deadline);
            this.outerHello = control;
            ready = true;
            this.ready = true;
            if (!control.e2eeHelloForwarded) {
              sendControl(e2eeHello);
            }
            resolve(undefined);
          } catch (error) {
            fail(error instanceof RelayError ? error : new RelayError(e2eeHello ? 'protocol' : 'route'));
          }
        }
      });
      socket.on('error', error => waitForClose(error));
      socket.on('close', (failure, result) => {
        nativeCode = networkCode(failure) ?? nativeCode;
        const code = rejectedCode ?? result?.code ?? 1006;
        const error = relayCloseError(code, this.credential.kind, result?.reason, !e2eeHello);
        fail(error.kind === 'connect' ? networkFailure(code) : error, code);
      });
      const headers: Record<string, string> = {};
      if (e2eeHello) {
        headers['Authorization'] = 'Bearer ' + this.credential.token;
        headers['x-orca-e2ee-hello'] = toBase64Url(utf8(e2eeHello));
      }
      const endpoint = 'wss://' + origin.slice('https://'.length) + '/v1/connect/' + this.relayHostId;
      socket.connect(endpoint, { header: headers }).then(started => {
        if (!started) {
          waitForClose();
        }
      }).catch((error: Error) => waitForClose(error));
    });
  }
}
