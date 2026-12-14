import { webview } from '@kit.ArkWeb';
import { OrcaClientService } from '../app/OrcaClientService';
import { RuntimeRpc, TerminalEvent, TerminalSendParams } from '../rpc/RuntimeRpc';
import { BINARY_TERMINAL, TerminalViewport, terminalViewport } from '../rpc/TerminalStream';
import { SessionSubscription } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { FollowTail, isUserScroll } from './models/FollowTail';
import { Drafts } from './models/DetailState';
import { friendlyError, sendError } from './models/Presentation';
import { TerminalBuffer } from './models/TerminalBuffer';

const MAX_TERMINAL_LINES = 1500;

interface OutputLine {
  start: number;
  text: string;
}

class TerminalBridge {
  viewportChanged: (cols: number, rows: number) => void = () => {};
  inputReceived: (text: string, queryReply: boolean) => void = () => {};
  outputApplied: (epoch: number, units: number) => void = () => {};

  viewport(cols: number, rows: number): void {
    this.viewportChanged(cols, rows);
  }

  input(text: string, queryReply: boolean): void {
    this.inputReceived(text, queryReply);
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
  @State private sendProblem: string = '';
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
  private inputTail: Promise<void> = Promise.resolve();
  private outstandingInput = 0;
  private viewport?: TerminalViewport;
  private subscribed = false;
  private hasSnapshot = false;
  private webFailed = false;
  private streamToken = '';
  private viewportTimer = -1;
  private viewTimer = -1;
  private creditTimer = -1;
  private credit = 0;
  private openIntentPending = true;

  aboutToAppear(): void {
    this.draft = this.drafts?.terminal(this.hostId, this.terminal) ?? '';
    this.visible = true;
    this.openIntentPending = true;
    this.bridge.viewportChanged = (cols, rows) => this.measure(cols, rows);
    this.bridge.inputReceived = (text, queryReply) => this.sendWebInput(text, queryReply);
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
      this.drafts?.saveTerminal(this.hostId, this.terminal, this.draft);
    }
  }

