// Optional, host-only adapter. This file is also used by the serial protocol tests.
import { constants, createPrivateKey, randomBytes, sign } from 'node:crypto';
import { lstatSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { isAbsolute, normalize } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const AUDIENCE = 'https://oauth-login.cloud.huawei.com/oauth2/v3/token';
const CLOUD = 'https://push-api.cloud.huawei.com';
const LEASE_MS = 7 * 24 * 60 * 60 * 1000;
const ROUTE_MS = 2 * 24 * 60 * 60 * 1000;
const NOTIFICATION_TTL = 86400;
const HINT = /^[A-Za-z0-9_-]{22}$/;
const MAX_DEVICES = 32;
const MAX_ROUTES = 256;
const bridges = new WeakMap();

function stringWithin(value, max) {
  return typeof value === 'string' && value.length > 0 && value.length <= max;
}

function tokenValid(token) {
  return stringWithin(token, 4096) && !/\s/.test(token);
}

function encode(value) {
  return Buffer.from(JSON.stringify(value)).toString('base64url');
}

export function createHuaweiSender({ projectId, serviceAccount, now = Date.now, endpoint = CLOUD }) {
  if (typeof projectId !== 'string' || !/^[0-9]{1,32}$/.test(projectId) || !stringWithin(serviceAccount?.key_id, 256) ||
      !stringWithin(serviceAccount?.sub_account, 256)) {
    throw new Error('Invalid Push Kit service account configuration');
  }
  const privateKey = createPrivateKey(serviceAccount.private_key.replace(/\\n/g, '\n'));
  if (privateKey.asymmetricKeyType !== 'rsa' || privateKey.asymmetricKeyDetails.modulusLength < 2048) {
    throw new Error('Push Kit requires an RSA service account key');
  }
  const url = new URL(`/v3/${projectId}/messages:send`, endpoint);
  let jwt = '';
  let expires = 0;
  function bearer() {
    const seconds = Math.floor(now() / 1000);
    if (!jwt || seconds >= expires - 60 || seconds < expires - 3600) {
      expires = seconds + 3600;
      const header = encode({ alg: 'PS256', typ: 'JWT', kid: serviceAccount.key_id });
      const claims = encode({ iss: serviceAccount.sub_account, aud: AUDIENCE, iat: seconds, exp: expires });
      const input = `${header}.${claims}`;
      const signature = sign('sha256', Buffer.from(input), {
        key: privateKey, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: constants.RSA_PSS_SALTLEN_DIGEST
      });
      jwt = `${input}.${signature.toString('base64url')}`;
    }
    return jwt;
  }

  return async (token, hint, test = false) => {
    const clickAction = hint ? { actionType: 0, data: { orcanextPush: hint } } : { actionType: 0 };
    const notification = {
      category: test ? 'MARKETING' : 'WORK', title: 'OrcaNext',
      body: test ? '这是一条离线通知测试。' : '有新的 Agent 活动，点此查看。',
      foregroundShow: test, clickAction,
      ...(hint ? { appMessageId: hint } : {})
    };
    try {
      const response = await fetch(url, {
        method: 'POST', signal: AbortSignal.timeout(6000), redirect: 'error',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${bearer()}`, 'push-type': '0' },
        body: JSON.stringify({
          payload: { notification }, target: { token: [token] },
          pushOptions: { testMessage: test, ttl: test ? 300 : NOTIFICATION_TTL }
        })
      });
      if (!response.ok) {
        await response.body?.cancel();
        return {
          outcome: response.status === 408 || response.status === 429 || response.status >= 500 ?
            'unreachable' : 'rejected', providerCode: String(response.status)
        };
      }
      const reply = await response.json();
      if (reply?.code === '80000000') return { outcome: 'accepted' };
      // Huawei may echo token lists in msg. Only forward a numeric service code.
      const code = reply?.code;
      return { outcome: 'rejected', providerCode: typeof code === 'string' && /^[0-9]{8}$/.test(code) ? code : undefined };
    } catch {
      return { outcome: 'unreachable' };
    }
  };
}

function loadState(filename) {
  try {
    const stat = lstatSync(filename);
    if (!stat.isFile() || stat.size > 8 * 1024 * 1024 || (process.platform !== 'win32' && (stat.mode & 0o077))) {
      throw new Error('Unsafe Push Kit state file');
    }
    const state = JSON.parse(readFileSync(filename, 'utf8'));
    if (state?.version !== 1 || !Array.isArray(state.registrations) || !Array.isArray(state.routes) ||
        state.registrations.length > MAX_DEVICES || state.routes.length > MAX_ROUTES ||
        !state.registrations.every(row => stringWithin(row?.deviceId, 256) && tokenValid(row.token) &&
          Number.isSafeInteger(row.expiresAt) && ['unverified', 'accepted', 'rejected', 'unreachable'].includes(row.outcome)) ||
        !state.routes.every(row => HINT.test(row?.hint) && stringWithin(row?.target?.worktreeId, 1024) &&
          Number.isSafeInteger(row.expiresAt) && Array.isArray(row.devices)) ||
        !(state.lastEvent === null || (stringWithin(state.lastEvent?.epoch, 128) &&
          Number.isSafeInteger(state.lastEvent?.sequence)))) {
      throw new Error('Unreadable Push Kit state');
    }
    return state;
  } catch (error) {
    if (error?.code === 'ENOENT') return { version: 1, registrations: [], routes: [], lastEvent: null };
    throw error;
  }
}

function persist(filename, state) {
  const temporary = `${filename}.${randomBytes(8).toString('hex')}.tmp`;
  try {
    writeFileSync(temporary, JSON.stringify(state), { mode: 0o600, flag: 'wx', flush: true });
    renameSync(temporary, filename);
  } finally {
    rmSync(temporary, { force: true });
  }
}

function eventTarget(event) {
  if (event.type !== 'notification' || event.source !== 'agent-task-complete' || event.desktopAllowed === false ||
      event.executionHost || (event.workspaceExecutionHostId && event.workspaceExecutionHostId !== 'local') ||
      !stringWithin(event.worktreeId, 1024) || !stringWithin(event.notificationEpoch, 128) ||
      !Number.isSafeInteger(event.notificationSeq) || event.notificationSeq < 1) return undefined;
  const paneKey = stringWithin(event.paneKey, 1024) ? event.paneKey : undefined;
  const sessionId = paneKey ? undefined : event.structuredOrigin?.sessionId;
  if (!paneKey && !stringWithin(sessionId, 320)) return undefined;
  return {
    worktreeId: event.worktreeId, paneKey, sessionId, epoch: event.notificationEpoch, sequence: event.notificationSeq,
    time: Number.isSafeInteger(event.emittedAt) && event.emittedAt > 0 ? event.emittedAt : undefined
  };
}

function routeDismissed(route, event) {
  const delivery = event.dismissedDelivery;
  if (delivery) {
    return route.target.epoch === delivery.notificationEpoch && route.target.sequence === delivery.notificationSeq;
  }
  return typeof event.notificationId === 'string' && route.notificationId === event.notificationId &&
    route.target.epoch === event.notificationEpoch;
}

export class HarmonyPushBridge {
  constructor({ mode, stateFile, isPairedMobile, send, now = Date.now }) {
    this.mode = mode;
    this.stateFile = stateFile;
    this.isPairedMobile = isPairedMobile;
    this.send = send;
    this.now = now;
    this.state = loadState(stateFile);
    // Detect an unusable state directory before advertising readiness to a phone.
    this.write(this.state);
    this.pending = [];
    this.drain = undefined;
    this.stopped = false;
    this.lastTests = new Map();
  }

  status(deviceId) {
    if (this.stopped || !this.isPairedMobile(deviceId)) return undefined;
    return this.mode === 'test' ? 'test-only' : 'ready';
  }

  async call(deviceId, request) {
    if (this.stopped || !this.isPairedMobile(deviceId)) return { ok: false, reason: 'denied' };
    try {
      switch (request.op) {
        case 'register': return this.register(deviceId, request.token);
        case 'unregister': return this.unregister(deviceId);
        case 'test': return await this.test(deviceId);
        case 'resolve': return this.resolve(deviceId, request.hint);
        default: return { ok: false, reason: 'invalid' };
      }
    } catch {
      return { ok: false, reason: 'storage' };
    }
  }

  registration(deviceId) {
    return this.state.registrations.find(row => row.deviceId === deviceId && row.expiresAt > this.now());
  }

  register(deviceId, token) {
    if (!tokenValid(token)) return { ok: false, reason: 'invalid' };
    const prior = this.registration(deviceId);
    const others = this.state.registrations.filter(row => row.deviceId !== deviceId && row.token !== token &&
      row.expiresAt > this.now() && this.isPairedMobile(row.deviceId));
    if (others.length >= MAX_DEVICES) return { ok: false, reason: 'capacity' };
    const outcome = prior?.token === token ? prior.outcome : 'unverified';
    const providerCode = prior?.token === token ? prior.providerCode : undefined;
    const expiresAt = this.now() + LEASE_MS;
    this.write({ ...this.state, registrations: [...others, { deviceId, token, expiresAt, outcome, providerCode }] });
    return { ok: true, outcome, providerCode };
  }

  unregister(deviceId) {
    const registrations = this.state.registrations.filter(row => row.deviceId !== deviceId);
    const routes = this.state.routes.map(row => ({ ...row, devices: row.devices.filter(id => id !== deviceId) }));
    this.write({ ...this.state, registrations, routes });
    return { ok: true };
  }

  resolve(deviceId, hint) {
    if (!HINT.test(hint) || !this.registration(deviceId)) return { ok: false, reason: 'missing' };
    const route = this.state.routes.find(row => row.hint === hint && row.expiresAt > this.now() && row.devices.includes(deviceId));
    return route ? { ok: true, target: route.target } : { ok: false, reason: 'missing' };
  }

  async test(deviceId) {
    const row = this.registration(deviceId);
    if (!row) return { ok: false, reason: 'unregistered' };
    const now = this.now();
    const previous = this.lastTests.get(deviceId) ?? -Infinity;
    if (now - previous < 30000) return { ok: false, reason: 'rate-limited' };
    this.lastTests = new Map([...this.lastTests].filter(([, time]) => now - time < 30000));
    this.lastTests.set(deviceId, now);
    const outcome = await this.send(row.token, undefined, true);
    this.recordOutcome(row, outcome);
    return { ok: outcome.outcome === 'accepted', ...outcome };
  }

  notice(event) {
    if (this.mode !== 'work' || this.stopped) return;
    try {
      if (event.type === 'dismiss') {
        const routes = this.state.routes.filter(route => !routeDismissed(route, event));
        if (routes.length !== this.state.routes.length) this.write({ ...this.state, routes });
        return;
      }
      const target = eventTarget(event);
      const last = this.state.lastEvent;
      if (!target || (last?.epoch === target.epoch && last.sequence >= target.sequence) || this.pending.length >= 64) return;
      const devices = this.state.registrations.filter(row => row.expiresAt > this.now() && this.isPairedMobile(row.deviceId))
        .map(row => row.deviceId);
      if (!devices.length) return;
      const hint = randomBytes(16).toString('base64url');
      const notificationId = stringWithin(event.notificationId, 2048) ? event.notificationId : undefined;
      const route = { hint, target, notificationId, devices, expiresAt: this.now() + ROUTE_MS };
      this.write({ ...this.state, routes: [...this.state.routes, route], lastEvent: { epoch: target.epoch, sequence: target.sequence } });
      this.pending.push(route);
      this.drain ??= this.deliver();
    } catch {
      console.warn('[OrcaNext Push] Could not save a notification');
    }
  }

  async deliver() {
    // Yield so drain ownership is installed before a fully dismissed batch can finish.
    await Promise.resolve();
    try {
      while (!this.stopped && this.pending.length) {
        const route = this.pending.shift();
        for (const deviceId of route.devices) {
          const row = this.registration(deviceId);
          if (!row || !this.canDeliver(row, route)) continue;
          let outcome = await this.send(row.token, route.hint);
          if (outcome.outcome === 'unreachable') {
            await delay(1500);
            if (!this.canDeliver(row, route)) continue;
            outcome = await this.send(row.token, route.hint);
          }
          this.recordOutcome(row, outcome);
        }
      }
    } catch {
      console.warn('[OrcaNext Push] Could not complete notification delivery');
    } finally {
      this.drain = undefined;
      if (!this.stopped && this.pending.length) this.drain = this.deliver();
    }
  }

  canDeliver(row, route) {
    return !this.stopped && route.expiresAt - ROUTE_MS + NOTIFICATION_TTL * 1000 > this.now() &&
      this.isPairedMobile(row.deviceId) && this.registration(row.deviceId)?.token === row.token &&
      this.state.routes.some(item => item.hint === route.hint && item.devices.includes(row.deviceId));
  }

  recordOutcome(row, outcome) {
    if (this.stopped || !this.isPairedMobile(row.deviceId)) return;
    const current = this.registration(row.deviceId);
    if (!current || row.token !== current.token ||
        (current.outcome === outcome.outcome && current.providerCode === outcome.providerCode)) return;
    const registrations = this.state.registrations.map(entry => entry === current ? { ...entry, ...outcome } : entry);
    this.write({ ...this.state, registrations });
  }

  write(next) {
    const now = this.now();
    const state = {
      ...next,
      registrations: next.registrations.filter(row => row.expiresAt > now && this.isPairedMobile(row.deviceId)),
      routes: next.routes.filter(row => row.expiresAt > now && row.devices.length).slice(-MAX_ROUTES)
    };
    persist(this.stateFile, state);
    this.state = state;
  }

  stop() {
    this.stopped = true;
    this.pending.length = 0;
  }
}

export function startHarmonyPush(runtime, isPairedMobile, env = process.env) {
  const path = env.ORCANEXT_HARMONY_PUSH_CONFIG;
  if (!path) return () => {};
  try {
    if (!isAbsolute(path)) throw new Error('Expected an absolute configuration file path');
    const config = JSON.parse(readFileSync(path, 'utf8'));
    const { mode, projectId, serviceAccountFile, stateFile } = config;
    if (!['test', 'work'].includes(mode) || !isAbsolute(serviceAccountFile) || !isAbsolute(stateFile) ||
        normalize(serviceAccountFile) === normalize(stateFile) || normalize(path) === normalize(stateFile)) {
      throw new Error('Invalid Push Kit configuration');
    }
    const serviceAccount = JSON.parse(readFileSync(serviceAccountFile, 'utf8'));
    const send = createHuaweiSender({ projectId, serviceAccount });
    const bridge = new HarmonyPushBridge({ mode, stateFile, isPairedMobile, send });
    bridges.set(runtime, bridge);
    const unsubscribe = runtime.onNotificationDispatched(event => bridge.notice(event));
    return () => {
      unsubscribe();
      bridge.stop();
      bridges.delete(runtime);
    };
  } catch {
    console.warn('[OrcaNext Push] Configuration or state could not be opened');
    bridges.set(runtime, null);
    return () => { bridges.delete(runtime); };
  }
}

export function harmonyPushStatus(runtime, deviceId) {
  const bridge = bridges.get(runtime);
  return bridge === undefined ? 'disabled' : bridge === null ? 'misconfigured' : bridge.status(deviceId);
}

export async function callHarmonyPush(runtime, deviceId, request) {
  const bridge = bridges.get(runtime);
  return bridge ? await bridge.call(deviceId, request) : { ok: false, reason: 'disabled' };
}
