import { url } from '@kit.ArkTS';
import type { HostSession } from '../session/HostSession';
import { BrowserEvent, BrowserFrame, readBrowserBridgeFrame, readBrowserFrame } from './BrowserProtocol';
import { RpcConnection, RpcError } from './RpcConnection';

const OPEN_TIMEOUT = 20000;
const CLEANUP_TIMEOUT = 8000;
const ACK_DELAY = 45;

interface BrowserTarget {
  worktree: string;
  page: string;
}

interface ScreencastParams extends BrowserTarget {
  format: string;
  quality: number;
  maxWidth: number;
  maxHeight: number;
  everyNthFrame: number;
  minFrameIntervalMs: number;
  frameAck: number;
  pagePrompts?: number;
}

interface CreateTabParams {
  worktree: string;
  url: string;
  waitForRegistration: boolean;
  activate: boolean;
  navigation: string;
}

interface CreateTabResult { browserPageId?: string }
interface TabListParams { worktree: string }
interface BrowserTabRaw {
  browserPageId?: string;
  url?: string;
  title?: string;
  active?: boolean;
  index?: number;
  loading?: boolean;
  canGoBack?: boolean;
  canGoForward?: boolean;
  certificateFailure?: Object | null;
  loadError?: Object | null;
  worktreeId?: string | null;
  profileId?: string;
  profileLabel?: string;
}
interface TabListResultRaw { tabs?: BrowserTabRaw[] }
interface TabCloseParams { worktree: string; page: string }
interface TabCloseResultRaw { closed?: boolean }
interface TabSwitchParams { worktree: string; page: string }
interface TabSwitchResultRaw { switched?: number; browserPageId?: string }
interface SubscriptionParams { subscriptionId: string }
interface Unsubscribed { unsubscribed?: boolean }
interface AckParams extends SubscriptionParams { seq: number }
interface NavigateParams extends BrowserTarget { url: string }
interface PointerParams extends BrowserTarget { x: number; y: number; button: string; fileChooserRefusal: number }
interface WheelParams extends BrowserTarget { x: number; y: number; dx: number; dy: number }
interface TextParams extends BrowserTarget { text?: string }
interface KeyParams extends BrowserTarget { key: string }
interface PromptParams { requestId: string; answer: string | BrowserCredentials | null }
interface PromptResult { result?: string }
interface NavigationResult { url?: string }

export interface BrowserCredentials { username: string; password: string }
export type BrowserNavigation = 'back' | 'forward' | 'reload' | 'stop';

export interface BrowserRemoteTab {
  browserPageId: string;
  url: string;
  title: string;
  active: boolean;
  index: number;
  loading: boolean;
  canGoBack: boolean;
  canGoForward: boolean;
  certificateFailure: boolean;
  loadError: boolean;
}

export interface BrowserTabListResult {
  supported: boolean;
  tabs: BrowserRemoteTab[];
}

export interface BrowserTabOpenResult {
  supported: boolean;
  browserPageId: string;
}

export interface BrowserTabCloseResult {
  supported: boolean;
  closed: boolean;
}

export interface BrowserTabActivateResult {
  supported: boolean;
  browserPageId: string;
}

const BROWSER_MISSING_METHOD_CODES: string[] = [
  'method_not_found', 'method_not_supported', 'unknown_method', 'unsupported', 'browser_unavailable', 'forbidden'
];

export function browserMethodUnavailable(error: Error): boolean {
  return error instanceof RpcError && BROWSER_MISSING_METHOD_CODES.includes(error.code);
}

function worktreeTarget(worktreeId: string): string {
  return worktreeId.startsWith('id:') ? worktreeId : 'id:' + worktreeId;
}

function parseRemoteTab(raw: BrowserTabRaw, fallbackIndex: number): BrowserRemoteTab | undefined {
  if (!raw || typeof raw.browserPageId !== 'string' || !raw.browserPageId) {
    return undefined;
  }
  const index = typeof raw.index === 'number' && Number.isFinite(raw.index) ? raw.index : fallbackIndex;
  return {
    browserPageId: raw.browserPageId,
    url: typeof raw.url === 'string' ? raw.url : '',
    title: typeof raw.title === 'string' ? raw.title : '',
    active: raw.active === true,
    index,
    loading: raw.loading === true,
    canGoBack: raw.canGoBack === true,
    canGoForward: raw.canGoForward === true,
    certificateFailure: !!raw.certificateFailure && typeof raw.certificateFailure === 'object',
    loadError: !!raw.loadError && typeof raw.loadError === 'object'
  };
}

