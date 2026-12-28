import { KeyCode } from '@kit.InputKit';
import { preferences } from '@kit.ArkData';
import { DEFAULT_KEYS, isTerminalReply, keyBytes, parseKeys } from './models/TerminalKeys';
import { webview } from '@kit.ArkWeb';
import { OrcaClientService } from '../app/OrcaClientService';
import { VisibleTail } from '../app/ViewedActivity';
import { RuntimeRpc, TerminalEvent, TerminalSendParams } from '../rpc/RuntimeRpc';
import { BINARY_TERMINAL, TerminalViewport, terminalViewport } from '../rpc/TerminalStream';
import { SessionSubscription } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { RADIUS } from './theme/Theme';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { localized, localizedArgs } from './models/Localized';
import { FollowTail, isUserScroll } from './models/FollowTail';
import { Drafts } from './models/DetailState';
import { friendlyError } from './models/Presentation';
import { InputPause, TerminalComposition, TerminalInputQueue } from './models/TerminalInput';
import { TerminalBuffer } from './models/TerminalBuffer';

const MAX_TERMINAL_LINES = 1500;

interface OutputLine {
  start: number;
  text: string;
}

class TerminalBridge {
  viewportChanged: (cols: number, rows: number) => void = () => {};
  replyReceived: (epoch: number, text: string) => void = () => {};
  modeChanged: (epoch: number, application: boolean) => void = () => {};
  renderFailed: () => void = () => {};
  outputApplied: (epoch: number, units: number) => void = () => {};
  frameReady: (epoch: number, version: number) => void = () => {};

  painted(epoch: number, version: number): void {
    this.frameReady(epoch, version);
  }

  scrolled: () => void = () => {};

  history(): void {
    this.scrolled();
  }

  viewport(cols: number, rows: number): void {
    this.viewportChanged(cols, rows);
  }

  reply(epoch: number, text: string): void {
    if (isTerminalReply(text)) {
      this.replyReceived(epoch, text);
    }
  }

  cursorMode(epoch: number, application: boolean): void {
    this.modeChanged(epoch, application === true);
  }

  failed(): void {
    this.renderFailed();
  }

  applied(epoch: number, units: number): void {
    this.outputApplied(epoch, units);
  }
}

@Component
struct TerminalOutput {
  @ObjectLink line: DataRow<OutputLine>;
  @Prop fontSize: number = 14;

  build() {
    Text(this.line.value.text || ' ').width('100%').fontFamily('monospace').fontSize(this.fontSize)
      .fontColor($r('app.color.orca_console_text')).lineHeight(this.fontSize + 6)
      .copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_ALL)
  }
}

@Component
export struct TerminalPane {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  terminal: string = '';
  onVisibleTail?: (info: VisibleTail) => void;
  private contentVersion = 0;
  private webFollowing = true;
  private frameAvailable = false;
  @Prop @Watch('syncConnection') online: boolean = false;
  @Prop @Watch('syncConnection') connectionEpoch: number = 0;
  drafts?: Drafts;
  @State private outputCount: number = 0;
  private readonly output = new KeyedDataSource<OutputLine>(row => row.start.toString(),
    (left, right) => left.text === right.text);
  @State @Watch('saveDraft') private draft: string = '';
  @State private pending: boolean = false;
  @State private ready: boolean = false;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private pauseReason: InputPause = InputPause.None;
  @State private fontSize: number = 14;
  @State private showWeb: boolean = false;
  @State private fitProblem: string = '';
  @State private dimensions: string = '';
  private readonly buffer = new TerminalBuffer(MAX_TERMINAL_LINES);
  private readonly scroller = new Scroller();
  private stream?: SessionSubscription;
  private visible = false;
  private activeEpoch = 0;
  private generation = 0;
  private readonly tail = new FollowTail();
  @State private follow: boolean = true;
  private readonly browser = new webview.WebviewController();
  private readonly bridge = new TerminalBridge();
  private renderTail: Promise<void> = Promise.resolve();
  private readonly inputQueue = new TerminalInputQueue((reason: InputPause) => {
    this.pending = false;
    this.pauseReason = reason;
    this.resetComposition();
  });
  private viewportTail: Promise<void> = Promise.resolve();
  private viewport?: TerminalViewport;
  private initialViewport?: TerminalViewport;
  private subscribed = false;
  private hasSnapshot = false;
  private webFailed = false;
  private streamToken = '';
  private viewportTimer = -1;
  private viewTimer = -1;
  private creditTimer = -1;
  private credit = 0;
  private openIntentPending = true;
  private applicationCursor = false;
  private unacknowledged = 0;
  private composition = new TerminalComposition();
  @State private directText: string = this.composition.seed;
  @State private composing: boolean = false;
  private prefs?: preferences.Preferences;
  @State private direct: boolean = false;
  @State private editing: boolean = false;
  @StorageLink('orcaTerminalKeys') private keyLayout: string = '';
  @State private keyDraft: string = '';
  @State private keyError: string = '';

