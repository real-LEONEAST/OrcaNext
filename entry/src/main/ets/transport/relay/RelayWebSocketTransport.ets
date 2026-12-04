import { webSocket } from '@kit.NetworkKit';
import { toBase64Url, utf8 } from '../../protocol/Bytes';
import { RelayRoute, validRelayRoute } from '../../protocol/PairingOffer';
import { Transport, TransportFrame, TransportListener, TransportType } from '../Transport';
import { resolveRelayResume } from './RelayDirector';
import {
  BAD_CREDENTIAL, RelayAssignment, RelayDialCredential, RelayError, RelayHello, relayCloseError, updatedRoute, validateHello
} from './RelayProtocol';

interface RelayAuthFrame {
  type: string;
  v: number;
  mode: string;
  credential: string;
}

interface RelayControlFrame extends RelayHello, RelayAssignment {}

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
    if (this.credential.expiresAt <= Date.now()) {
      throw relayCloseError(BAD_CREDENTIAL, this.credential.kind);
    }
    this.started = true;
    let queried = false;
    for (let moves = 0; moves < 4; moves++) {
      let next: RelayRoute | undefined;
      try {
        const moved = await this.dial(this.currentRoute.cellUrl, listener, e2eeHello);
        if (!moved) {
          return;
        }
        next = updatedRoute(this.currentRoute, moved);
      } catch (error) {
        if (this.closed || queried || !(error instanceof RelayError) ||
          (error.kind !== 'route' && error.kind !== 'connect' && error.kind !== 'draining')) {
          throw error as Error;
        }
        queried = true;
        if (this.credential.kind === 'resume') {
          next = await resolveRelayResume(this.currentRoute, this.credential.token);
        } else {
          const moved = await this.dial(this.currentRoute.directorUrl, listener);
          next = updatedRoute(this.currentRoute, moved as RelayAssignment);
        }
      }
      if (this.closed) {
        throw new RelayError('connect');
      }
      await this.saveRoute(next);
      this.currentRoute = next;
    }
    throw new RelayError('route');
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
    } catch {
      // Native socket errors can include the request URL.
    }
    throw new RelayError('connect');
  }

  async close(): Promise<void> {
    this.closed = true;
    this.stop?.();
  }

  private dial(origin: string, listener: TransportListener, e2eeHello?: string): Promise<RelayAssignment | undefined> {
    if (this.closed) {
      return Promise.reject(new RelayError('connect'));
    }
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
          listener.onError?.(error);
          listener.onClose(code, error.kind);
        }
      };
      const waitForClose = (): void => {
        if (grace === -1) {
          grace = setTimeout(() => fail(relayCloseError(rejectedCode ?? 1006, this.credential.kind)), 250);
        }
      };
      const deadline = setTimeout(() => fail(new RelayError('connect')), e2eeHello ? 12000 : 5000);
      this.stop = (): void => fail(new RelayError('connect'));
      const sendControl = (text: string): void => {
        socket.send(text).then(sent => {
          if (!sent) {
            waitForClose();
          }
        }).catch(() => waitForClose());
      };
      socket.on('open', error => {
        if (error?.code) {
          waitForClose();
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
          waitForClose();
        } else if (ready) {
          listener.onFrame(frame);
        } else if (rejectedCode === undefined) {
          try {
            if (typeof frame !== 'string' || frame.length > 8192) {
              throw new RelayError('protocol');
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
              throw new RelayError('protocol');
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
          } catch {
            fail(new RelayError('protocol'));
          }
        }
      });
      socket.on('error', () => waitForClose());
      socket.on('close', (_error, result) => {
        const code = rejectedCode ?? result?.code ?? 1006;
        fail(relayCloseError(code, this.credential.kind, result?.reason), code);
      });
      const headers: Record<string, string> = { 'Authorization': 'Bearer ' + this.credential.token };
      if (e2eeHello) {
        headers['x-orca-e2ee-hello'] = toBase64Url(utf8(e2eeHello));
      }
      const endpoint = 'wss://' + origin.slice('https://'.length) + '/v1/connect/' + this.relayHostId;
      socket.connect(endpoint, { header: headers }).then(started => {
        if (!started) {
          waitForClose();
        }
      }).catch(() => waitForClose());
    });
  }
}
