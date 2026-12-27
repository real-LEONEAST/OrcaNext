export enum TransportType {
  LAN = 'lan',
  RELAY = 'relay'
}

export type TransportPreference = 'auto' | 'lan' | 'relay';
export type NetworkClass = 'wifi' | 'cellular' | 'ethernet' | 'unknown';

export type TransportFrame = string | ArrayBuffer;

export interface TransportListener {
  onFrame: (frame: TransportFrame) => void;
  onClose: (code: number, reason: string) => void;
  onError?: (error: Error) => void;
}

export interface Transport {
  // 内置标识见 TransportType，扩展实现由装配方提供独立标识。
  readonly type: string;
  // Relay binds its inner E2EE handshake to this host and forwards the initial hello.
  readonly relayHostId?: string;

  // 调用时安装监听器。连接就绪后才能发送数据帧。
  connect(listener: TransportListener, e2eeHello?: string): Promise<void>;
  send(frame: TransportFrame): Promise<void>;
  close(): Promise<void>;
}
