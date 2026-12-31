import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { OrcaClientService } from '../app/OrcaClientService';
import { Automation, AutomationChanges, AutomationCreate, AutomationProject, AutomationRpc, AutomationRun,
  filterAutomationsByBot, nextAutomationSchedule, preferredBotIndex } from '../rpc/AutomationRpc';
import { formatRelativeTime } from '../rpc/BotRpc';
import { DesktopBot, Worktree } from '../rpc/RuntimeRpc';
import { createUnconfirmed } from './models/BotCreateTargets';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, HostSwitcher, Notice, actionFocus } from './Chrome';
import { IconButton, UiIcon } from './IconControls';
import { automationRunSemanticStatus, withGestureBottom } from './models/Batch1Polish';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { friendlyError } from './models/Presentation';
import { worktreeTitle } from './models/RecentWorktrees';
import { DIVIDER_INSET_ICON, DIVIDER_INSET_TEXT, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { HarnessIcon } from './primitives/HarnessIcon';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import { surfaceShadow, surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import {
  META,
  NAV_TITLE,
  PAGE_TITLE,
  ROW_SUBTITLE,
  ROW_TITLE_MEDIUM,
  SECTION_HEADER,
  TABULAR_NUMS_FEATURE,
  lineHeightFp
} from './theme/Typography';

function weekDays(): string[] {
  return [localized($r('app.string.weekday_0')), localized($r('app.string.weekday_1')),
    localized($r('app.string.weekday_2')), localized($r('app.string.weekday_3')),
    localized($r('app.string.weekday_4')), localized($r('app.string.weekday_5')),
    localized($r('app.string.weekday_6'))];
}
function scheduleText(row: Automation): string {
  const day = /BYDAY=([A-Z,]+)/.exec(row.rrule)?.[1]?.split(',')[0];
  const hour = Number(/BYHOUR=(\d+)/.exec(row.rrule)?.[1] ?? new Date(row.dtstart).getHours());
  const minute = Number(/BYMINUTE=(\d+)/.exec(row.rrule)?.[1] ?? new Date(row.dtstart).getMinutes());
  const clock = hour.toString().padStart(2, '0') + ':' + minute.toString().padStart(2, '0');
  if (row.rrule.includes('FREQ=DAILY') || !day) {
    return localizedArgs($r('app.string.auto_weekly'), weekDays()[new Date(row.dtstart).getDay()])
      .replace(localized($r('app.string.weekday_0')), localized($r('app.string.auto_daily')).replace('%s', ''))
      + ' ' + clock;
  }
  const index = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'].indexOf(day);
  return localizedArgs($r('app.string.auto_weekly'), weekDays()[index < 0 ? 0 : index]) + ' ' + clock;
}
const AGENTS = ['codex', 'claude', 'antigravity'];
const AGENT_NAMES = ['Codex', 'Claude Code', 'Antigravity'];
function scheduleOptions(): SelectOption[] {
  return [{ value: localized($r('app.string.auto_daily')) },
    ...weekDays().map((day: string): SelectOption => ({ value: localizedArgs($r('app.string.auto_weekly'), day) }))];
}

@Component
export struct AutomationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop root: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @Prop initialBotId: string = '';
  @Prop initialBotName: string = '';
  onSwitchHost: (host: HostProfile) => void = () => {};
  onBack: () => void = () => {};
  @State private activeBotFilterId: string = '';
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private automations: Automation[] = [];
  @State private projects: AutomationProject[] = [];
  @State private selected?: Automation = undefined;
  @State private autoTab: string = 'automations';
  @State private searchQuery: string = '';
  @State private historyOnly: boolean = false;
  private readonly detailScroll = new Scroller();
  @State private runRows: AutomationRun[] = [];
  @State private allRuns: AutomationRun[] = [];
  @State private runsLoading: boolean = false;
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
  @State private formRunMode: string = 'new_per_run';
  @State private botIndex: number = 0;
  @State private workspaceIndex: number = 0;
  @State private agentIndex: number = 0;
  @State private projectIndex: number = 0;
  @State private workspaces: Worktree[] = [];
  @State private bots: DesktopBot[] = [];
  @State private editing?: Automation = undefined;
  @State private pendingCreate?: AutomationCreate = undefined;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  private nextCursor?: string;
  private visible = false;
  private epoch = 0;
  private revision = 0;
  private stopWatching?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.activeBotFilterId = this.initialBotId;
    this.stopWatching = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.revision++;
    this.runsLoading = false;
    this.epoch = 0;
    this.stopWatching?.();
  }

  private hostChanged(): void {
    this.revision++;
    this.epoch = 0;
    this.loading = false;
    this.automations = [];
    this.projects = [];
    this.allRuns = [];
    this.runsLoading = false;
    this.selected = undefined;
    this.historyOnly = false;
    this.runRows = [];
    this.runDetail = undefined;
    this.runOpen = false;
    this.formOpen = false;
    this.pendingCreate = undefined;
    this.editing = undefined;
    this.activeBotFilterId = '';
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
      this.runsLoading = false;
    } else if (host && host.connectionEpoch !== this.epoch) {
      this.epoch = host.connectionEpoch;
      this.loading = false;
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
    this.runsLoading = false;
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
        const results = await Promise.all([this.rpc().list(), this.rpc().projects().catch(() => [])]);
        if (this.visible && revision === this.revision) {
          this.automations = results[0];
          this.projects = results[1];
          this.loadAllRuns();
        }
      }
    } catch (error) {
      if (this.visible && revision === this.revision) {
        this.problem = friendlyError(error as Error, localized($r('app.string.auto_read_failed')));
      }
    } finally {
      if (this.visible && revision === this.revision) {
        this.loading = false;
      }
    }
  }

  private filteredAutomations(): Automation[] {
    return filterAutomationsByBot(this.automations, this.activeBotFilterId);
  }

  private visibleAutomations(): Automation[] {
    const scoped = this.filteredAutomations();
    const query = this.searchQuery.trim().toLowerCase();
    return query ? scoped.filter(row =>
      row.name.toLowerCase().includes(query) || row.prompt.toLowerCase().includes(query)) : scoped;
  }

  private filterBotLabel(): string {
    if (this.initialBotName && this.activeBotFilterId === this.initialBotId) {
      return this.initialBotName;
    }
    const found = this.bots.find(bot => bot.id === this.activeBotFilterId);
    return found ? found.name : this.activeBotFilterId;
  }

  private projectText(row: Automation): string {
    const project = this.projects.find(item => item.id === row.projectId);
    return project ? project.displayName : localized($r('app.string.auto_unavailable'));
  }

  private agentText(row: Automation): string {
    const index = AGENTS.indexOf(row.agentId);
    return index >= 0 ? AGENT_NAMES[index] : row.agentId;
  }

  private workspaceText(row: Automation): string {
    if (!row.workspaceId) {
      return localized($r('app.string.auto_unavailable'));
    }
    const tree = this.workspaces.find(item => item.id === row.workspaceId);
    return tree ? worktreeTitle(tree) : row.workspaceId;
  }

  @Builder
  infoRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label).fontSize(15).fontColor($r('app.color.orca_ink'))
      Blank()
      Text(value).fontSize(14).fontColor($r('app.color.orca_secondary')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').constraintSize({ minHeight: 46 }).padding({ left: 16, right: 16 })
  }

  private clearBotFilter(): void {
    this.activeBotFilterId = '';
    if (!this.loading) {
      this.runsLoading = false;
      this.loadAllRuns();
    }
  }

  private async loadAllRuns(): Promise<void> {
    if (!this.visible || !this.online || this.runsLoading) {
      return;
    }
    const hostId = this.hostId;
    const epoch = this.epoch;
    const revision = this.revision;
    const filter = this.activeBotFilterId;
    const current = (): boolean => this.visible && this.online && hostId === this.hostId &&
      epoch === this.epoch && revision === this.revision && filter === this.activeBotFilterId;
    this.runsLoading = true;
    try {
      const rpc = this.rpc();
      const all: AutomationRun[] = [];
      for (const row of this.filteredAutomations()) {
        if (!current()) return;
        try {
          const page = await rpc.runs(row.id);
          if (!current()) return;
          all.push(...page.runs);
        } catch {
          if (!current()) return;
          // One automation can be unavailable while others still have history.
        }
      }
      if (current()) this.allRuns = all.sort((left, right) => right.createdAt - left.createdAt);
    } catch {
      // The host may have been removed before the RPC was acquired.
    } finally {
      if (current()) this.runsLoading = false;
    }
  }

  private automationName(id: string): string {
    const row = this.automations.find(item => item.id === id);
    return row ? row.name : id;
  }

  private toggleRow(row: Automation): void {
    this.selected = row;
    this.act('enable').finally(() => {
      this.selected = undefined;
      this.refresh();
    });
  }

  private open(row?: Automation): void {
    this.revision++;
    this.selected = row;
    this.historyOnly = false;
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
    const prefillBotId = !row ? this.activeBotFilterId : '';
    this.formBot = !!prefillBotId;
    this.formRunMode = row?.workspaceMode === 'existing' ? (row.reuseSession ? 'reuse' : 'existing') : 'new_per_run';
    this.botIndex = prefillBotId ? preferredBotIndex(this.bots, prefillBotId) : 0;
    this.workspaceIndex = 0;
    this.agentIndex = 0;
    this.projectIndex = Math.max(0, this.projects.findIndex(item => item.id === row?.projectId));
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
        if (prefillBotId) {
          this.botIndex = preferredBotIndex(this.bots, prefillBotId);
        }
        if (!results[0] && !results[1]) {
          this.formProblem = localized($r('app.string.auto_no_targets'));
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
      this.formProblem = localized($r('app.string.auto_invalid_time'));
      return;
    }
    const row = this.editing;
    const name = this.formName.trim();
    const prompt = this.formPrompt.trim();
    const target = this.formBot ? this.bots[this.botIndex] : this.workspaces[this.workspaceIndex];
    if (!row && (!target || !schedule)) {
      this.formProblem = localized($r('app.string.auto_select_target'));
      return;
    }
    this.busy = true;
    this.formProblem = '';
    try {
      let saved: Automation;
      if (row) {
        const changes: AutomationChanges = { name, prompt, enabled: this.formEnabled,
          rrule: schedule?.rrule, dtstart: schedule?.dtstart, timezone: schedule?.timezone };
        if (!this.formBot) {
          changes.workspaceMode = this.formRunMode === 'new_per_run' ? 'new_per_run' : 'existing';
          changes.reuseSession = this.formRunMode === 'reuse';
        }
        saved = await this.rpc().update(row.id, changes);
      } else {
        const request: AutomationCreate = this.pendingCreate ?? {
          name, prompt, enabled: this.formEnabled, rrule: schedule!.rrule, dtstart: schedule!.dtstart,
          timezone: schedule!.timezone, creationKey: util.generateRandomUUID(true),
          agentId: (this.formBot ? this.bots[this.botIndex]?.agent : undefined) || AGENTS[this.agentIndex],
          workspace: this.formBot || this.formRunMode === 'new_per_run' ? undefined : 'id:' + target.id,
          repo: this.formBot ? undefined : 'id:' + this.workspaces[this.workspaceIndex].repoId,
          workspaceMode: this.formBot ? undefined : this.formRunMode === 'new_per_run' ? 'new_per_run' : 'existing',
          projectId: this.projects[this.projectIndex]?.id,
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
        this.formProblem = friendlyError(error as Error, localized($r('app.string.auto_save_pending')));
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
        const result = await this.rpc().runResult(row.id);
        if (this.visible && this.selected === row) {
          if (result.status === 'confirmed' && result.value) {
            const run = result.value;
            this.runRows = [run, ...this.runRows.filter(previous => previous.id !== run.id)];
          } else {
            this.problem = localized(result.status === 'refused' ? $r('app.string.remembered_write_refused') :
              $r('app.string.remembered_write_unknown_run'));
          }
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
      if (this.visible && this.selected === row) {
        this.problem = action === 'run' && createUnconfirmed(error as Error) ?
          localized($r('app.string.remembered_write_unknown_run')) :
          friendlyError(error as Error, localized($r('app.string.auto_op_pending')));
      }
    } finally {
      this.busy = false;
      if (this.visible && action !== 'remove' && !this.problem) {
        this.refresh();
      }
    }
  }

  private detailMenu(): MenuElement[] {
    const row = this.selected;
    const epoch = this.epoch;
    const current = (): boolean => this.visible && this.online && !this.busy && this.selected === row &&
      this.epoch === epoch;
    return [
      { value: localized($r('app.string.auto_edit')), action: () => {
        if (row && current()) this.prepareForm(row);
      } },
      { value: localized($r('app.string.auto_all_runs')), action: () => {
        if (!current()) return;
        this.historyOnly = true;
        this.detailScroll.scrollTo({ xOffset: 0, yOffset: 0 });
      } },
      { value: localized($r('app.string.auto_delete')), action: () => {
        if (current()) this.requestDelete();
      } }
    ];
  }

  private requestDelete(): void {
    if (!this.selected || this.busy) {
      return;
    }
    const selected = this.selected;
    const epoch = this.epoch;
    this.getUIContext().showAlertDialog({ title: localized($r('app.string.auto_delete_title')), message: this.selected.name,
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.action_delete')), fontColor: $r('app.color.orca_danger'), action: () => {
        if (this.visible && this.selected === selected && this.epoch === epoch) this.act('remove');
      } } });
  }

  private runSummaryText(run: AutomationRun): string {
    const status = this.runStatus(run.status);
    if (run.error?.trim()) {
      return status + ' · ' + run.error.trim();
    }
    if (run.title?.trim()) {
      return status + ' · ' + run.title.trim();
    }
    return status;
  }

  private runStatus(status: string): string {
    switch (status) {
      case 'completed':
      case 'succeeded': return localized($r('app.string.auto_status_success'));
      case 'running': return localized($r('app.string.auto_status_running'));
      case 'failed': return localized($r('app.string.auto_status_failed'));
      case 'cancelled':
      case 'canceled': return localized($r('app.string.auto_status_canceled'));
      case 'queued': return localized($r('app.string.auto_status_queued'));
      default: return status;
    }
  }

  @Builder
  runIndicator(status: string) {
    Stack({ alignContent: Alignment.Center }) {
      if (automationRunSemanticStatus(status) === 'working') {
        WorkingSpinnerRing({ ringSize: 16, label: this.runStatus(status) })
      } else {
        SemanticStatusDot({ status: automationRunSemanticStatus(status), dotSize: 8, label: this.runStatus(status) })
      }
    }.width(18).height(21).flexShrink(0)
  }

  @Builder
  targetFields() {
    Column() {
      Row({ space: 8 }) {
        Text($r('app.string.auto_bot_or_project')).fontSize(15).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
        Select([{ value: localized($r('app.string.auto_workspace')) }, { value: 'Bot' }]).selected(this.formBot ? 1 : 0)
          .value(this.formBot ? 'Bot' : localized($r('app.string.auto_workspace')))
          .onSelect(index => this.formBot = index === 1)
      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
      GroupedDivider({ insetStart: 12 })
      Row({ space: 8 }) {
        Text($r('app.string.auto_project')).fontSize(15).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
        Select(this.projects.map((item): SelectOption => ({ value: item.displayName }))).selected(this.projectIndex)
          .value(this.projects[this.projectIndex]?.displayName ?? localized($r('app.string.auto_unavailable')))
          .onSelect(index => this.projectIndex = index)
      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
      GroupedDivider({ insetStart: 12 })
      Row({ space: 8 }) {
        if (this.formBot) {
          Select(this.bots.map((bot): SelectOption => ({ value: bot.name }))).selected(this.botIndex)
            .value(this.bots[this.botIndex]?.name ?? localized($r('app.string.auto_no_bots')))
            .layoutWeight(1).onSelect(index => this.botIndex = index)
        } else {
          Select(this.workspaces.map((tree): SelectOption => ({ value: worktreeTitle(tree) }))).selected(this.workspaceIndex)
            .value(this.workspaces[this.workspaceIndex] ? worktreeTitle(this.workspaces[this.workspaceIndex]) :
              localized($r('app.string.auto_no_workspaces'))).layoutWeight(1)
            .onSelect(index => this.workspaceIndex = index)
        }
      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
      GroupedDivider({ insetStart: 12 })
      Row({ space: 8 }) {
        Text($r('app.string.auto_run_location')).fontSize(15).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
        Select([{ value: localized($r('app.string.auto_new_chat_each')) },
          { value: localized($r('app.string.auto_reuse_existing')) }])
          .selected(this.formRunMode === 'new_per_run' ? 0 : 1)
          .value(this.formRunMode === 'new_per_run' ? localized($r('app.string.auto_new_chat_each')) :
            localized($r('app.string.auto_reuse_existing')))
          .enabled(!this.formBot)
          .onSelect(index => this.formRunMode = index === 1 ? 'reuse' : 'new_per_run')
      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
      GroupedDivider({ insetStart: 12 })
      Row({ space: 8 }) {
        Text($r('app.string.auto_agent')).fontSize(15).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
        Select(AGENT_NAMES.map((label): SelectOption => ({ value: label }))).selected(this.agentIndex)
          .value(AGENT_NAMES[this.agentIndex]).onSelect(index => this.agentIndex = index)
      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
    }.width('100%')
  }

  @Builder
  form() {
    Column() {
      Row({ space: 8 }) {
        Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
          .height(44).flexShrink(0).constraintSize({ maxWidth: '40%' }).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control)
          .focusBox(actionFocus())
          .onClick(() => this.formOpen = false)
        Column({ space: 2 }) {
          Text(this.editing ? localized($r('app.string.auto_edit_title')) : localized($r('app.string.auto_new')))
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.formName || localized($r('app.string.auto_new'))).fontSize(12).fontColor($r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Button(this.pendingCreate ? localized($r('app.string.action_retry')) :
          localized($r('app.string.auto_save_short')), { type: ButtonType.Normal })
          .accessibilityText(this.pendingCreate ? $r('app.string.auto_retry_original') : $r('app.string.auto_save_short'))
          .height(44).flexShrink(0).constraintSize({ maxWidth: '40%' }).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).fontWeight(FontWeight.Medium)
          .fontColor(this.online && !this.busy && !!this.formName.trim() && !!this.formPrompt.trim() ?
            $r('app.color.orca_accent') : $r('app.color.orca_muted'))
          .enabled(this.online && !this.busy && !!this.formName.trim() && !!this.formPrompt.trim())
          .focusBox(actionFocus())
          .onClick(() => this.save())
      }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 4, right: 4, bottom: 8 })
      if (this.formProblem) {
        Notice({ title: this.formProblem })
      }
      Scroll() {
        Column({ space: 12 }) {
          GroupedCard() {
            Column() {
              Column({ space: 6 }) {
                Text($r('app.string.auto_name_label')).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
                TextInput({ text: this.formName, placeholder: localized($r('app.string.auto_name_placeholder')) })
                  .maxLength(160).height(44).fontSize(16)
                  .fontColor($r('app.color.orca_ink')).placeholderColor($r('app.color.orca_muted'))
                  .padding({ left: 12, right: 12 })
                  .backgroundColor($r('app.color.orca_raised'))
                  .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
                  .borderRadius(RADIUS.control).focusBox(actionFocus())
                  .onChange(text => this.formName = text)
              }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
              GroupedDivider({ insetStart: 12 })
              Column({ space: 6 }) {
                Text($r('app.string.auto_what_it_does')).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
                TextArea({ text: this.formPrompt, placeholder: localized($r('app.string.auto_prompt_placeholder')) })
                  .barState(BarState.Off).maxLength(12000).height(132).fontSize(16)
                  .fontColor($r('app.color.orca_ink')).placeholderColor($r('app.color.orca_muted'))
                  .padding(12)
                  .backgroundColor($r('app.color.orca_raised'))
                  .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
                  .borderRadius(RADIUS.control).focusBox(actionFocus())
                  .onChange(text => this.formPrompt = text)
              }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
            }.width('100%')
          }
          Text($r('app.string.auto_run_timing')).fontSize(13).fontColor($r('app.color.orca_muted'))
            .width('100%').padding({ left: 4 })
          GroupedCard() {
            Column() {
              Row({ space: 8 }) {
                Text($r('app.string.auto_cadence')).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                Select(scheduleOptions()).selected(this.formDay + 1)
                  .value(this.formDay === -1 ? localized($r('app.string.auto_daily')) : localized($r('app.string.auto_weekly_only')))
                  .onSelect(index => this.formDay = index - 1)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
              GroupedDivider({ insetStart: 12 })
              Row({ space: 8 }) {
                Text($r('app.string.auto_day')).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                Select(weekDays().map((day): SelectOption => ({ value: day })))
                  .selected(this.formDay < 0 ? 0 : this.formDay)
                  .value(this.formDay < 0 ? localized($r('app.string.auto_daily')) : weekDays()[this.formDay])
                  .onSelect(index => this.formDay = index)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
              GroupedDivider({ insetStart: 12 })
              Row({ space: 8 }) {
                Text($r('app.string.auto_time')).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                TextInput({ text: this.formClock, placeholder: '09:00' }).width(100).height(44).maxLength(5)
                  .backgroundColor($r('app.color.orca_raised'))
                  .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
                  .borderRadius(RADIUS.control)
                  .onChange(text => this.formClock = text)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8 })
            }.width('100%')
          }
          Text($r('app.string.auto_run_settings')).fontSize(13).fontColor($r('app.color.orca_muted'))
            .width('100%').padding({ left: 4 })
          GroupedCard() {
            this.targetFields()
          }
          GroupedCard() {
            Column() {
              Row() {
                Text($r('app.string.auto_change_time')).layoutWeight(1).fontSize(15).fontColor($r('app.color.orca_ink'))
                Toggle({ type: ToggleType.Switch, isOn: this.formChangeTime })
                  .onChange(on => this.formChangeTime = on)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 10 })
              GroupedDivider({ insetStart: 12 })
              Row() {
                Text(this.editing ? $r('app.string.auto_enable_label') : $r('app.string.auto_enable_schedule'))
                  .layoutWeight(1).fontSize(15).fontColor($r('app.color.orca_ink'))
                Toggle({ type: ToggleType.Switch, isOn: this.formEnabled })
                  .onChange(on => this.formEnabled = on)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 10 })
            }.width('100%')
          }
        }.width('100%').alignItems(HorizontalAlign.Start).enabled(!this.busy)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding(16)
  }

  @Builder
  runSheet() {
    Scroll() {
      Column({ space: 12 }) {
        GroupedCard() {
          Column() {
            Row({ space: 12 }) {
              this.runIndicator(this.runDetail?.status ?? '')
              Column({ space: 2 }) {
                Text(this.runStatus(this.runDetail?.status ?? ''))
                  .fontSize(ROW_TITLE_MEDIUM.fontSize).lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                  .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                if (this.runDetail?.createdAt && formatRelativeTime(this.runDetail.createdAt)) {
                  Text(formatRelativeTime(this.runDetail.createdAt))
                    .fontSize(META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
                    .fontColor($r('app.color.orca_muted'))
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
            GroupedDivider({ insetStart: 14 })
            Row({ space: 8 }) {
              Text(t('page_ui_run_target', '目标'))
                .fontSize(ROW_SUBTITLE.fontSize).fontColor($r('app.color.orca_secondary'))
              Text(this.runDetail ? this.automationName(this.runDetail.automationId) : '')
                .fontSize(ROW_SUBTITLE.fontSize).fontColor($r('app.color.orca_ink'))
                .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .textAlign(TextAlign.End)
            }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 14, right: 14 })
          }.width('100%')
        }
        if (this.runDetail?.error?.trim()) {
          Text(t('page_ui_run_error', '错误')).fontSize(13).fontColor($r('app.color.orca_secondary'))
            .width('100%').padding({ left: 4 })
          GroupedCard({ contentPadding: 12 }) {
            Text(this.runDetail.error).fontSize(14).lineHeight('21fp')
              .fontColor($r('app.color.orca_danger')).copyOption(CopyOptions.LocalDevice).width('100%')
          }
        }
        Text(t('page_ui_run_output', '输出')).fontSize(13).fontColor($r('app.color.orca_secondary'))
          .width('100%').padding({ left: 4 })
        GroupedCard({ contentPadding: 12 }) {
          Text(this.runDetail?.outputSnapshot?.content || localized($r('app.string.auto_no_output')))
            .fontSize(14).lineHeight('21fp').fontColor($r('app.color.orca_ink'))
            .copyOption(CopyOptions.LocalDevice).width('100%')
        }
        if (this.runDetail?.outputSnapshot?.truncated) {
          Text($r('app.string.auto_output_partial')).fontSize(12).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  build() {
    Column() {
      Row() {
        if (!!this.selected || !this.root) {
          ActionIcon({
            glyph: $r('sys.symbol.chevron_left'),
            label: localized($r('app.string.action_back')),
            action: () => {
              if (!this.busy) {
                if (this.historyOnly) {
                  this.historyOnly = false;
                  this.detailScroll.scrollTo({ xOffset: 0, yOffset: 0 });
                } else {
                  this.selected ? this.open() : this.onBack();
                }
              }
            }
          })
        }
        Text(this.selected?.name ?? localized($r('app.string.auto_title')))
          .fontSize(this.selected ? NAV_TITLE.fontSize : PAGE_TITLE.fontSize)
          .lineHeight(lineHeightFp(this.selected ? NAV_TITLE : PAGE_TITLE))
          .fontWeight(this.selected ? NAV_TITLE.fontWeight : PAGE_TITLE.fontWeight)
          .letterSpacing(this.selected ? NAV_TITLE.letterSpacing : PAGE_TITLE.letterSpacing)
          .fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .padding({ left: (!!this.selected || !this.root) ? 0 : SCREEN_INSET })
        if (this.selected) {
          if (!this.historyOnly) {
            Button({ type: ButtonType.Normal }) {
              UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 20, tint: $r('app.color.orca_ink') })
            }.width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .accessibilityText($r('app.string.detail_more_actions')).enabled(this.online && !this.busy)
              .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).bindMenu(this.detailMenu())
          }
        } else {
          IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.auto_refresh')), available: this.online && !this.busy,
            action: () => { this.problem = ''; this.refresh(); } })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: this.selected ? 52 : 56 })
      .padding({ right: 8 })
      .alignItems(VerticalAlign.Center)
      .bindSheet($$this.formOpen, this.form(), { showClose: false, height: '88%',
        blurStyle: surfaceSheetBlurStyle(),
        backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
        onWillDismiss: (action: DismissSheetAction) => { if (!this.busy) { action.dismiss(); } } })

      if (this.root && this.hostId && !this.selected) {
        HostSwitcher({ service: this.service, hostId: this.hostId, compact: true, onSelect: this.onSwitchHost })
          .enabled(!this.busy).constraintSize({ maxWidth: '80%' }).alignSelf(ItemAlign.Start)
          .margin({ left: 12, bottom: 4 })
      }
      if (!this.online || this.problem) {
        Notice({ title: this.online ? this.problem : localized($r('app.string.auto_wait_connection')) })
      }
      Stack({ alignContent: Alignment.BottomEnd }) {
        Scroll(this.detailScroll) {
          Column({ space: 10 }) {
            if (this.selected) {
              if (!this.historyOnly) {
                Button($r('app.string.auto_run_now'), { type: ButtonType.Normal })
                  .width('100%').height(48).borderRadius(RADIUS.control)
                  .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
                  .enabled(this.online && !this.busy).focusBox(actionFocus(true)).onClick(() => this.act('run'))
                GroupedCard() {
                  Row({ space: 10 }) {
                    Text($r('app.string.auto_enable_label'))
                      .fontSize(ROW_TITLE_MEDIUM.fontSize).lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                      .fontColor($r('app.color.orca_ink')).layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.selected.enabled })
                      .selectedColor($r('app.color.orca_primary'))
                      .onChange(() => this.act('enable'))
                  }.width('100%').padding({ left: 16, right: 14, top: 12, bottom: 12 })
                }
                if (!this.selected.enabled || this.selected.nextRunAt <= 0) {
                  Text($r('app.string.auto_no_next')).fontSize(12).fontColor($r('app.color.orca_muted'))
                    .width('100%').padding({ left: 4 })
                }
                Text($r('app.string.auto_schedule'))
                  .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                  .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
                  .width('100%').padding({ left: 4, top: 6 })
                GroupedCard() {
                  this.infoRow(localized($r('app.string.auto_repeat')), scheduleText(this.selected))
                  GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
                  this.infoRow(localized($r('app.string.auto_agent')), this.agentText(this.selected))
                  GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
                  this.infoRow(localized($r('app.string.auto_project')), this.projectText(this.selected))
                  GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
                  this.infoRow(localized($r('app.string.auto_workspace_label')), this.workspaceText(this.selected))
                  GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
                  this.infoRow(localized($r('app.string.auto_run_location')),
                    this.selected.workspaceMode === 'existing' ?
                      (this.selected.reuseSession ? localized($r('app.string.auto_reuse_existing')) :
                        localized($r('app.string.auto_existing_workspace'))) :
                      localized($r('app.string.auto_new_chat_each')))
                }
                Text($r('app.string.auto_instruction'))
                  .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                  .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
                  .width('100%').padding({ left: 4, top: 6 })
                GroupedCard() {
                  Text(this.selected.prompt).fontColor($r('app.color.orca_ink')).fontSize(14).lineHeight(21)
                    .width('100%').padding(16)
                }
              }
              Text(this.historyOnly ? $r('app.string.auto_all_runs') : $r('app.string.auto_recent_runs'))
                .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
                .width('100%').padding({ left: 4, top: 6 })
              if (this.runRows.length) {
                GroupedCard() {
                  ForEach(this.runRows, (run: AutomationRun, index: number) => {
                    if (index > 0) {
                      GroupedDivider({ insetStart: 42 })
                    }
                    Button({ type: ButtonType.Normal }) {
                      Row({ space: 12 }) {
                        this.runIndicator(run.status)
                        Column({ space: 3 }) {
                          Text(this.runSummaryText(run))
                            .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                            .fontColor($r('app.color.orca_ink'))
                            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                        if (formatRelativeTime(run.createdAt)) {
                          Text(formatRelativeTime(run.createdAt))
                            .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                            .fontFeature(TABULAR_NUMS_FEATURE)
                            .fontColor($r('app.color.orca_muted')).flexShrink(0)
                        }
                        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
                      }.width('100%').alignItems(VerticalAlign.Center)
                    }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
                      .borderRadius(RADIUS.control)
                      .backgroundColor(Color.Transparent).onClick(() => this.openRun(run)).focusBox(actionFocus())
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  }, (run: AutomationRun) => run.id + ':' + run.status)
                }
              }
              if (this.canPage) {
                Button(localized($r('app.string.auto_earlier')), { type: ButtonType.Normal })
                  .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
                  .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                  .focusBox(actionFocus())
                  .enabled(!this.loading && this.online).onClick(() => this.refresh(true))
              } else if (!this.runRows.length) {
                Notice({ title: this.loading ? localized($r('app.string.auto_loading_runs')) : localized($r('app.string.auto_no_runs')) })
              }
            } else {
              if (this.activeBotFilterId) {
                Row({ space: 8 }) {
                  Text(localizedArgs($r('app.string.auto_filtered_by_bot'), this.filterBotLabel()))
                    .fontSize(13).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Button(localized($r('app.string.auto_show_all')), { type: ButtonType.Normal })
                    .constraintSize({ minHeight: 44 }).fontSize(13).padding({ left: 12, right: 12 })
                    .borderRadius(RADIUS.control)
                    .backgroundColor($r('app.color.orca_soft_accent')).fontColor($r('app.color.orca_accent'))
                    .focusBox(actionFocus())
                    .onClick(() => this.clearBotFilter())
                }.width('100%').padding({ left: 12, right: 8, top: 6, bottom: 6 })
                  .borderRadius(12).backgroundColor($r('app.color.orca_panel'))
              }
              if (this.filteredAutomations().length) {
                Text(localizedArgs($r('app.string.auto_scheduled'), this.filteredAutomations().length))
                  .fontSize(SECTION_HEADER.fontSize)
                  .lineHeight(lineHeightFp(SECTION_HEADER))
                  .fontWeight(SECTION_HEADER.fontWeight)
                  .fontFeature(TABULAR_NUMS_FEATURE)
                  .fontColor($r('app.color.orca_secondary'))
                  .width('100%').padding({ left: 4, top: 6 })
                GroupedCard() {
                  ForEach(this.visibleAutomations(), (row: Automation, index: number) => {
                    if (index > 0) {
                      GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                    }
                    Row({ space: 12 }) {
                      HarnessIcon({ harness: row.agentId, iconSize: 20, fallbackTint: $r('app.color.orca_secondary') })
                      Column({ space: 3 }) {
                        Text(row.name)
                          .fontSize(ROW_TITLE_MEDIUM.fontSize).lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                          .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                        Row({ space: 5 }) {
                          SymbolGlyph($r('sys.symbol.repeat')).fontSize(12).fontColor([$r('app.color.orca_brand_accent')])
                          Text(scheduleText(row))
                            .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                            .fontColor($r('app.color.orca_secondary'))
                        }
                      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                      Toggle({ type: ToggleType.Switch, isOn: row.enabled })
                        .selectedColor($r('app.color.orca_primary'))
                        .onChange(() => this.toggleRow(row))
                    }
                    .width('100%')
                    .constraintSize({ minHeight: 64 })
                    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                    .onClick(() => this.open(row))
                  }, (row: Automation) => row.id + ':' + row.name + ':' + row.enabled)
                }
              } else if (this.activeBotFilterId && !this.loading) {
                Notice({ title: localized($r('app.string.auto_empty_for_bot')),
                  action: localized($r('app.string.auto_show_all')),
                  onAction: () => this.clearBotFilter() })
              } else {
                Notice({ title: this.loading ? localized($r('app.string.auto_loading')) : localized($r('app.string.auto_empty')) })
              }
              Text($r('app.string.auto_recent_runs'))
                .fontSize(SECTION_HEADER.fontSize)
                .lineHeight(lineHeightFp(SECTION_HEADER))
                .fontWeight(SECTION_HEADER.fontWeight)
                .fontColor($r('app.color.orca_secondary'))
                .width('100%').padding({ left: 4, top: 8 })
              if (this.runsLoading && !this.allRuns.length) {
                Notice({ title: localized($r('app.string.auto_loading_runs')) })
              } else if (!this.allRuns.length) {
                Notice({ title: localized($r('app.string.auto_no_runs_yet')) })
              } else {
                GroupedCard() {
                  ForEach(this.allRuns, (run: AutomationRun, index: number) => {
                    if (index > 0) {
                      GroupedDivider({ insetStart: 42 })
                    }
                    Button({ type: ButtonType.Normal }) {
                      Row({ space: 12 }) {
                        this.runIndicator(run.status)
                        Column({ space: 3 }) {
                          Text(this.automationName(run.automationId))
                            .fontSize(ROW_TITLE_MEDIUM.fontSize).lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                            .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(this.runSummaryText(run))
                            .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                            .fontColor($r('app.color.orca_secondary'))
                            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                        if (formatRelativeTime(run.createdAt)) {
                          Text(formatRelativeTime(run.createdAt))
                            .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                            .fontFeature(TABULAR_NUMS_FEATURE)
                            .fontColor($r('app.color.orca_muted')).flexShrink(0)
                        }
                        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
                      }.width('100%').alignItems(VerticalAlign.Top)
                    }.width('100%').constraintSize({ minHeight: 62 }).padding({ left: 14, right: 14, top: 11, bottom: 11 })
                      .borderRadius(RADIUS.control)
                      .backgroundColor(Color.Transparent)
                      .onClick(() => this.openRun(run)).focusBox(actionFocus())
                      .hoverEffect(HoverEffect.Highlight)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  }, (run: AutomationRun) => run.id)
                }
              }
            }
          }.width('100%').constraintSize({ maxWidth: 640 })
            .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 4,
              bottom: withGestureBottom(84 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
            .alignItems(HorizontalAlign.Start)
        }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
        if (!this.selected) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(24).fontColor([$r('app.color.orca_on_primary')])
          }.width(52).height(52).borderRadius(26).margin({ right: 16,
            bottom: withGestureBottom(16 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
            .backgroundColor($r('app.color.orca_primary'))
            .shadow(surfaceShadow('capsule', this.theme === 'dark'))
            .accessibilityText(localized($r('app.string.auto_new')))
            .enabled(this.online && !this.busy)
            .stateStyles({
              pressed: {
                .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
                .opacity(PRESS_OPACITY)
              },
              normal: { .scale({ x: 1, y: 1 }).opacity(1) }
            })
            .onClick(() => this.prepareForm())
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.runOpen, this.runSheet(), {
        title: { title: localized($r('app.string.auto_run_details')) },
        height: '65%',
        blurStyle: surfaceSheetBlurStyle(),
        backgroundColor: surfaceSheetBackground(this.theme === 'dark')
      })
  }
}
