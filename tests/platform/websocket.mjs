import WebSocket from 'ws';

export const relayNetwork = {};

export const connection = {
  NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1 },
  async getDefaultNet() { return { netId: 1 }; },
  async getNetCapabilities() { return { bearerTypes: [1] }; },
  createNetConnection() {
    return {
      register(done) { done(); },
      unregister(done) { done(); },
      on() {}
    };
  }
};

export const http = {
  RequestMethod: { POST: 'POST' },
  HttpDataType: { STRING: 'string' },
  createHttp() {
    return {
      async request(endpoint, options) {
        return relayNetwork.resolve(endpoint, options);
      },
      destroy() {}
    };
  }
};

export const webSocket = {
  createWebSocket() {
    const listeners = new Map();
    let socket;
    let peer;
    const emit = (type, ...args) => listeners.get(type)?.(...args);
    return {
      on(type, callback) { listeners.set(type, callback); },
      off(type) { listeners.delete(type); },
      async connect(endpoint, options) {
        if (endpoint.startsWith('wss://') && relayNetwork.dial) {
          queueMicrotask(() => {
            peer = relayNetwork.dial(endpoint, options, {
              send: frame => queueMicrotask(() => emit('message', null, frame)),
              close: (code, reason) => queueMicrotask(() => emit('close', null, { code, reason }))
            });
            emit('open', null, {});
          });
          return true;
        }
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
        if (peer) {
          peer.receive(frame);
          return Promise.resolve(true);
        }
        return new Promise((resolve, reject) => {
          socket.send(frame, error => error ? reject(error) : resolve(true));
        });
      },
      async close() { peer?.close?.(); socket?.close(); return true; }
    };
  }
};