  private draftRevision = 0;

  aboutToAppear(): void {
    this.draftRevision = this.drafts?.revision(this.hostId) ?? 0;
    this.draft = this.drafts?.terminal(this.hostId, this.terminal) ?? '';
    this.visible = true;
    this.openIntentPending = true;
    this.bridge.viewportChanged = (cols, rows) => this.measure(cols, rows);
    this.bridge.replyReceived = (epoch, text) => {
      if (epoch === this.generation && this.showWeb && this.hasSnapshot) {
        this.queueInput(text, true);
      }
    };
    this.bridge.modeChanged = (epoch, application) => {
      if (epoch === this.generation && this.showWeb) {
        this.applicationCursor = application;
        if (this.hasSnapshot) {
          this.ready = true;
          this.loading = false;
        }
      }
    };
    this.bridge.renderFailed = () => this.rendererLost();
    this.bridge.scrolled = () => this.pauseWeb();
    this.bridge.frameReady = (epoch, version) => {
      if (epoch === this.generation && this.showWeb && this.ready && this.hasSnapshot && version === this.contentVersion) {
        this.reportTail(this.webFollowing);
      }
    };
    try {
      this.prefs = preferences.getPreferencesSync(this.getUIContext().getHostContext()!, { name: 'terminal-keys' });
      if (!this.keyLayout) {
        const stored = this.prefs.getSync('keys', DEFAULT_KEYS);
        const keys = typeof stored === 'string' ? parseKeys(stored) : [];
        this.keyLayout = keys.length ? keys.join(' ') : DEFAULT_KEYS;
      }
    } catch (_) {
      this.prefs = undefined;
    }
    this.bridge.outputApplied = (epoch, units) => this.creditOutput(epoch, units);
    this.syncConnection();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopStream();
    this.tail.cancel();
  }

  private saveDraft(): void {
    if (this.visible) {
      this.drafts?.saveTerminal(this.hostId, this.terminal, this.draft, this.draftRevision);
    }
  }

  private reportTail(atTail: boolean): void {
    this.onVisibleTail?.({ sessionId: this.terminal, connectionEpoch: this.activeEpoch,
      contentVersion: this.contentVersion, atTail: atTail && this.frameAvailable && this.visible && this.online && !this.problem &&
        this.activeEpoch === this.connectionEpoch });
  }

  private pauseWeb(): void {
    this.webFollowing = false;
    this.reportTail(false);
  }

