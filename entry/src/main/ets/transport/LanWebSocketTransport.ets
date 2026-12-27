import { webSocket } from '@kit.NetworkKit';
import { Transport, TransportFrame, TransportListener, TransportType } from './Transport';
import { networkCode } from './relay/RelayProtocol';

class LanSocketError extends Error implements Error {
  readonly code?: number;

  constructor(error?: Object) {
    super('LAN WebSocket failed');
    this.code = networkCode(error);
  }
}

export class LanWebSocketTransport implements Transport {
  readonly type: string = TransportType.LAN;
  private socket?: webSocket.WebSocket;
  private stop?: () => void;
  private opened = false;

  private readonly endpoint: string;

  constructor(endpoint: string) {
    this.endpoint = endpoint;
  }

  connect(listener: TransportListener): Promise<void> {
    if (this.socket) {
      return Promise.reject(new Error('WebSocket is already in use'));
    }
    const socket = webSocket.createWebSocket();
    this.socket = socket;
    return new Promise<void>((resolve, reject) => {
      const fail = (code: number, error?: Object): void => {
        if (this.socket !== socket) {
          return;
        }
        this.detach(socket);
        const failure = new LanSocketError(error);
        reject(failure);
        if (code === 1006) {
          listener.onError?.(failure);
        }
        listener.onClose(code, 'Closed');
      };
      const abort = (error?: Object): void => {
        if (this.socket === socket) {
          fail(1006, error);
          socket.close().catch(() => false);
        }
      };
      this.stop = () => fail(1000);
      socket.on('open', (error) => {
        if (error?.code) {
          abort(error);
        } else if (this.socket === socket) {
          this.opened = true;
          resolve();
        }
      });
      socket.on('message', (error, frame) => {
        if (error?.code) {
          abort(error);
        } else if (this.socket === socket && this.opened) {
          listener.onFrame(frame);
        }
      });
      socket.on('close', (error, result) => fail(result?.code ?? 1006, error));
      socket.on('error', error => abort(error));
      // LAN endpoints are reachable directly and should not use the system HTTP proxy.
      socket.connect(this.endpoint, { proxy: 'no-proxy' }).then((started: boolean) => {
        if (!started) {
          abort();
        }
      }).catch((error: Error) => abort(error));
    });
  }

  async send(frame: TransportFrame): Promise<void> {
    try {
      if (this.opened && this.socket && await this.socket.send(frame)) return;
    } catch (error) {
      throw new LanSocketError(error as Error);
    }
    throw new LanSocketError();
  }

  async close(): Promise<void> {
    const socket = this.socket;
    if (socket) {
      this.stop?.();
      await socket.close();
    }
  }

  private detach(socket: webSocket.WebSocket): void {
    this.socket = undefined;
    this.stop = undefined;
    this.opened = false;
    socket.off('open');
    socket.off('message');
    socket.off('close');
    socket.off('error');
  }
}
