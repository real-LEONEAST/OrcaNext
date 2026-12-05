import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { OrcaClientService } from '../app/OrcaClientService';
import { Automation, AutomationChanges, AutomationCreate, AutomationRpc, AutomationRun,
  nextAutomationSchedule } from '../rpc/AutomationRpc';
import { DesktopBot, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostSwitcher, Notice, PageTitle, actionFocus } from './Chrome';
import { IconButton, IconListRow } from './IconControls';
import { HostProfile } from '../storage/HostStores';
import { friendlyError } from './models/Presentation';
import { worktreeTitle } from './models/RecentWorktrees';

const WEEK = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];
const AGENTS = ['codex', 'claude', 'antigravity'];
const AGENT_NAMES = ['Codex', 'Claude Code', 'Antigravity'];
const SCHEDULE_OPTIONS: SelectOption[] = ['每天', ...WEEK.map(day => '每周' + day.slice(2))]
  .map((label): SelectOption => ({ value: label }));

@Component
export struct AutomationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop root: boolean = false;
  onSwitchHost: (host: HostProfile) => void = () => {};
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private automations: Automation[] = [];
  @State private selected?: Automation = undefined;
  @State private runRows: AutomationRun[] = [];
  @State private runDetail?: AutomationRun = undefined;
  @State private runOpen: boolean = false;
  @State private canPage: boolean = false;
  @State private formOpen: boolean = false;
  @State private formProblem: string = '';
  @State private formName: string = '';
  @State private formPrompt: string = '';
  @State private formEnabled: boolean = false;
  @State private formChangeTime: boolean = true;
  @State private formClock: string = '09:00';
  @State private formDay: number = -1;
  @State private formBot: boolean = false;
  @State private botIndex: number = 0;
  @State private workspaceIndex: number = 0;
  @State private agentIndex: number = 0;
  @State private workspaces: Worktree[] = [];
  @State private bots: DesktopBot[] = [];
  @State private editing?: Automation = undefined;
  @State private pendingCreate?: AutomationCreate = undefined;
  private nextCursor?: string;
  private visible = false;
  private epoch = 0;
  private revision = 0;
  private stopWatching?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.stopWatching = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.revision++;
    this.stopWatching?.();
  }

  private hostChanged(): void {
    this.revision++;
    this.epoch = 0;
    this.loading = false;
    this.automations = [];
    this.selected = undefined;
    this.runRows = [];
    this.runDetail = undefined;
    this.runOpen = false;
    this.formOpen = false;
    this.pendingCreate = undefined;
    this.editing = undefined;
    this.problem = '';
    this.syncHost();
  }

  private syncHost(): void {
    if (!this.visible) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    this.online = host?.state === ConnectionState.Connected;
    if (!this.online) {
      this.epoch = 0;
      this.revision++;
      this.loading = false;
    } else if (host && host.connectionEpoch !== this.epoch) {
      this.epoch = host.connectionEpoch;
      this.refresh();
    }
  }

  private rpc(): AutomationRpc {
    return this.service!.rpcFor(this.hostId).automations;
  }

  private async refresh(more: boolean = false): Promise<void> {
    if (!this.online || this.loading) {
      return;
    }
    const revision = ++this.revision;
    const id = this.selected?.id;
    this.loading = true;
    try {
      if (id) {
        const result = await this.rpc().runs(id, more ? this.nextCursor : undefined);
        if (this.visible && revision === this.revision) {
          this.nextCursor = result.nextCursor ?? undefined;
          this.canPage = !!this.nextCursor;
          this.runRows = more ? [...this.runRows, ...result.runs.filter(row =>
            !this.runRows.some(current => current.id === row.id))] : result.runs;
        }
      } else {
        const rows = await this.rpc().list();
        if (this.visible && revision === this.revision) {
          this.automations = rows;
        }
      }
    } catch (error) {
      if (this.visible && revision === this.revision) {
        this.problem = friendlyError(error as Error, '无法读取自动化。请检查连接或更新电脑端 Orca。');
      }
    } finally {
      if (this.visible && revision === this.revision) {
        this.loading = false;
      }
    }
  }

  private open(row?: Automation): void {
    this.revision++;
    this.selected = row;
    this.runRows = [];
    this.nextCursor = undefined;
    this.canPage = false;
    this.loading = false;
    this.problem = '';
    this.refresh();
  }

  private openRun(row: AutomationRun): void {
    this.runDetail = row;
    this.runOpen = true;
    this.rpc().readRun(row.automationId, row.id).then(result => {
      if (this.visible && this.runOpen && this.runDetail?.id === row.id && result) {
        this.runDetail = result;
      }
    }).catch(() => {});
  }

  private async prepareForm(row?: Automation): Promise<void> {
    this.editing = row;
    this.pendingCreate = undefined;
    this.formName = row?.name ?? '';
    this.formPrompt = row?.prompt ?? '';
    this.formEnabled = row?.enabled ?? false;
    this.formChangeTime = !row;
    this.formClock = '09:00';
    this.formDay = -1;
    this.formBot = false;
    this.botIndex = 0;
    this.workspaceIndex = 0;
    this.agentIndex = 0;
    this.formProblem = '';
    this.formOpen = true;
    if (!row) {
      const epoch = this.epoch;
      const host = this.service!.rpcFor(this.hostId);
      const results = await Promise.all([
        host.readWorktrees().catch(() => undefined),
        host.listBots().catch(() => undefined)
      ]);
      if (this.visible && this.formOpen && !this.editing && epoch === this.epoch) {
        this.workspaces = (results[0]?.worktrees ?? []).filter(tree => !tree.isArchived);
        this.bots = results[1]?.bots ?? [];
        if (!results[0] && !results[1]) {
          this.formProblem = '没有读到可以运行任务的工作区或 Bot。';
        }
      }
    }
  }

  private async save(): Promise<void> {
    if (this.busy || !this.online || !this.formName.trim() || !this.formPrompt.trim()) {
      return;
    }
    const schedule = this.formChangeTime ?
      nextAutomationSchedule(this.formClock, this.formDay, i18n.getTimeZone().getID()) : undefined;
    if (this.formChangeTime && !schedule) {
      this.formProblem = '请输入有效时间，例如 09:30。';
      return;
    }
    const row = this.editing;
    const name = this.formName.trim();
    const prompt = this.formPrompt.trim();
    const target = this.formBot ? this.bots[this.botIndex] : this.workspaces[this.workspaceIndex];
    if (!row && (!target || !schedule)) {
      this.formProblem = '请选择工作区或 Bot 与运行时间。';
      return;
    }
    this.busy = true;
    this.formProblem = '';
    try {
      let saved: Automation;
      if (row) {
        const changes: AutomationChanges = { name, prompt, enabled: this.formEnabled,
          rrule: schedule?.rrule, dtstart: schedule?.dtstart, timezone: schedule?.timezone };
        saved = await this.rpc().update(row.id, changes);
      } else {
        const request: AutomationCreate = this.pendingCreate ?? {
          name, prompt, enabled: this.formEnabled, rrule: schedule!.rrule, dtstart: schedule!.dtstart,
          timezone: schedule!.timezone, creationKey: util.generateRandomUUID(true),
          agentId: (this.formBot ? this.bots[this.botIndex]?.agent : undefined) || AGENTS[this.agentIndex],
          workspace: this.formBot ? undefined : 'id:' + target.id,
          repo: this.formBot ? undefined : 'id:' + this.workspaces[this.workspaceIndex].repoId,
          workspaceMode: this.formBot ? undefined : 'existing',
          bot: this.formBot ? { botId: target.id, runsIn: 'new', resultsTo: 'none' } : undefined
        };
        this.pendingCreate = request;
        saved = await this.rpc().create(request);
      }
      if (this.visible) {
        this.pendingCreate = undefined;
        this.formOpen = false;
        this.open(saved);
      }
    } catch (error) {
      if (this.visible) {
        this.formProblem = friendlyError(error as Error, '保存结果待核对。可以用同一个请求重试。');
      }
    } finally {
      this.busy = false;
    }
  }

  private async act(action: string): Promise<void> {
    const row = this.selected;
    if (!row || !this.online || this.busy) {
      return;
    }
    this.busy = true;
    this.problem = '';
    try {
      if (action === 'run') {
        const run = await this.rpc().run(row.id);
        if (this.visible && this.selected?.id === row.id) {
          this.runRows = [run, ...this.runRows.filter(previous => previous.id !== run.id)];
        }
      } else if (action === 'enable') {
        const updated = await this.rpc().update(row.id, { enabled: !row.enabled });
        if (this.visible && this.selected?.id === row.id) {
          this.selected = updated;
        }
      } else {
        await this.rpc().remove(row.id);
        if (this.visible && this.selected?.id === row.id) {
          this.open();
        }
      }
    } catch (error) {
      if (this.visible) {
        this.problem = friendlyError(error as Error, '操作结果待核对。请查看执行记录后再重试。');
      }
    } finally {
      this.busy = false;
      if (this.visible && action !== 'remove') {
        this.refresh();
      }
    }
  }

  private requestDelete(): void {
    if (!this.selected || this.busy) {
      return;
    }
    this.getUIContext().showAlertDialog({ title: '删除自动化？', message: this.selected.name,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.orca_danger'), action: () => this.act('remove') } });
  }

  private runStatus(status: string): string {
    switch (status) {
      case 'completed':
      case 'succeeded': return '成功';
      case 'running': return '运行中';
      case 'failed': return '失败';
      case 'cancelled':
      case 'canceled': return '已取消';
      case 'queued': return '排队中';
      default: return status;
    }
  }

  @Builder
  targetFields() {
    Select([{ value: '工作区' }, { value: 'Bot' }]).selected(this.formBot ? 1 : 0)
      .value(this.formBot ? 'Bot' : '工作区').width('100%').onSelect(index => this.formBot = index === 1)
    if (this.formBot) {
      Select(this.bots.map((bot): SelectOption => ({ value: bot.name }))).selected(this.botIndex)
        .value(this.bots[this.botIndex]?.name ?? '暂无可用 Bot').width('100%').onSelect(index => this.botIndex = index)
    } else {
      Select(this.workspaces.map((tree): SelectOption => ({ value: worktreeTitle(tree) }))).selected(this.workspaceIndex)
        .value(this.workspaces[this.workspaceIndex] ? worktreeTitle(this.workspaces[this.workspaceIndex]) : '暂无可用工作区')
        .width('100%').onSelect(index => this.workspaceIndex = index)
      Select(AGENT_NAMES.map((label): SelectOption => ({ value: label }))).selected(this.agentIndex).value(AGENT_NAMES[this.agentIndex])
        .width('100%').onSelect(index => this.agentIndex = index)
    }
  }

  @Builder
  form() {
    Column({ space: 10 }) {
      Button(this.pendingCreate ? '用原请求重试' : '保存自动化').width('100%')
        .enabled(this.online && !this.busy && !!this.formName.trim() && !!this.formPrompt.trim())
        .onClick(() => this.save()).focusBox(actionFocus(true))
      if (this.formProblem) {
        Notice({ title: this.formProblem })
      }
      if (!this.pendingCreate) {
        Scroll() {
          Column({ space: 9 }) {
            TextInput({ text: this.formName, placeholder: '任务名称' }).maxLength(160)
              .onChange(text => this.formName = text)
            TextArea({ text: this.formPrompt, placeholder: '要执行的任务' }).maxLength(12000).height(88)
              .onChange(text => this.formPrompt = text)
            if (!this.editing) {
              this.targetFields()
            } else {
              Row() {
                Text('更改运行时间').layoutWeight(1).fontColor($r('app.color.orca_ink'))
                Toggle({ type: ToggleType.Switch, isOn: this.formChangeTime })
                  .onChange(on => this.formChangeTime = on)
              }.width('100%')
            }
            if (this.formChangeTime) {
              Select(SCHEDULE_OPTIONS)
                .selected(this.formDay + 1).value(this.formDay === -1 ? '每天' : '每周' + WEEK[this.formDay].slice(2))
                .width('100%').onSelect(index => this.formDay = index - 1)
              TextInput({ text: this.formClock, placeholder: '运行时间，例如 09:00' }).maxLength(5)
                .onChange(text => this.formClock = text)
            }
            Row() {
              Text('启用计划').layoutWeight(1).fontColor($r('app.color.orca_ink'))
              Toggle({ type: ToggleType.Switch, isOn: this.formEnabled }).onChange(on => this.formEnabled = on)
            }.width('100%')
          }.width('100%').alignItems(HorizontalAlign.Start).enabled(!this.busy)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      } else {
        Text(this.pendingCreate.name).layoutWeight(1).fontColor($r('app.color.orca_ink'))
      }
    }.width('100%').height('100%').padding(16)
  }

  @Builder
  runSheet() {
    Scroll() {
      Column({ space: 10 }) {
        Text(this.runStatus(this.runDetail?.status ?? '')).fontSize(16).fontColor($r('app.color.orca_ink'))
        if (this.runDetail?.error) {
          Text(this.runDetail.error).fontColor($r('app.color.orca_danger')).copyOption(CopyOptions.LocalDevice)
        }
        Text(this.runDetail?.outputSnapshot?.content || '暂时没有运行输出')
          .fontSize(14).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
        if (this.runDetail?.outputSnapshot?.truncated) {
          Text('输出过长，当前显示部分内容').fontSize(12).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  build() {
    Column() {
      PageTitle({ title: this.selected?.name ?? '自动化', showBack: !!this.selected || !this.root, onBack: () => {
        if (!this.busy) { this.selected ? this.open() : this.onBack(); }
      } })
      Row({ space: 4 }) {
        if (this.root && this.hostId && !this.selected) {
          HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
            .enabled(!this.busy).constraintSize({ maxWidth: '62%' })
        }
        Blank()
        IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: '刷新', available: this.online && !this.busy,
          action: () => { this.problem = ''; this.refresh(); } })
        if (this.selected) {
          IconButton({ glyph: $r('app.media.ui_play'), label: '立即运行', available: this.online && !this.busy,
            action: () => this.act('run') })
          IconButton({ glyph: this.selected.enabled ? $r('app.media.ui_pause') : $r('app.media.ui_check'),
            label: this.selected.enabled ? '暂停' : '启用', available: this.online && !this.busy,
            action: () => this.act('enable') })
          IconButton({ glyph: $r('app.media.ui_pencil'), label: '编辑', available: this.online && !this.busy,
            action: () => this.prepareForm(this.selected) })
          IconButton({ glyph: $r('app.media.ui_trash_2'), label: '删除', danger: true, available: this.online && !this.busy,
            action: () => this.requestDelete() })
        } else {
          IconButton({ glyph: $r('app.media.ui_plus'), label: '新建自动化', solid: true,
            available: this.online && !this.busy, action: () => this.prepareForm() })
        }
      }.width('100%').padding({ left: 10, right: 10, bottom: 8 })
        .bindSheet($$this.formOpen, this.form(), { title: { title: this.editing ? '编辑自动化' : '新建自动化' },
          height: '75%', onWillDismiss: (action: DismissSheetAction) => { if (!this.busy) { action.dismiss(); } } })
      if (!this.online || this.problem) {
        Notice({ title: this.online ? this.problem : '等待连接电脑' })
      }
      Scroll() {
        Column({ space: 8 }) {
          if (this.selected) {
            Text(this.selected.enabled ? '已启用' : '已暂停').fontColor($r('app.color.orca_muted')).fontSize(13)
            if (this.selected.enabled && this.selected.nextRunAt > 0) {
              Text('下次运行  ' + new Date(this.selected.nextRunAt).toLocaleString())
                .fontColor($r('app.color.orca_ink')).fontSize(14)
            }
            Text(this.selected.prompt).fontColor($r('app.color.orca_ink')).fontSize(14)
            Text('运行记录').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            ForEach(this.runRows, (run: AutomationRun) => {
              Button((run.title || '运行') + ' · ' + this.runStatus(run.status) + ' · ' +
                new Date(run.createdAt).toLocaleString()).width('100%').constraintSize({ minHeight: 46 })
                .onClick(() => this.openRun(run)).focusBox(actionFocus())
            }, (run: AutomationRun) => run.id + ':' + run.status)
            if (this.canPage) {
              Button('更早记录').enabled(!this.loading && this.online).onClick(() => this.refresh(true))
            } else if (!this.runRows.length) {
              Notice({ title: this.loading ? '正在读取运行记录' : '还没有运行记录' })
            }
          } else {
            ForEach(this.automations, (row: Automation) => {
              IconListRow({ glyph: $r('app.media.ui_zap'), label: row.name, detail: row.enabled ? '已启用' : '已暂停',
                action: () => this.open(row) }).backgroundColor($r('app.color.orca_panel')).borderRadius(11)
            }, (row: Automation) => row.id + ':' + row.name + ':' + row.enabled)
            if (!this.automations.length) {
              Notice({ title: this.loading ? '正在读取自动化' : '还没有自动化任务' })
            }
          }
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.runOpen, this.runSheet(), { title: { title: '运行详情' }, height: '65%' })
  }
}
