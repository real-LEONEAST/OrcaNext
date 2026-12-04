import { OrcaClientService } from '../app/OrcaClientService';
import { TerminalEvent, TerminalSendParams } from '../rpc/RuntimeRpc';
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
  private readonly buffer = new TerminalBuffer(MAX_TERMINAL_LINES);
  private readonly scroller = new Scroller();
  private stream?: SessionSubscription;
  private visible = false;
  private activeEpoch = 0;
  private generation = 0;
  private readonly tail = new FollowTail();
  @State private follow: boolean = true;

  aboutToAppear(): void {
    this.draft = this.drafts?.terminal(this.hostId, this.terminal) ?? '';
    this.visible = true;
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
    let received = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      this.stream = rpc.subscribeTerminal(this.terminal, (event, error) => {
        if (generation === this.generation) {
          received = this.receive(event, error) || received;
        }
      });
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
    const params: TerminalSendParams = shortcut === '\u0003' ? { terminal: this.terminal, interrupt: true } :
      { terminal: this.terminal, text: shortcut ?? this.draft, enter: shortcut === undefined };
    this.pending = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).sendTerminal(params);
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
      Scroll() {
        Row({ space: 3 }) {
          Button(this.fontSize === 12 ? '字号 小' : this.fontSize === 17 ? '字号 大' : '字号 中', { type: ButtonType.Normal })
            .height(34).fontSize(12).padding({ left: 8, right: 8 })
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .bindMenu([
              { value: '小', action: () => this.fontSize = 12 },
              { value: '中', action: () => this.fontSize = 14 },
              { value: '大', action: () => this.fontSize = 17 }
            ])
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          this.shortcut('Ctrl+C', '\u0003')
          this.shortcut('Tab', '\t')
          this.shortcut('Esc', '\u001B')
          Button('清屏', { type: ButtonType.Normal }).height(34).fontSize(12).padding({ left: 8, right: 8 })
            .fontColor($r('app.color.orca_console_text')).backgroundColor(Color.Transparent)
            .accessibilityText('清空本地终端输出').onClick(() => {
              this.buffer.replace([]);
              this.bottom();
              this.renderOutput();
            })
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.arrow_down')).fontSize(18).fontColor([this.follow ?
              $r('app.color.orca_console_muted') : $r('app.color.orca_console_text')])
          }.width(34).height(34).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('回到底部').onClick(() => this.bottom())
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