  private stopStream(): void {
    this.generation++;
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
        this.problem = friendlyError(error as Error, '无法读取终端，请重试。');
      }
    } finally {
      if (generation === this.generation) {
        this.loading = false;
      }
    }
  }

  private failWeb(): void {
    if (!this.visible || !this.showWeb || !this.online || this.subscribed) {
      return;
    }
    this.webFailed = true;
    this.fitProblem = '终端画面暂不可用，已切换为文本输出。';
    this.load();
  }

  private startFittedStream(rpc: RuntimeRpc, viewport: TerminalViewport): void {
    if (this.subscribed) {
      return;
    }
    const generation = this.generation;
    this.subscribed = true;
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
      this.runWeb('write(' + this.generation.toString() + ',' + JSON.stringify(event.chunk) + ',' +
        (this.streamToken ? 'true' : 'false') + ')');
    } else if (event?.type === 'resized' && event.cols && event.rows) {
      this.dimensions = event.cols.toString() + ' × ' + event.rows.toString();
      this.runWeb('resize(' + this.generation.toString() + ',' + JSON.stringify(terminalViewport(event.cols, event.rows)) + ')');
    }
  }

  private renderWebReset(event: TerminalEvent): void {
    const size = event.cols && event.rows ? terminalViewport(event.cols, event.rows) : this.viewport;
    this.dimensions = size ? size.cols.toString() + ' × ' + size.rows.toString() : '';
    const text = event.serialized ?? (event.lines ?? []).join('\r\n');
    this.runWeb('reset(' + this.generation.toString() + ',' + JSON.stringify(size ?? null) + ',' +
      JSON.stringify(text) + ')');
    this.hasSnapshot = true;
    this.ready = true;
    this.loading = false;
    this.problem = '';
    if (this.viewport && size && (this.viewport.cols !== size.cols || this.viewport.rows !== size.rows)) {
      this.refreshViewport(this.viewport);
    }
  }

  private runWeb(call: string): void {
    const generation = this.generation;
    this.renderTail = this.renderTail.then(async () => {
      if (this.visible && this.showWeb && this.generation === generation) {
        await this.browser.runJavaScript('window.orcaTerminal?.' + call);
      }
    }).catch(() => {
      if (this.visible && this.generation === generation) {
        this.stopStream();
        this.failWeb();
      }
    });
  }

  private measure(cols: number, rows: number): void {
    if (!this.visible || !this.showWeb || !this.online ||
      !Number.isFinite(cols) || !Number.isFinite(rows) || cols < 1 || rows < 1) {
      return;
    }
    const next = terminalViewport(cols, rows);
    const previous = this.viewport;
    this.viewport = next;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (!this.subscribed && this.loading) {
        this.startFittedStream(rpc, next);
      } else if (this.subscribed && (next.cols !== previous?.cols || next.rows !== previous?.rows)) {
        this.refreshViewport(next);
      }
    } catch (_) {
      this.fitProblem = '无法同步终端尺寸。';
    }
  }

  private refreshViewport(view: TerminalViewport): void {
    const epoch = this.generation;
    clearTimeout(this.viewportTimer);
    this.viewportTimer = setTimeout(async () => {
      if (epoch !== this.generation || !this.hasSnapshot || !this.online) {
        return;
      }
      try {
        const result = await this.service!.rpcFor(this.hostId).updateTerminalViewport(this.terminal, view);
        if (epoch === this.generation) {
          this.fitProblem = result.applied ? '' : '电脑保留了当前终端尺寸。';
        }
      } catch (_) {
        if (epoch === this.generation) {
          this.fitProblem = '电脑未能确认新的终端尺寸。';
        }
      }
    }, 150);
  }

  private async fitViewport(): Promise<void> {
    const view = this.viewport;
    if (!view || !this.ready || !this.online) {
      return;
    }
    const epoch = this.generation;
    try {
      await this.service!.rpcFor(this.hostId).fitTerminalViewport(this.terminal, view);
      if (epoch === this.generation) {
        this.fitProblem = '';
      }
    } catch (error) {
      if (epoch === this.generation) {
        this.fitProblem = friendlyError(error as Error, '电脑无法应用窗口尺寸。');
      }
    }
  }

  private creditOutput(epoch: number, units: number): void {
    if (epoch !== this.generation || !this.streamToken || !this.online || !Number.isInteger(units) || units < 1) {
      return;
    }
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

  private sendWebInput(text: string, queryReply: boolean): void {
    if (!this.ready || !this.visible || !this.online || !text.length ||
      this.outstandingInput + text.length > 65536) {
      return;
    }
    const epoch = this.generation;
    this.outstandingInput += text.length;
    this.inputTail = this.inputTail.then(async () => {
      if (!this.visible || !this.online || epoch !== this.generation) {
        return;
      }
      const input: TerminalSendParams = { terminal: this.terminal, text,
        inputKind: queryReply ? 'query-reply' : undefined };
      const result = await this.service!.rpcFor(this.hostId).sendFittedTerminal(input);
      if (!result.send.accepted && epoch === this.generation && !queryReply) {
        this.sendProblem = '电脑未接受终端输入。';
      }
    }).catch(() => {
      if (epoch === this.generation) {
        this.sendProblem = '电脑未确认终端输入。';
      }
    }).finally(() => this.outstandingInput -= text.length);
  }

  private receive(event?: TerminalEvent, error?: Error): boolean {
    if (error || event?.type === 'end') {
      this.problem = error ? friendlyError(error, '无法同步终端，请重试。') : '终端已关闭，可以重新读取。';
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
    this.scheduleBottom();
  }

  private scheduleBottom(): void {
    this.tail.schedule(() => {
      if (this.visible) {
        this.scroller.scrollEdge(Edge.Bottom, { velocity: 2300 });
      }
    });
  }

  private bottom(): void {
    this.tail.resume();
    this.follow = true;
    this.scheduleBottom();
  }

  private async send(shortcut?: string): Promise<void> {
    if (this.pending || !this.online || !this.ready || (shortcut === undefined && !this.draft.trim())) {
      return;
    }
    const params: TerminalSendParams = shortcut === '\u0003' ?
      { terminal: this.terminal, interrupt: true } :
      { terminal: this.terminal, text: shortcut ?? this.draft, enter: shortcut === undefined };
    this.pending = true;
    this.sendProblem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const result = this.showWeb ? await rpc.sendFittedTerminal(params) : await rpc.sendTerminal(params);
      if (!this.visible) {
        return;
      }
      if (!result.send.accepted) {
        this.sendProblem = '电脑未接受输入。请确认终端仍在运行后重试。';
      } else {
        if (shortcut === undefined) {
          this.draft = '';
        }
        this.scheduleBottom();
      }
    } catch (error) {
      if (this.visible) {
        this.sendProblem = sendError(error as Error, '无法发送到终端，请重试。');
      }
    } finally {
      this.pending = false;
    }
  }

  private changeFont(size: number): void {
    this.fontSize = size;
    if (this.showWeb) {
      this.runWeb('setFont(' + size.toString() + ')');
    }
  }

  @Builder
  shortcut(title: string, text: string) {
    Button(title, { type: ButtonType.Normal }).constraintSize({ minHeight: 34 }).fontSize(12).fontFamily('monospace')
      .padding({ left: 8, right: 8 }).fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
      .accessibilityText('发送按键 ' + title).enabled(this.online && this.ready && !this.pending).onClick(() => this.send(text))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  build() {
    Column() {
      if (this.problem && this.online) {
        Notice({ title: '终端同步失败', detail: this.problem, action: '重试', onAction: () => this.load() })
      }
      if (this.fitProblem) {
        Notice({ title: this.fitProblem })
      }
      if (this.showWeb) {
        Web({ src: $rawfile('terminal/index.html'), controller: this.browser })
          .width('100%').layoutWeight(1).javaScriptAccess(true).blockNetwork(true).fileAccess(false)
          .javaScriptProxy({ object: this.bridge, name: 'terminalNative', methodList: ['viewport', 'input', 'applied'],
            controller: this.browser })
          .onPageEnd(() => this.changeFont(this.fontSize))
      } else {
        List({ scroller: this.scroller }) {
        if (this.outputCount === 0) {
          ListItem() {
            Text(this.loading ? '正在读取终端…' : '暂无终端输出').fontSize(14)
              .fontColor($r('app.color.orca_console_muted'))
          }
        }
        LazyForEach(this.output, (line: DataRow<OutputLine>) => {
          ListItem() {
            TerminalOutput({ line: line, fontSize: this.fontSize })
          }
        }, (line: DataRow<OutputLine>) => line.key)
        }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, top: 8, bottom: 6 })
        .backgroundColor($r('app.color.orca_console')).maintainVisibleContentPosition(true)
        .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
          if (offset !== 0 && isUserScroll(source)) {
            this.tail.userScroll();
            this.follow = false;
          }
          return { offsetRemain: !this.follow && source === ScrollSource.SCROLLER_ANIMATION ? 0 : offset };
        })
        .onScrollStop(() => {
          this.tail.scrollStopped(this.scroller.isAtEnd());
          this.follow = this.tail.enabled;
        })
      }
      Scroll() {
        Row({ space: 3 }) {
          Button(this.fontSize === 12 ? '字号 小' : this.fontSize === 17 ? '字号 大' : '字号 中', { type: ButtonType.Normal })
            .height(34).fontSize(12).padding({ left: 8, right: 8 })
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .bindMenu([
              { value: '小', action: () => this.changeFont(12) },
              { value: '中', action: () => this.changeFont(14) },
              { value: '大', action: () => this.changeFont(17) }
            ])
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          this.shortcut('Ctrl+C', '\u0003')
          this.shortcut('Tab', '\t')
          this.shortcut('Esc', '\u001B')
          if (this.showWeb) {
            Button(this.dimensions || '适应窗口', { type: ButtonType.Normal })
              .height(34).fontSize(12).padding({ left: 8, right: 8 })
              .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
              .accessibilityText('适应窗口 ' + this.dimensions).enabled(this.online && this.ready)
              .onClick(() => this.fitViewport())
          }
          Button('清屏', { type: ButtonType.Normal }).height(34).fontSize(12).padding({ left: 8, right: 8 })
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .accessibilityText('清空本地终端输出').onClick(() => {
              if (this.showWeb) {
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
          }.width(34).height(34).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('回到底部').onClick(() => this.showWeb ? this.runWeb('bottom()') : this.bottom())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }.padding({ left: 6, right: 6 })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
        .backgroundColor($r('app.color.orca_console_bar'))
      if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor($r('app.color.orca_danger')).padding({ left: 12, top: 4 })
      }
      Row({ space: 6 }) {
        TextInput({ text: this.draft, placeholder: '输入终端命令' })
          .accessibilityText('终端命令').constraintSize({ minHeight: 38 }).layoutWeight(1).borderRadius(8)
          .focusBox(actionFocus())
          .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
          .placeholderColor($r('app.color.orca_weak')).fontFamily('monospace')
          .enterKeyType(EnterKeyType.Send)
          .enabled(!this.pending).onChange((value: string) => this.draft = value)
          .onSubmit(() => this.send())
        Button(this.pending ? '发送中' : '发送').height(38).backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary'))
          .enabled(this.online && this.ready && !this.pending && this.draft.trim().length > 0)
          .onClick(() => this.send())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%').padding({ left: 8, right: 8, top: 4, bottom: 4 })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.orca_background'))
  }
}
