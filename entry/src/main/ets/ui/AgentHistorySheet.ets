import { OrcaClientService } from '../app/OrcaClientService';
import { RpcError } from '../rpc/RpcConnection';
import { SessionTabs } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { AgentHistoryRow, agentHistoryRows } from './models/AgentHistoryRows';
import { friendlyError } from './models/Presentation';
import { hasAuthoritativeTabRead, missingSessionMethod } from './models/SessionManagement';

const HISTORY_PAGE_SIZE = 40;

@Component
export struct AgentHistorySheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop worktreeId: string = '';
  @Prop path: string = '';
  @Prop @Watch('connectionChanged') online: boolean = false;
  @Prop @Watch('connectionChanged') epoch: number = 0;
  @Prop @Watch('connectionChanged') unavailable: string = '';
  @Prop canReveal: boolean = false;
  onOpened: (snapshot: SessionTabs, sessionId: string) => boolean = () => false;
  @State private rows: AgentHistoryRow[] = [];
  @State private query: string = '';
  @State private shown: number = HISTORY_PAGE_SIZE;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private warning: string = '';
  @State private opening: string = '';
  private visible = false;
  private startedEpoch = 0;
  private request = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.connectionChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.startedEpoch = 0;
  }

  private connectionChanged(): void {
    if (!this.online || this.unavailable) {
      this.request++;
      this.startedEpoch = 0;
      this.loading = false;
      this.opening = '';
    } else if (this.visible && this.startedEpoch !== this.epoch) {
      this.startedEpoch = this.epoch;
      this.opening = '';
      this.load(false);
    }
  }

  private current(request: number, epoch: number): boolean {
    const host = this.service!.getHostSnapshot(this.hostId);
    return this.visible && request === this.request && host?.state === ConnectionState.Connected &&
      host.connectionEpoch === epoch;
  }

  private async load(force: boolean): Promise<void> {
    if (!this.online || this.unavailable || this.opening || !this.path) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    this.loading = true;
    this.problem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).listAgentHistory(this.path, force);
      if (!this.current(request, epoch)) {
        return;
      }
      if (result.cancelled) {
        this.problem = '电脑中断了这次历史扫描，请刷新。';
        return;
      }
      const rows = agentHistoryRows(result.sessions, this.path, this.worktreeId);
      this.rows = rows;
      this.warning = result.wslReaderPreparing ? '电脑仍在准备 WSL 历史，请稍后刷新。' :
        result.issues.length ? (rows.length ? '部分智能体历史未能读取。' : '电脑有历史记录未能读取。') : '';
      this.shown = HISTORY_PAGE_SIZE;
    } catch (error) {
      if (this.current(request, epoch)) {
        this.problem = missingSessionMethod(error as Error) ? '请更新桌面 Orca 以读取智能体历史。' :
          friendlyError(error as Error, '无法读取智能体历史，请刷新。');
      }
    } finally {
      if (this.current(request, epoch)) {
        this.loading = false;
      }
    }
  }

  private async open(row: AgentHistoryRow): Promise<void> {
    const chat = row.chat;
    if (!chat || chat.workspaceId !== this.worktreeId || !this.online || this.unavailable || !this.canReveal ||
      this.opening || this.loading) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    this.opening = row.id;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      await rpc.revealAgentSession(chat);
      if (!this.current(request, epoch)) {
        return;
      }
      const snapshot = await rpc.listTabs('id:' + this.worktreeId);
      if (!this.current(request, epoch)) {
        return;
      }
      if (!hasAuthoritativeTabRead(snapshot, 'agent-session') ||
        !snapshot.tabs.some(tab => tab.type === 'agent-session' && tab.sessionId === chat.sessionId) ||
        !this.onOpened(snapshot, chat.sessionId)) {
        this.problem = '电脑尚未发布这个会话标签，请稍后重试。';
      }
    } catch (error) {
      if (this.current(request, epoch)) {
        this.problem = missingSessionMethod(error as Error) ||
          (error instanceof RpcError && error.code === 'structured_agent_session_unsupported') ?
          '此会话可在电脑恢复。' : friendlyError(error as Error, '电脑无法打开这条历史会话。');
      }
    } finally {
      if (this.current(request, epoch)) {
        this.opening = '';
      }
    }
  }

  private matches(): AgentHistoryRow[] {
    const query = this.query.trim().toLowerCase();
    return query ? this.rows.filter(row => row.searchText.includes(query)) : this.rows;
  }

  @Builder
  historyRow(row: AgentHistoryRow) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 4 }) {
        Text(row.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text([row.agent, row.updatedAt ? new Date(row.updatedAt).toLocaleString() : ''].filter(part => part).join(' · '))
          .fontSize(12).fontColor($r('app.color.orca_muted')).width('100%')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (row.preview) {
          Text(row.preview).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.opening === row.id || !row.chat || !this.canReveal) {
          Text(this.opening === row.id ? '正在打开…' : '可在电脑恢复')
            .fontSize(12).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 }).borderRadius(5)
      .backgroundColor($r('app.color.orca_panel'))
      .enabled(!!row.chat && this.canReveal && this.online && !this.unavailable && !this.loading && !this.opening)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(() => this.open(row))
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: '搜索此工作区的历史' })
          .layoutWeight(1).maxLength(160).onChange(value => {
            this.query = value;
            this.shown = HISTORY_PAGE_SIZE;
          })
        Button(this.loading ? '读取中…' : '刷新', { type: ButtonType.Normal })
          .height(44).enabled(this.online && !this.unavailable && !this.loading && !this.opening)
          .focusBox(actionFocus()).onClick(() => this.load(true))
      }.width('100%')
      if (!this.online) {
        Notice({ title: '电脑连接已断开' })
      } else if (this.unavailable) {
        Notice({ title: this.unavailable })
      } else if (this.problem) {
        Notice({ title: this.problem })
      } else if (this.warning) {
        Notice({ title: this.warning })
      }
      if (this.matches().length > 0) {
        List({ space: 6 }) {
          ForEach(this.matches().slice(0, this.shown), (row: AgentHistoryRow) => {
            ListItem() { this.historyRow(row) }
          }, (row: AgentHistoryRow) => JSON.stringify(row))
          if (this.shown < this.matches().length) {
            ListItem() {
              Button('显示更多', { type: ButtonType.Normal }).width('100%')
                .onClick(() => this.shown += HISTORY_PAGE_SIZE)
            }
          }
        }.width('100%').layoutWeight(1)
      } else if (this.online && !this.unavailable && !this.problem && !this.warning) {
        Notice({ title: this.loading ? '正在读取智能体历史…' :
          this.query.trim() ? '没有匹配的历史会话' : '这个工作区还没有已保存的智能体会话' })
      }
    }.width('100%').height('100%').padding(12)
  }
}