  private stopStream(): void {
    this.tail.cancel();
    this.frameAvailable = false;
    this.reportTail(false);
    this.generation++;
    this.applicationCursor = false;
    this.unacknowledged = 0;
    this.inputQueue.disconnect();
    this.resetComposition();
    this.direct = false;
    this.pending = false;
    this.viewportTail = Promise.resolve();
    clearTimeout(this.viewportTimer);
    clearTimeout(this.creditTimer);
    clearTimeout(this.viewTimer);
    this.streamToken = '';
    this.credit = 0;
    this.creditTimer = -1;
    this.subscribed = false;
    this.hasSnapshot = false;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private syncConnection(): void {
    if (this.visible && this.online) {
      if (this.connectionEpoch !== 0 && this.activeEpoch !== this.connectionEpoch) {
        this.activeEpoch = this.connectionEpoch;
        this.load();
      }
    } else {
      this.activeEpoch = 0;
      this.stopStream();
      this.loading = false;
      this.ready = false;
    }
  }

  private async load(): Promise<void> {
    this.stopStream();
    const generation = this.generation;
    this.buffer.replace([]);
    this.loading = true;
    this.ready = false;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const status = await rpc.status().catch(() => undefined);
      if (generation !== this.generation) {
        return;
      }
      if (!this.webFailed && status?.capabilities?.includes(BINARY_TERMINAL)) {
        this.showWeb = true;
        if (this.viewport) {
          this.startFittedStream(rpc, this.viewport);
        } else {
          this.viewTimer = setTimeout(() => this.failWeb(), 4500);
        }
      } else {
        this.showWeb = false;
        this.viewport = undefined;
        await this.loadText(rpc, generation);
      }
    } catch (error) {
      if (generation === this.generation) {
        this.receive(undefined, error as Error);
      }
    }
  }

  private async loadText(rpc: RuntimeRpc, generation: number): Promise<void> {
    let received = false;
    try {
      const userIntent = this.openIntentPending;
      this.stream = rpc.subscribeTerminal(this.terminal, (event, error) => {
        if (generation === this.generation) {
          received = this.receive(event, error) || received;
        }
      }, userIntent);
      this.openIntentPending = false;
      const result = await rpc.readTerminal({ terminal: this.terminal, limit: MAX_TERMINAL_LINES });
      if (generation === this.generation && !received) {
        this.buffer.replace(result.terminal.tail);
        this.renderOutput();
      }
    } catch (error) {
      if (generation === this.generation && !received && !this.problem) {
        this.problem = friendlyError(error as Error, localized($r('app.string.term_read_failed')));
      }
    } finally {
      if (generation === this.generation) {
        this.loading = false;
      }
    }
  }

  private rendererLost(): void {
    if (this.visible && this.showWeb) {
      this.stopStream();
      this.viewport = undefined;
      this.showWeb = false;
      this.webFailed = true;
      this.fitProblem = localized($r('app.string.term_fit_unavailable'));
      if (this.online) {
        this.load();
      }
    }
  }

  private failWeb(): void {
    if (!this.visible || !this.showWeb || !this.online || this.subscribed) {
      return;
    }
    this.rendererLost();
  }

  private startFittedStream(rpc: RuntimeRpc, viewport: TerminalViewport): void {
    if (this.subscribed) {
      return;
    }
    const generation = this.generation;
    this.subscribed = true;
    this.initialViewport = viewport;
    clearTimeout(this.viewTimer);
    const userIntent = this.openIntentPending;
    this.stream = rpc.subscribeFittedTerminal(this.terminal, viewport, (event, error) => {
      if (generation === this.generation) {
        this.receiveFitted(event, error);
      }
    }, userIntent);
    this.openIntentPending = false;
  }

  private receiveFitted(event?: TerminalEvent, error?: Error): void {
    if (error || event?.type === 'end') {
      this.stopStream();
      this.receive(undefined, error ?? new Error('Terminal stream ended'));
      this.loading = false;
      return;
    }
    if (event?.type === 'subscribed') {
      this.streamToken = event.streamToken ?? '';
      if (event.streamId === null) {
        this.renderWebReset(event);
      }
    } else if (event?.type === 'scrollback') {
      this.renderWebReset(event);
    } else if (event?.type === 'data' && event.chunk) {
      if (this.streamToken) {
        this.unacknowledged += event.chunk.length;
      }
      this.runWeb('write(' + this.generation.toString() + ',' + JSON.stringify(event.chunk) + ',' +
        (this.streamToken ? 'true' : 'false') + ')', true);
    } else if (event?.type === 'resized' && event.cols && event.rows) {
      this.dimensions = event.cols.toString() + ' × ' + event.rows.toString();
      this.runWeb('resize(' + this.generation.toString() + ',' + JSON.stringify(terminalViewport(event.cols, event.rows)) + ')');
    }
  }