export interface BrowserViewer {
  onEvent: (event: BrowserEvent) => void;
  onFrame: (frame: BrowserFrame) => void;
  onError: (error: Error) => void;
}

export function browserAddress(text: string): string {
  const input = text.trim();
  if (!input || input.length > 8192 || /[\s\x00-\x1f\x7f\\]/.test(input)) {
    return '';
  }
  if (input === 'about:blank') {
    return input;
  }
  if (/^[a-z][a-z0-9+.-]*:/i.test(input) && !/^https?:\/\//i.test(input) &&
    !/^(?:localhost|[\w-]+(?:\.[\w-]+)+):\d+(?:[/?#]|$)/i.test(input)) {
    return '';
  }
  try {
    const address = url.URL.parseURL(/^https?:\/\//i.test(input) ? input : 'https://' + input);
    return address.hostname && !address.username && !address.password ? address.href : '';
  } catch (_) {
    return '';
  }
}

// A host sends browser v1 binary frames on one lane per authenticated socket. A new view waits for the
// preceding subscription to retire, including a ready response arriving after the user left that view.
export class BrowserRpc {
  private readonly session: HostSession;
  private connection?: RpcConnection;
  private active?: BrowserCast;
  private retiring: Promise<void> = Promise.resolve();

  constructor(session: HostSession) {
    this.session = session;
  }

  async createTab(worktreeId: string, epoch: number, inputUrl: string = 'about:blank'): Promise<string> {
    if (!worktreeId) {
      throw new RpcError('browser_scope', 'Select a workspace first');
    }
    const address = browserAddress(inputUrl);
    if (!address) {
      throw new RpcError('browser_address', '请输入有效的 HTTP 或 HTTPS 地址。');
    }
    const connection = this.session.rpcAtEpoch(epoch);
    const params: CreateTabParams = {
      worktree: worktreeTarget(worktreeId), url: address, waitForRegistration: true, activate: true, navigation: 'caller'
    };
    const result = await connection.call('browser.tabCreate', params, 30000, false) as CreateTabResult | undefined;
    if (typeof result?.browserPageId !== 'string' || !result.browserPageId) {
      throw new RpcError('protocol', 'The host did not confirm a browser page id');
    }
    return result.browserPageId;
  }

  async listTabs(worktreeId: string, epoch: number): Promise<BrowserTabListResult> {
    if (!worktreeId) {
      return { supported: false, tabs: [] };
    }
    const connection = this.session.rpcAtEpoch(epoch);
    const params: TabListParams = { worktree: worktreeTarget(worktreeId) };
    try {
      const result = await connection.call('browser.tabList', params, 15000, false) as TabListResultRaw | undefined;
      if (!result || !Array.isArray(result.tabs)) {
        throw new RpcError('protocol', 'The host did not return a browser tab list');
      }
      const tabs: BrowserRemoteTab[] = [];
      for (let i = 0; i < result.tabs.length; i++) {
        const tab = parseRemoteTab(result.tabs[i], tabs.length);
        if (tab) {
          tabs.push(tab);
        }
      }
      return { supported: true, tabs };
    } catch (error) {
      if (browserMethodUnavailable(error as Error)) {
        return { supported: false, tabs: [] };
      }
      throw error as Error;
    }
  }

  async openTab(worktreeId: string, epoch: number, inputUrl: string): Promise<BrowserTabOpenResult> {
    if (!worktreeId) {
      throw new RpcError('browser_scope', 'Select a workspace first');
    }
    const address = browserAddress(inputUrl);
    if (!address || address === 'about:blank') {
      throw new RpcError('browser_address', '请输入有效的 HTTP 或 HTTPS 地址。');
    }
    try {
      const browserPageId = await this.createTab(worktreeId, epoch, address);
      return { supported: true, browserPageId };
    } catch (error) {
      if (browserMethodUnavailable(error as Error)) {
        return { supported: false, browserPageId: '' };
      }
      throw error as Error;
    }
  }

  async closeTab(worktreeId: string, page: string, epoch: number): Promise<BrowserTabCloseResult> {
    if (!worktreeId || !page) {
      throw new RpcError('browser_scope', 'Select a published browser page first');
    }
    const connection = this.session.rpcAtEpoch(epoch);
    const params: TabCloseParams = { worktree: worktreeTarget(worktreeId), page };
    try {
      const result = await connection.call('browser.tabClose', params, 15000, false) as TabCloseResultRaw | undefined;
      if (typeof result?.closed !== 'boolean') {
        throw new RpcError('protocol', 'The host did not confirm the browser tab close');
      }
      return { supported: true, closed: result.closed };
    } catch (error) {
      if (browserMethodUnavailable(error as Error)) {
        return { supported: false, closed: false };
      }
      throw error as Error;
    }
  }

  async activateTab(worktreeId: string, page: string, epoch: number): Promise<BrowserTabActivateResult> {
    if (!worktreeId || !page) {
      throw new RpcError('browser_scope', 'Select a published browser page first');
    }
    const connection = this.session.rpcAtEpoch(epoch);
    const params: TabSwitchParams = { worktree: worktreeTarget(worktreeId), page };
    try {
      const result = await connection.call('browser.tabSwitch', params, 15000, false) as TabSwitchResultRaw | undefined;
      const browserPageId = typeof result?.browserPageId === 'string' && result.browserPageId ? result.browserPageId : page;
      return { supported: true, browserPageId };
    } catch (error) {
      if (browserMethodUnavailable(error as Error)) {
        return { supported: false, browserPageId: '' };
      }
      throw error as Error;
    }
  }

  view(worktreeId: string, page: string, epoch: number, pagePrompts: boolean, viewer: BrowserViewer): BrowserCast {
    if (!worktreeId || !page) {
      throw new RpcError('browser_scope', 'Select a published browser page first');
    }
    const connection = this.session.rpcAtEpoch(epoch);
    if (this.connection !== connection) {
      this.active?.close();
      this.retiring = Promise.resolve();
      this.connection = connection;
    } else if (this.active) {
      const previous = this.active.close();
      this.retiring = this.retiring.then(() => previous);
    }
    const cast = new BrowserCast(connection, { worktree: worktreeTarget(worktreeId), page }, viewer, this.retiring, pagePrompts);
    this.active = cast;
    return cast;
  }
}

export class BrowserCast {
  private readonly connection: RpcConnection;
  private readonly target: BrowserTarget;
  private viewer?: BrowserViewer;
  private requestId?: string;
  private subscriptionId?: string;
  private stopBinary?: () => void;
  private openTimer = -1;
  private closing = false;
  private stopped = false;
  private readonly retired: Promise<void>;
  private finishRetirement?: () => void;
  private frameAck = false;
  private lastSeq = -1;
  private lastAck = -1;
  private ackInFlight = false;
  private ackFailures = 0;
  private ackTimer = -1;
  private dialog?: BrowserEvent;
  private prompt?: BrowserEvent;

  constructor(connection: RpcConnection, target: BrowserTarget, viewer: BrowserViewer, after: Promise<void>,
    pagePrompts: boolean) {
    this.connection = connection;
    this.target = target;
    this.viewer = viewer;
    this.retired = new Promise<void>(resolve => { this.finishRetirement = resolve; });
    this.start(after, pagePrompts);
  }

  private start(after: Promise<void>, pagePrompts: boolean): void {
    after.then(() => {
      if (this.stopped) {
        return;
      }
      const params: ScreencastParams = {
        worktree: this.target.worktree, page: this.target.page,
        format: 'jpeg', quality: 72, maxWidth: 1280, maxHeight: 960,
        everyNthFrame: 1, minFrameIntervalMs: 66, frameAck: 1, pagePrompts: pagePrompts ? 1 : undefined
      };
      this.requestId = this.connection.subscribe('browser.screencast', params, (value, error) => {
        this.receive(value as BrowserEvent | undefined, error);
      }, OPEN_TIMEOUT, false, true);
      this.stopBinary = this.connection.observeBinary(bytes => {
        if (this.ready) {
          this.receiveFrame(readBrowserFrame(bytes));
        }
      });
      // RPC stops its opener timer on the first event. Only ready authorizes the binary lane.
      this.openTimer = setTimeout(() => this.openTimedOut(), OPEN_TIMEOUT);
    }).catch((error: Error) => {
      this.fail(error);
      this.finish();
    });
  }

  get ready(): boolean {
    return !this.stopped && !!this.subscriptionId && this.connection.isOpen;
  }

  close(): Promise<void> {
    if (!this.stopped) {
      this.stopped = true;
      this.viewer = undefined;
      this.stopBinary?.();
      this.stopBinary = undefined;
      clearTimeout(this.ackTimer);
      this.dialog = undefined;
      this.prompt = undefined;
    }
    if (!this.requestId || !this.connection.isOpen) {
      this.finish();
    } else if (this.subscriptionId) {
      this.unsubscribe(this.subscriptionId);
    }
    return this.retired;
  }

  private openTimedOut(): void {
    this.fail(new RpcError('timeout', 'The desktop did not confirm the browser stream'));
    // With no handle to release, disconnect this socket so the host tears down ambiguous openers.
    this.finish();
    if (this.connection.isOpen) {
      this.connection.close();
    }
  }

  private receive(event?: BrowserEvent, error?: Error): void {
    if (error) {
      if (error instanceof RpcError && error.code === 'timeout' && !this.subscriptionId) {
        this.openTimedOut();
      } else {
        this.finishWithError(error);
      }
      return;
    }
    if (event?.type === 'end') {
      this.finishWithError(new RpcError('browser_ended', 'The desktop ended the browser stream'));
    } else if (event?.type === 'error') {
      const error = new RpcError('browser_error', event.message ?? 'The desktop could not stream this page');
      if (this.subscriptionId) {
        this.fail(error);
        this.close();
      } else {
        this.finishWithError(error);
      }
    } else if (event?.type === 'ready' && this.subscriptionId === undefined) {
      const id = event.subscriptionId;
      if (typeof id !== 'string' || !id) {
        this.openTimedOut();
        return;
      }
      clearTimeout(this.openTimer);
      this.subscriptionId = id;
      if (this.stopped) {
        this.unsubscribe(id);
      } else if (event.browserPageId !== this.target.page ||
        (typeof event.tab?.browserPageId === 'string' && event.tab.browserPageId !== this.target.page)) {
        this.fail(new RpcError('protocol', 'The desktop returned a different browser page'));
        this.close();
      } else {
        this.frameAck = event.frameAck === true;
        this.viewer?.onEvent(event);
      }
    } else if (this.ready && event) {
      if (event.type === 'event') {
        this.receiveFrame(readBrowserBridgeFrame(event));
      } else {
        if (event.type === 'dialog' && this.dialog && this.dialog.dialogType === event.dialogType &&
          this.dialog.message === event.message && this.dialog.origin === event.origin) {
          return;
        }
        if (event.type === 'dialog' || event.type === 'dialogClosed') {
          this.dialog = event.type === 'dialog' ? event : undefined;
        } else if (event.type === 'pagePrompt' && typeof event.request?.requestId === 'string') {
          if (this.prompt?.request?.requestId === event.request.requestId) {
            return;
          }
          this.prompt = event;
        } else if (event.type === 'pagePromptClosed' && this.prompt?.request?.requestId === event.requestId) {
          this.prompt = undefined;
        }
        this.viewer?.onEvent(event);
      }
    }
  }

  private fail(error: Error): void {
    const viewer = this.viewer;
    this.viewer = undefined;
    viewer?.onError(error);
  }

  private finishWithError(error: Error): void {
    const viewer = this.viewer;
    this.finish();
    viewer?.onError(error);
  }

  private finish(): void {
    this.stopped = true;
    this.viewer = undefined;
    this.dialog = undefined;
    this.prompt = undefined;
    this.stopBinary?.();
    this.stopBinary = undefined;
    clearTimeout(this.ackTimer);
    clearTimeout(this.openTimer);
    if (this.requestId) {
      this.connection.forget(this.requestId);
      this.requestId = undefined;
    }
    this.finishRetirement?.();
    this.finishRetirement = undefined;
  }

  private unsubscribe(subscriptionId: string): void {
    if (this.closing) {
      return;
    }
    this.closing = true;
    if (this.requestId) {
      this.connection.forget(this.requestId);
    }
    const params: SubscriptionParams = { subscriptionId };
    this.connection.call('browser.screencast.unsubscribe', params, CLEANUP_TIMEOUT, false).then(value => {
      if ((value as Unsubscribed | undefined)?.unsubscribed !== true && this.connection.isOpen) {
        this.connection.close();
      }
    }).catch(() => {
      // Closing the old socket is the fallback if the server cannot confirm ownership was released.
      if (this.connection.isOpen) {
        this.connection.close();
      }
    }).finally(() => this.finish());
  }

  private receiveFrame(frame?: BrowserFrame): void {
    if (!frame || frame.seq <= this.lastSeq) {
      return;
    }
    this.lastSeq = frame.seq;
    if (this.frameAck) {
      if (this.lastAck < 0 && !this.ackInFlight && this.ackTimer === -1) {
        this.flushAck();
      } else {
        this.scheduleAck();
      }
    }
    this.viewer?.onFrame(frame);
  }

  private scheduleAck(): void {
    if (this.ackTimer === -1 && !this.ackInFlight && this.ready && this.lastAck < this.lastSeq) {
      this.ackTimer = setTimeout(() => this.flushAck(), ACK_DELAY * (1 + this.ackFailures));
    }
  }

  private flushAck(): void {
    this.ackTimer = -1;
    const id = this.subscriptionId;
    const seq = this.lastSeq;
    if (!id || !this.ready) {
      return;
    }
    this.ackInFlight = true;
    const params: AckParams = { subscriptionId: id, seq };
    this.connection.call('browser.screencast.ack', params, 4000, false).then(() => {
      this.lastAck = seq;
      this.ackFailures = 0;
    }).catch(() => {
      if (++this.ackFailures >= 3 && this.ready) {
        this.fail(new RpcError('browser_credit', 'The desktop did not acknowledge frame credit'));
        this.close();
      }
    }).finally(() => {
      this.ackInFlight = false;
      this.scheduleAck();
    });
  }

  private call(method: string, params: Object): Promise<Object | undefined> {
    if (!this.ready) {
      return Promise.reject(new RpcError('disconnected', 'Open the browser stream first'));
    }
    return this.connection.call(method, params, 15000, false);
  }

  async navigate(input: string): Promise<string> {
    const address = browserAddress(input);
    if (!address) {
      throw new RpcError('browser_address', '请输入有效的 HTTP 或 HTTPS 地址。');
    }
    const params: NavigateParams = { worktree: this.target.worktree, page: this.target.page, url: address };
    const result = await this.call('browser.goto', params) as NavigationResult | undefined;
    return typeof result?.url === 'string' ? result.url : address;
  }

  navigation(action: BrowserNavigation): Promise<Object | undefined> {
    return this.call('browser.' + action, this.target);
  }

  click(x: number, y: number): Promise<Object | undefined> {
    const params: PointerParams = { worktree: this.target.worktree, page: this.target.page, x, y,
      button: 'left', fileChooserRefusal: 1 };
    return this.call('browser.mouseClick', params);
  }

  scroll(x: number, y: number, dx: number, dy: number): Promise<Object | undefined> {
    const params: WheelParams = { worktree: this.target.worktree, page: this.target.page, x, y, dx, dy };
    return this.call('browser.mouseWheel', params);
  }

  insert(text: string): Promise<Object | undefined> {
    const params: TextParams = { worktree: this.target.worktree, page: this.target.page, text };
    return this.call('browser.keyboardInsertText', params);
  }

  keypress(key: string): Promise<Object | undefined> {
    const params: KeyParams = { worktree: this.target.worktree, page: this.target.page, key };
    return this.call('browser.keypress', params);
  }

  answerDialog(dialog: BrowserEvent, accept: boolean, text?: string): Promise<Object | undefined> {
    if (dialog !== this.dialog) {
      return Promise.reject(new RpcError('browser_prompt', 'The browser dialog changed'));
    }
    const params: TextParams = { worktree: this.target.worktree, page: this.target.page, text };
    return this.call(accept ? 'browser.dialogAccept' : 'browser.dialogDismiss', accept ? params : this.target);
  }

  async answerPrompt(prompt: BrowserEvent, answer: string | BrowserCredentials | null): Promise<void> {
    const request = prompt.request;
    if (prompt !== this.prompt || !request) {
      throw new RpcError('browser_prompt', 'The browser prompt changed');
    }
    if (answer !== null && !(request.kind === 'site-permission' && (answer === 'allow' || answer === 'block')) &&
      !(request.kind === 'http-auth' && typeof answer === 'object')) {
      throw new RpcError('browser_prompt', 'The answer does not match the browser prompt');
    }
    const params: PromptParams = { requestId: request.requestId, answer };
    const result = await this.call('browser.pagePromptAnswer', params) as PromptResult | undefined;
    if (result?.result !== 'answered') {
      throw new RpcError('browser_prompt', 'The desktop did not accept the answer');
    }
  }
}
