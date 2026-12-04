import { OrcaClientService } from '../app/OrcaClientService';
import { TerminalEvent, TerminalSendParams } from '../rpc/RuntimeRpc';
import { SessionSubscription } from '../session/HostSession';
import { ACCENT, DANGER, MUTED, Notice, PANEL, SOFT_ACCENT } from './Chrome';
import { friendlyError, sendError } from './models/Presentation';
import { TerminalBuffer } from './models/TerminalBuffer';

const MAX_TERMINAL_LINES = 1500;
const ROWS_PER_BLOCK = 25;

interface OutputBlock {
  start: number;
  text: string;
}

@Component
export struct TerminalPane {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  terminal: string = '';
  @Prop @Watch('syncConnection') online: boolean = false;
  @State private output: OutputBlock[] = [];
  @State private draft: string = '';
  @State private pending: boolean = false;
  @State private ready: boolean = false;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private sendProblem: string = '';
  private readonly buffer = new TerminalBuffer(MAX_TERMINAL_LINES);
  private readonly scroller = new Scroller();
  private stream?: SessionSubscription;
  private visible = false;
  private generation = 0;
  private scrollTimer = -1;
  private follow = true;

  aboutToAppear(): void {
    this.visible = true;
    this.syncConnection();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopStream();
    clearTimeout(this.scrollTimer);
  }

  private stopStream(): void {
    this.generation++;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private syncConnection(): void {
    if (this.visible && this.online) {
      this.load();
    } else {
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
    for (let start = 0; start < lines.length; start += ROWS_PER_BLOCK) {
      const text = lines.slice(start, start + ROWS_PER_BLOCK).join('\n');
      blocks.push({ start, text });
    }
    this.output = blocks;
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

  private async send(interrupt: boolean): Promise<void> {
    if (this.pending || !this.online || !this.ready || (!interrupt && !this.draft.trim())) {
      return;
    }
    const params: TerminalSendParams = interrupt ? { terminal: this.terminal, interrupt: true } :
      { terminal: this.terminal, text: this.draft, enter: true };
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
        if (!interrupt) {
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

  build() {
    Column({ space: 8 }) {
      if (this.problem && this.online) {
        Notice({ title: '终端同步失败', detail: this.problem, action: '重试', onAction: () => this.load() })
      }
      List({ scroller: this.scroller }) {
        if (this.output.length === 0) {
          ListItem() {
            Text(this.loading ? '正在读取终端…' : '暂无终端输出').fontSize(14).fontColor('#B9C8D7')
          }
        }
        ForEach(this.output, (block: OutputBlock) => {
          ListItem() {
            Text(block.text || ' ').width('100%').fontFamily('monospace').fontSize(13)
              .fontColor('#D5E7F0').lineHeight(19).wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
          }
        }, (block: OutputBlock) => block.start.toString() + '/' + block.text)
      }
      .width('100%').layoutWeight(1).padding(12).borderRadius(14).backgroundColor('#101E2C')
      .onScrollStop(() => this.follow = this.scroller.isAtEnd())
      .onWillStartDragging(() => this.follow = false)
      Row({ space: 8 }) {
        Button('中断（Ctrl+C）').height(36).fontColor(DANGER).backgroundColor('#FCECEF')
          .enabled(this.online && this.ready && !this.pending).onClick(() => this.send(true))
        Button('回到底部').height(36).fontColor(ACCENT).backgroundColor(SOFT_ACCENT)
          .onClick(() => this.bottom())
      }
      .width('100%').justifyContent(FlexAlign.SpaceBetween)
      if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor(DANGER)
      }
      Row({ space: 8 }) {
        TextInput({ text: this.draft, placeholder: '输入终端命令' })
          .accessibilityText('终端命令').height(46).layoutWeight(1).backgroundColor(PANEL)
          .enterKeyType(EnterKeyType.Send)
          .enabled(!this.pending).onChange((value: string) => this.draft = value)
          .onSubmit(() => this.send(false))
        Button(this.pending ? '发送中' : '发送').height(46).backgroundColor(ACCENT)
          .enabled(this.online && this.ready && !this.pending && this.draft.trim().length > 0)
          .onClick(() => this.send(false))
      }
      .width('100%')
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