  private renderWebReset(event: TerminalEvent): void {
    const size = event.cols && event.rows ? terminalViewport(event.cols, event.rows) : this.initialViewport ?? this.viewport;
    this.initialViewport = undefined;
    this.dimensions = size ? size.cols.toString() + ' × ' + size.rows.toString() : '';
    const text = event.serialized ?? (event.lines ?? []).join('\r\n');
    this.webFollowing = true;
    this.frameAvailable = false;
    this.reportTail(false);
    this.runWeb('reset(' + this.generation.toString() + ',' + JSON.stringify(size ?? null) + ',' +
      JSON.stringify(text) + ')', !!text);
    // The renderer reports its cursor mode after the snapshot has actually been parsed.
    this.hasSnapshot = true;
    this.ready = false;
    this.problem = '';
    if (this.viewport && size && (this.viewport.cols !== size.cols || this.viewport.rows !== size.rows)) {
      this.refreshViewport(this.viewport);
    }
  }

  private runWeb(call: string, output: boolean = false): void {
    const generation = this.generation;
    if (output) {
      this.frameAvailable = true;
      this.contentVersion++;
      this.reportTail(false);
    }
    // xterm reset/write return the renderer's promise. A handle, resize or cursor-mode event alone isn't a frame.
    const painted = output || call === 'bottom()' ?
      '.then(() => requestAnimationFrame(() => window.terminalNative?.painted(' +
        generation.toString() + ',' + this.contentVersion.toString() + ')))' : '';
    this.renderTail = this.renderTail.then(async () => {
      if (this.visible && this.showWeb && this.generation === generation) {
        await this.browser.runJavaScript('void window.orcaTerminal.' + call + painted);
      }
    }).catch(() => {
      if (this.visible && this.generation === generation) {
        this.rendererLost();
      }
    });
  }

