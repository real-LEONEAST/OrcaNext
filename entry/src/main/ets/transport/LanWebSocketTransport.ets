import { webSocket } from '@kit.NetworkKit';
import { Transport, TransportFrame, TransportListener, TransportType } from './Transport';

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
      const fail = (code: number, reason: string): void => {
        if (this.socket !== socket) {
          return;
        }
        this.detach(socket);
        reject(new Error('WebSocket connection closed'));
        listener.onClose(code, reason);
        if (code === 1006) {
          listener.onError?.(new Error(reason));
        }
      };
      this.stop = () => fail(1000, 'Closed');
      socket.on('open', (error) => {
        if (error?.code) {
          fail(1006, 'WebSocket open failed');
        } else if (this.socket === socket) {
          this.opened = true;
          resolve();
        }
      });
      socket.on('message', (error, frame) => {
        if (error?.code) {
          fail(1006, 'WebSocket receive failed');
          socket.close().catch(() => false);
        } else if (this.socket === socket && this.opened) {
          listener.onFrame(frame);
        }
      });
      socket.on('close', (_error, result) => fail(result?.code ?? 1006, result?.reason ?? 'Closed'));
      socket.on('error', () => {
        fail(1006, 'WebSocket network error');
        socket.close().catch(() => false);
      });
      socket.connect(this.endpoint).then((started: boolean) => {
        if (!started) {
          fail(1006, 'WebSocket connection failed');
        }
      }).catch(() => fail(1006, 'WebSocket connection failed'));
    });
  }

  async send(frame: TransportFrame): Promise<void> {
    if (!this.opened || !this.socket || !await this.socket.send(frame)) {
      throw new Error('WebSocket send failed');
    }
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
