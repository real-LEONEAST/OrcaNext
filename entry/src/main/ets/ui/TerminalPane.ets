import { OrcaClientService } from '../app/OrcaClientService';
import { TerminalEvent, TerminalSendParams } from '../rpc/RuntimeRpc';
import { SessionSubscription } from '../session/HostSession';
import { Notice } from './Chrome';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { Drafts } from './models/DetailState';
import { friendlyError, sendError } from './models/Presentation';
import { TerminalBuffer } from './models/TerminalBuffer';
import { CARD_RADIUS, CHIP_RADIUS } from './theme/Theme';

const MAX_TERMINAL_LINES = 1500;
const ROWS_PER_BLOCK = 25;

interface OutputBlock {
  start: number;
  text: string;
}

@Component
struct TerminalOutput {
  @ObjectLink block: DataRow<OutputBlock>;
  @Prop fontSize: number = 14;

  build() {
    Text(this.block.value.text || ' ').width('100%').fontFamily('monospace').fontSize(this.fontSize)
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
  private readonly output = new KeyedDataSource<OutputBlock>(row => row.start.toString(),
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
  private scrollTimer = -1;
  private follow = true;

  aboutToAppear(): void {
    this.draft = this.drafts?.terminal(this.hostId, this.terminal) ?? '';
    this.visible = true;
    this.syncConnection();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopStream();
    clearTimeout(this.scrollTimer);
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
    const lines = this.buffer.lines();
    const blocks: OutputBlock[] = [];
    const first = this.buffer.firstLine;
    for (let index = 0; index < lines.length; ) {
      const absolute = first + index;
      const start = absolute - absolute % ROWS_PER_BLOCK;
      const end = index + ROWS_PER_BLOCK - (absolute - start);
      blocks.push({ start, text: lines.slice(index, end).join('\n') });
      index = end;
    }
    this.output.replace(blocks);
    this.outputCount = blocks.length;
    if (this.follow) {
      this.bottom();
    }
  }

  private bottom(): void {
    this.follow = true;
    clearTimeout(this.scrollTimer);
    this.scrollTimer = setTimeout(() => {
      if (this.visible && this.follow) {
        this.scroller.scrollEdge(Edge.Bottom);
      }
    }, 32);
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
        this.bottom();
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
    Button(title).height(40).fontSize(13).fontFamily('monospace')
      .fontColor($r('app.color.orca_console_text')).backgroundColor($r('app.color.orca_console_bar'))
      .enabled(this.online && this.ready && !this.pending).onClick(() => this.send(text))
  }

  build() {
    Column({ space: 8 }) {
      if (this.problem && this.online) {
        Notice({ title: '终端同步失败', detail: this.problem, action: '重试', onAction: () => this.load() })
      }
      Column() {
        Row() {
          Text('终端输出').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_console_text'))
          Blank()
          Button(this.fontSize === 12 ? '字号 · 小' : this.fontSize === 17 ? '字号 · 大' : '字号 · 中')
            .height(40).fontColor($r('app.color.orca_console_text')).backgroundColor($r('app.color.orca_console_bar'))
            .bindMenu([
              { value: '小', action: () => this.fontSize = 12 },
              { value: '中', action: () => this.fontSize = 14 },
              { value: '大', action: () => this.fontSize = 17 }
            ])
        }.width('100%').padding({ left: 12, right: 4 }).backgroundColor($r('app.color.orca_console_bar'))
        List({ scroller: this.scroller }) {
          if (this.outputCount === 0) {
            ListItem() {
              Text(this.loading ? '正在读取终端…' : '暂无终端输出').fontSize(14)
                .fontColor($r('app.color.orca_console_muted'))
            }
          }
          LazyForEach(this.output, (item: DataRow<OutputBlock>) => {
            ListItem() {
              TerminalOutput({ block: item, fontSize: this.fontSize })
            }
          }, (block: DataRow<OutputBlock>) => block.key)
        }
        .width('100%').layoutWeight(1).padding(12)
        .onScrollStop(() => this.follow = this.scroller.isAtEnd())
        .onScrollFrameBegin((offset: number, state: ScrollState) => {
          if (state === ScrollState.Scroll) {
            this.follow = false;
          }
          return { offsetRemain: offset };
        })
        Scroll() {
          Row({ space: 6 }) {
            this.shortcut('Ctrl+C', '\u0003')
            this.shortcut('Tab', '\t')
            this.shortcut('Esc', '\u001B')
            Button('清屏').height(40).fontSize(13).accessibilityText('清空本地终端输出')
              .fontColor($r('app.color.orca_console_text')).backgroundColor($r('app.color.orca_console_bar'))
              .onClick(() => {
                this.buffer.replace([]);
                this.follow = true;
                this.renderOutput();
              })
            Button('回到底部').height(44).fontSize(13).accessibilityText('回到底部')
              .fontColor($r('app.color.orca_console_text')).backgroundColor($r('app.color.orca_console_bar'))
              .onClick(() => this.bottom())
          }.padding({ left: 6, right: 6 })
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
        .backgroundColor($r('app.color.orca_console_bar'))
      }
      .width('100%').layoutWeight(1).borderRadius(CARD_RADIUS).clip(true).backgroundColor($r('app.color.orca_console'))
      if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor($r('app.color.orca_danger'))
      }
      Row({ space: 8 }) {
        TextInput({ text: this.draft, placeholder: '输入终端命令' })
          .accessibilityText('终端命令').height(46).layoutWeight(1).borderRadius(CHIP_RADIUS)
          .backgroundColor($r('app.color.orca_panel')).fontColor($r('app.color.orca_ink'))
          .placeholderColor($r('app.color.orca_weak')).fontFamily('monospace')
          .enterKeyType(EnterKeyType.Send)
          .enabled(!this.pending).onChange((value: string) => this.draft = value)
          .onSubmit(() => this.send())
        Button(this.pending ? '发送中' : '发送').height(46).backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
          .enabled(this.online && this.ready && !this.pending && this.draft.trim().length > 0)
          .onClick(() => this.send())
      }
      .width('100%')
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