  private measure(cols: number, rows: number): void {
    if (!this.visible || !this.showWeb ||
      !Number.isInteger(cols) || !Number.isInteger(rows) || cols < 1 || rows < 1) {
      return;
    }
    const next = terminalViewport(cols, rows);
    const previous = this.viewport;
    if (this.subscribed && next.cols === previous?.cols && next.rows === previous?.rows) {
      return;
    }
    this.viewport = next;
    if (!this.online) {
      return;
    }
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (!this.subscribed && this.loading) {
        this.startFittedStream(rpc, next);
      } else if (this.subscribed) {
        this.refreshViewport(next);
      }
    } catch (_) {
      this.fitProblem = localized($r('app.string.term_size_sync_failed'));
    }
  }

  private refreshViewport(view: TerminalViewport): void {
    clearTimeout(this.viewportTimer);
    this.viewportTimer = setTimeout(() => this.fitViewport(view), 150);
  }

  private fitViewport(automatic?: TerminalViewport): void {
    if (!automatic) {
      clearTimeout(this.viewportTimer);
    }
    const epoch = this.generation;
    // Serialize automatic updates and manual fits. Skip superseded keyboard frames.
    this.viewportTail = this.viewportTail.then(async () => {
      const view = this.viewport;
      if (!view || epoch !== this.generation || !this.hasSnapshot || !this.online || (automatic && automatic !== view)) {
        return;
      }
      let problem = '';
      try {
        const rpc = this.service!.rpcFor(this.hostId);
        if (automatic) {
          const result = await rpc.updateTerminalViewport(this.terminal, view);
          problem = result.applied ? '' : localized($r('app.string.term_size_kept'));
        } else {
          await rpc.fitTerminalViewport(this.terminal, view);
        }
      } catch (error) {
        problem = automatic ? localized($r('app.string.term_size_unconfirmed')) :
          friendlyError(error as Error, localized($r('app.string.term_size_apply_failed')));
      }
      if (epoch === this.generation && view === this.viewport) {
        this.fitProblem = problem;
      }
    });
  }

  private creditOutput(epoch: number, units: number): void {
    if (epoch !== this.generation || !this.streamToken || !this.online || !Number.isInteger(units) || units < 1) {
      return;
    }
    if (units > this.unacknowledged) {
      return;
    }
    this.unacknowledged -= units;
    this.credit += units;
    if (this.creditTimer !== -1) {
      return;
    }
    this.creditTimer = setTimeout(async () => {
      this.creditTimer = -1;
      const credit = this.credit;
      this.credit = 0;
      if (epoch !== this.generation || !this.online) {
        return;
      }
      try {
        await this.service!.rpcFor(this.hostId).acknowledgeTerminalOutput(this.streamToken, credit);
      } catch (_) {
        if (epoch === this.generation) {
          this.receiveFitted(undefined, new Error('Terminal output acknowledgement was lost'));
        }
      }
    }, 32);
  }

  private queueInput(text: string, queryReply: boolean = false, enter: boolean = false): void {
    if (!this.ready || !this.visible || !this.online || !text.length || this.pauseReason !== InputPause.None) {
      return;
    }
    if (enter) {
      this.pending = true;
    }
    this.inputQueue.enqueue(text.length, async (): Promise<boolean | undefined> => {
      if (!this.visible || !this.online || !this.ready) {
        return undefined;
      }
      const input: TerminalSendParams = text === '\u0003' && !enter ? { terminal: this.terminal, interrupt: true } :
        { terminal: this.terminal, text, enter: enter || undefined, inputKind: queryReply ? 'query-reply' : undefined };
      const rpc = this.service!.rpcFor(this.hostId);
      const result = this.showWeb ? await rpc.sendFittedTerminal(input) : await rpc.sendTerminal(input);
      return result?.send?.accepted;
    }, () => {
      if (enter) {
        this.pending = false;
        if (this.draft === text) {
          this.draft = '';
        }
        if (!this.showWeb) {
          this.scheduleBottom();
        }
      }
    });
  }

  private receive(event?: TerminalEvent, error?: Error): boolean {
    if (error || event?.type === 'end') {
      this.reportTail(false);
      this.problem = error ? friendlyError(error, localized($r('app.string.term_sync_failed'))) : localized($r('app.string.term_closed'));
      this.ready = false;
      return false;
    }
    if ((event?.type === 'scrollback' || event?.type === 'subscribed') && event.lines) {
      this.buffer.replace(event.lines);
    } else if (event?.type === 'data' && event.chunk) {
      this.buffer.append(event.chunk);
    } else {
      return false;
    }
    this.ready = true;
    this.problem = '';
    this.loading = false;
    this.renderOutput();
    return true;
  }

  private renderOutput(): void {
    const first = this.buffer.firstLine;
    const lines = this.buffer.lines().map((text: string, index: number): OutputLine => ({ start: first + index, text }));
    this.output.replace(lines);
    this.outputCount = lines.length;
    this.frameAvailable = lines.some(line => !!line.text.trim());
    if (this.frameAvailable) {
      this.contentVersion++;
    }
    this.reportTail(false);
    this.scheduleBottom();
  }

  private scheduleBottom(): void {
    this.tail.schedule(() => {
      if (this.visible) {
        this.scroller.scrollEdge(Edge.Bottom, { velocity: 2300 });
        this.reportTail(this.outputCount > 0 && this.follow && this.scroller.isAtEnd());
      }
    });
  }

  private bottom(): void {
    this.tail.resume();
    this.follow = true;
    this.scheduleBottom();
  }

  private directKey(event: KeyEvent): boolean {
    if (this.composing || event.type !== KeyType.Down) {
      return false;
    }
    let key = '';
    switch (event.keyCode) {
      case KeyCode.KEYCODE_DPAD_UP: key = '↑'; break;
      case KeyCode.KEYCODE_DPAD_DOWN: key = '↓'; break;
      case KeyCode.KEYCODE_DPAD_LEFT: key = '←'; break;
      case KeyCode.KEYCODE_DPAD_RIGHT: key = '→'; break;
      case KeyCode.KEYCODE_ESCAPE: key = 'Esc'; break;
      case KeyCode.KEYCODE_TAB: key = event.getModifierKeyState?.(['shift']) ? 'Shift+Tab' : 'Tab'; break;
      case KeyCode.KEYCODE_DEL: key = 'Backspace'; break;
      case KeyCode.KEYCODE_FORWARD_DEL: key = 'Del'; break;
      default:
        if (event.keyCode >= KeyCode.KEYCODE_A && event.keyCode <= KeyCode.KEYCODE_Z &&
          event.getModifierKeyState?.(['ctrl'])) {
          key = 'Ctrl+' + String.fromCharCode(65 + event.keyCode - KeyCode.KEYCODE_A);
        }
    }
    if (!key) {
      return false;
    }
    this.queueInput(keyBytes(key, this.applicationCursor));
    return true;
  }

  private resetComposition(): void {
    this.composition = new TerminalComposition();
    this.directText = this.composition.seed;
    this.composing = false;
  }

  private directChange(value: string, preview?: PreviewText): void {
    if (!this.direct || this.pauseReason !== InputPause.None) {
      return;
    }
    const bytes = this.composition.change(value, preview?.value ?? '');
    this.composing = this.composition.composing;
    this.directText = this.composition.seed;
    if (bytes) {
      this.queueInput(bytes);
    }
  }

  private send(): void {
    if (!this.pending && this.draft.trim()) {
      this.queueInput(this.draft, false, true);
    }
  }

  private async saveKeys(): Promise<void> {
    const keys = parseKeys(this.keyDraft);
    if (!keys.length) {
      this.keyError = localized($r('app.string.term_keys_invalid'));
      return;
    }
    try {
      this.prefs!.putSync('keys', keys.join(' '));
      await this.prefs!.flush();
      this.keyLayout = keys.join(' ');
      this.editing = false;
    } catch (_) {
      this.keyError = localized($r('app.string.term_keys_failed'));
    }
  }

  private changeFont(size: number): void {
    this.fontSize = size;
    if (this.showWeb) {
      this.runWeb('setFont(' + size.toString() + ')');
    }
  }

  @Builder
  shortcut(title: string) {
    Button(title, { type: ButtonType.Normal }).constraintSize({ minHeight: 44 }).fontSize(12).fontFamily('monospace')
      .padding({ left: 8, right: 8 }).borderRadius(RADIUS.tile).fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
      .accessibilityText(localizedArgs($r('app.string.term_send_key'), title))
      .enabled(this.online && this.ready && !this.pending && !this.composing && this.pauseReason === InputPause.None)
      .onClick(() => this.queueInput(keyBytes(title, this.applicationCursor)))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  build() {
    Column() {
      if (this.problem && this.online) {
        Notice({ title: localized($r('app.string.term_sync_failed_title')), detail: this.problem, action: localized($r('app.string.action_retry')), onAction: () => this.load() })
      }
      if (this.fitProblem) {
        Notice({ title: this.fitProblem })
      }
      if (this.showWeb) {
        Web({ src: $rawfile('terminal/index.html'), controller: this.browser })
          .width('100%').layoutWeight(1).javaScriptAccess(true).blockNetwork(true).fileAccess(false)
          .domStorageAccess(false).multiWindowAccess(false).onOverrideUrlLoading(() => true)
          .onRenderExited(() => this.rendererLost())
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Move) this.pauseWeb();
          })
          .javaScriptProxy({ object: this.bridge, name: 'terminalNative',
            methodList: ['viewport', 'reply', 'cursorMode', 'applied', 'failed'],
            asyncMethodList: ['painted', 'history'],
            controller: this.browser })
          .onPageEnd(() => {
            this.changeFont(this.fontSize);
            this.browser.runJavaScript("window.addEventListener('wheel', () => window.terminalNative?.history(), true)")
              .catch(() => this.pauseWeb());
          })
          .onSizeChange(() => {
            if (this.subscribed) {
              this.runWeb('measure()');
            }
          })
      } else {
        List({ scroller: this.scroller }) {
        if (this.outputCount === 0) {
          ListItem() {
            Text(this.loading ? localized($r('app.string.term_loading')) : localized($r('app.string.term_empty'))).fontSize(14)
              .fontColor($r('app.color.orca_console_muted'))
          }
        }
        LazyForEach(this.output, (line: DataRow<OutputLine>) => {
          ListItem() {
            TerminalOutput({ line: line, fontSize: this.fontSize })
          }
        }, (line: DataRow<OutputLine>) => line.key)
        }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, top: 8, bottom: 6 }).scrollBar(BarState.Off)
        .backgroundColor($r('app.color.orca_console')).maintainVisibleContentPosition(true)
        .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
          if (offset !== 0 && isUserScroll(source)) {
            this.tail.userScroll();
            this.follow = false;
            this.reportTail(false);
          }
          return { offsetRemain: !this.follow && source === ScrollSource.SCROLLER_ANIMATION ? 0 : offset };
        })
        .onScrollStop(() => {
          this.tail.scrollStopped(this.scroller.isAtEnd());
          this.follow = this.tail.enabled;
          this.reportTail(this.outputCount > 0 && this.follow && this.scroller.isAtEnd());
        })
      }
      Scroll() {
        Row({ space: 3 }) {
          Button($r('app.string.term_keys_edit'), { type: ButtonType.Normal })
            .enabled(!this.composing).height(44).fontSize(12).padding({ left: 8, right: 8 })
            .borderRadius(RADIUS.tile)
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.keyDraft = this.keyLayout || DEFAULT_KEYS;
              this.keyError = '';
              this.editing = !this.editing;
            })
          ForEach(parseKeys(this.keyLayout || DEFAULT_KEYS), (key: string) => {
            this.shortcut(key)
          }, (key: string) => key)
          Button(this.fontSize === 12 ? localized($r('app.string.term_font_small')) :
            this.fontSize === 17 ? localized($r('app.string.term_font_large')) : localized($r('app.string.term_font_medium')), { type: ButtonType.Normal })
            .height(44).fontSize(12).padding({ left: 8, right: 8 })
            .borderRadius(RADIUS.tile)
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .bindMenu([
              { value: localized($r('app.string.term_font_small_only')), action: () => this.changeFont(12) },
              { value: localized($r('app.string.term_font_medium_only')), action: () => this.changeFont(14) },
              { value: localized($r('app.string.term_font_large_only')), action: () => this.changeFont(17) }
            ])
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          if (this.showWeb) {
            Button(this.dimensions || localized($r('app.string.term_fit')), { type: ButtonType.Normal })
              .height(44).fontSize(12).padding({ left: 8, right: 8 })
              .borderRadius(RADIUS.tile)
              .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
              .accessibilityText(localizedArgs($r('app.string.term_fit_a11y'), this.dimensions)).enabled(this.online && this.ready)
              .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.fitViewport())
          }
          Button(localized($r('app.string.term_clear')), { type: ButtonType.Normal }).height(44).fontSize(12).padding({ left: 8, right: 8 })
            .borderRadius(RADIUS.tile)
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.term_clear_a11y'))).onClick(() => {
              if (this.showWeb) {
                this.frameAvailable = false;
                this.reportTail(false);
                this.runWeb('clear()');
              } else {
                this.buffer.replace([]);
                this.bottom();
                this.renderOutput();
              }
            })
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.arrow_down')).fontSize(18).fontColor([this.follow ?
              $r('app.color.orca_console_muted') : $r('app.color.orca_console_text')])
          }.width(44).height(44).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.term_bottom'))).onClick(() => {
              if (this.showWeb) {
                this.webFollowing = true;
                this.runWeb('bottom()');
              } else {
                this.bottom();
              }
            })
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }.padding({ left: 6, right: 6 })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
        .backgroundColor($r('app.color.orca_console_bar'))
      if (this.pauseReason !== InputPause.None) {
        Row({ space: 8 }) {
          Text(this.pauseReason === InputPause.Rejected ? $r('app.string.term_paused_rejected') :
            this.pauseReason === InputPause.Overflow ? $r('app.string.term_paused_overflow') :
            $r('app.string.term_paused_unknown')).fontSize(13).fontColor($r('app.color.orca_danger')).layoutWeight(1)
          Button($r('app.string.term_resume'), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 40 }).padding({ left: 12, right: 12 })
            .borderRadius(RADIUS.control).fontSize(13).fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .enabled(this.ready && this.online).focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.inputQueue.resume();
              this.pauseReason = InputPause.None;
            })
        }.width('100%').padding(8)
      }
      if (this.editing) {
        Column({ space: 8 }) {
          Text($r('app.string.term_keys_help')).fontSize(12).fontColor($r('app.color.orca_ink'))
          TextInput({ text: this.keyDraft }).maxLength(240).borderRadius(RADIUS.control)
            .backgroundColor($r('app.color.orca_panel')).fontColor($r('app.color.orca_ink'))
            .onChange((value: string) => {
              this.keyDraft = value;
              this.keyError = '';
            })
          if (this.keyError) {
            Text(this.keyError).fontSize(12).fontColor($r('app.color.orca_danger'))
          }
          Row({ space: 8 }) {
            Button($r('app.string.term_keys_reset'), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
              .fontSize(13).backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
              .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.keyDraft = DEFAULT_KEYS)
            Blank()
            Button($r('app.string.action_cancel'), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
              .fontSize(13).backgroundColor(Color.Transparent).fontColor($r('app.color.orca_secondary'))
              .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.editing = false)
            Button($r('app.string.term_keys_save'), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44 }).padding({ left: 16, right: 16 }).borderRadius(RADIUS.control)
              .fontSize(13).fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
              .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.saveKeys())
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').padding(12).margin({ left: 8, right: 8, bottom: 8 })
          .backgroundColor($r('app.color.orca_raised'))
          .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
          .borderRadius(RADIUS.surface)
      } else {
      Row({ space: 6 }) {
        Button(this.direct ? $r('app.string.term_direct') : $r('app.string.term_line'), { type: ButtonType.Normal })
          .height(38).fontSize(13).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
          .enabled(!this.pending && !this.composing).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => {
            this.resetComposition();
            this.direct = !this.direct;
          })
        if (this.direct) {
          TextInput({ text: this.directText })
            .layoutWeight(1).height(38).enablePreviewText(true).accessibilityText($r('app.string.term_direct_help'))
            .enabled(this.ready && this.online && this.pauseReason === InputPause.None)
            .enterKeyType(EnterKeyType.Send)
            .onKeyPreIme((event: KeyEvent) => this.directKey(event))
            .onChange((value: string, preview?: PreviewText) => this.directChange(value, preview))
            .onSubmit((_key: EnterKeyType, event: SubmitEvent) => {
              event.keepEditableState();
              this.queueInput(this.composition.submit());
            })
          Button('⌫', { type: ButtonType.Normal }).width(42).height(38).padding(0).borderRadius(RADIUS.control)
            .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_raised'))
            .enabled(this.ready && this.online && !this.composing && this.pauseReason === InputPause.None)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .onClick(() => this.queueInput('\x7f'))
        } else {
        TextInput({ text: this.draft, placeholder: localized($r('app.string.term_input_placeholder')) })
          .accessibilityText(localized($r('app.string.term_command_a11y'))).constraintSize({ minHeight: 38 }).layoutWeight(1).borderRadius(RADIUS.control)
          .focusBox(actionFocus())
          .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
          .placeholderColor($r('app.color.orca_weak')).fontFamily('monospace')
          .enterKeyType(EnterKeyType.Send)
          .enabled(!this.pending).onChange((value: string) => this.draft = value)
          .onSubmit(() => this.send())
        Button(this.pending ? localized($r('app.string.term_sending')) : localized($r('app.string.composer_send')),
          { type: ButtonType.Normal }).height(38).padding({ left: 14, right: 14 }).borderRadius(RADIUS.control)
          .backgroundColor(this.online && this.ready && !this.pending && this.pauseReason === InputPause.None &&
            this.draft.trim().length > 0 ? $r('app.color.orca_create_action') : $r('app.color.orca_send_disabled'))
          .fontColor(this.online && this.ready && !this.pending && this.pauseReason === InputPause.None &&
            this.draft.trim().length > 0 ? $r('app.color.orca_on_create_action') : $r('app.color.orca_send_disabled_ink'))
          .enabled(this.online && this.ready && !this.pending && this.pauseReason === InputPause.None && this.draft.trim().length > 0)
          .onClick(() => this.send())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
      }.width('100%').padding({ left: 8, right: 8, top: 4, bottom: 8 })
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.orca_background'))
  }
}
