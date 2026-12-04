import WebSocket from 'ws';

export const webSocket = {
  createWebSocket() {
    const listeners = new Map();
    let socket;
    const emit = (type, ...args) => listeners.get(type)?.(...args);
    return {
      on(type, callback) { listeners.set(type, callback); },
      off(type) { listeners.delete(type); },
      async connect(endpoint, options) {
        if (options?.proxy !== 'no-proxy') throw new Error('LAN WebSocket must bypass the system HTTP proxy');
        socket = new WebSocket(endpoint);
        socket.on('open', () => emit('open', null, {}));
        socket.on('message', (frame, binary) => emit('message', null, binary
          ? Uint8Array.from(frame).buffer
          : frame.toString('utf8')));
        socket.on('error', error => emit('error', error));
        socket.on('close', (code, reason) => emit('close', null, { code, reason: reason.toString() }));
        return true;
      },
      send(frame) {
        return new Promise((resolve, reject) => {
          socket.send(frame, error => error ? reject(error) : resolve(true));
        });
      },
      async close() { socket?.close(); return true; }
    };
  }
};
