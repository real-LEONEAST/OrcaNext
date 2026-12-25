import { IconButton, UiIcon } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import {
  BOTS_ITEMS, BotItem, BotItemComment, BotItemDecision, BotItemDecisionReply, BotItemEvent, BotItemGroups,
  BotItemPage, BotItemSnoozeTarget, BotItemStatusWrite, botItemStatusLabel, botItemTimestamp,
  formatDecisionAnswer, formatRelativeTime, groupBotItems, ITEM_CANCEL_NO_REASON, ITEM_COMMENT_ID,
  ITEM_PLAIN_COMMENT, ITEM_QUESTION_ID, ITEM_WAITING, itemEventNumber, BotTidyUpReply, BotUpdatePatch
} from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, Notice, actionFocus } from './Chrome';
import { DetailHeader } from './DetailHeader';
import { localized, localizedArgs } from './models/Localized';
import { friendlyError, sendError } from './models/Presentation';
import { closedItemsSummary, ClosedItemsSummary } from './models/Batch3aModels';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { GroupedCard } from './primitives/GroupedCard';
import {
  DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, SEGMENT_MS, resolveMotionDuration
} from './theme/Motion';
import { surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { RADIUS } from './theme/Theme';
import {
  BUTTON_COMPACT, MESSAGE_INPUT, META, ROW_SUBTITLE, ROW_TITLE, ROW_TITLE_MEDIUM, SECTION_HEADER,
  SECTION_PROMINENT, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';

interface BotSettingsValues { name: string; agent: string; paused: boolean }

@Component
export struct BotItemsPage {
  @Require service?: OrcaClientService = undefined;
  @Require bot?: DesktopBot = undefined;
  @Prop hostId: string = '';
  @Prop initialItemNumber: number = 0;
  @Prop embedded: boolean = false;
  onBack: () => void = () => {};
  onChat: (chat: BotConversation) => void = () => {};
  onAutomations: (bot: DesktopBot) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private caps: string[] = [];
  @State private items: BotItem[] = [];
  @State private closedCursor: string = '';
  @State private seen: number = 0;
  @State private selected: string[] = [];
  @State private page?: BotItemPage = undefined;
  @State private uid: string = '';
  @State private busy: boolean = false;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private comment: string = '';
  @State private pending?: BotItemComment = undefined;
  @State private nextStatus: string = '';
  @State private note: string = '';
  @State private needsYouOpen: boolean = true;
  @State private activeOpen: boolean = true;
  @State private closedOpen: boolean = false;
  @State private selectMode: boolean = false;
  @State private multiSelected: Record<string, string[]> = {};
  @State private inlineReplyUid: string = '';
  @State private inlineReplyText: string = '';
  @State private filterMode: string = 'all';
  @State private botSettingsOpen: boolean = false;
  @State private settingsBusy: boolean = false;
  @State private settingsName: string = '';
  @State private settingsAgent: string = '';
  @State private settingsComputer: string = '';
  @State private settingsPaused: boolean = false;
  @State private settingsTidyUp?: BotTidyUpReply = undefined;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  private stopObserving?: () => void;
  private epoch = 0;
  private token = 0;
  private visible = false;
  private pendingInitialItem = false;

  aboutToAppear(): void {
    this.visible = true;
    this.settingsName = this.bot!.name;
    this.settingsAgent = this.bot!.agent ?? '';
    this.settingsComputer = this.bot!.folderWorkspaceId ?? '';
    this.settingsPaused = this.bot!.paused === true;
    this.pendingInitialItem = this.initialItemNumber > 0;
    this.stopObserving = this.service!.observeHosts(() => {
      const host = this.service!.getHostSnapshot(this.hostId);
      this.state = host?.state ?? ConnectionState.Idle;
      if (this.state === ConnectionState.Connected && this.epoch !== host?.connectionEpoch) {
        this.epoch = host?.connectionEpoch ?? 0;
        this.refresh();
      } else if (this.state !== ConnectionState.Connected) {
        this.epoch = 0;
        this.token++;
        this.loading = false;
      }
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.token++;
    this.stopObserving?.();
  }

  private online(): boolean {
    return this.state === ConnectionState.Connected;
  }

  private async refresh(older: boolean = false): Promise<void> {
    if (!this.online()) {
      return;
    }
    const token = ++this.token;
    this.loading = true;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const status = await rpc.status();
      if (token !== this.token) {
        return;
      }
      this.caps = status.capabilities ?? [];
      if (!this.caps.includes(BOTS_ITEMS)) {
        this.problem = localized($r('app.string.bot_items_unavailable'));
        return;
      }
      const list = await rpc.readBotItems(this.bot!.id, older ? this.closedCursor : undefined);
      if (token !== this.token) {
        return;
      }
      const owned = list.items.filter(item => item.owner.botId === this.bot!.id);
      const old = older ? this.items.filter(item => !owned.some(next => next.uid === item.uid)) : [];
      this.items = old.concat(owned);
      this.closedCursor = list.nextClosedCursor ?? '';
      this.seen = Math.max(itemEventNumber(list.seenEventId), this.seen);
      this.selected = this.selected.filter(uid => this.items.some(item => item.uid === uid));
      if (this.pendingInitialItem && !this.uid) {
        const match = this.items.find(item => item.number === this.initialItemNumber);
        if (match) {
          this.pendingInitialItem = false;
          if (match.status === 'done' || match.status === 'canceled') {
            this.closedOpen = true;
          }
          this.uid = match.uid;
          this.page = undefined;
          await this.readItem(match.uid, token);
          return;
        }
        if (!this.closedCursor) {
          this.pendingInitialItem = false;
          this.problem = localizedArgs($r('app.string.bot_item_not_found'), this.initialItemNumber);
        }
      }
      if (this.uid) {
        await this.readItem(this.uid, token);
      }
    } catch (error) {
      if (token === this.token) {
        this.problem = friendlyError(error as Error, localized($r('app.string.bot_items_read_failed')));
      }
    } finally {
      if (token === this.token) {
        this.loading = false;
      }
    }
  }

  private async readItem(uid: string, token: number, before?: string): Promise<void> {
    const data = await this.service!.rpcFor(this.hostId).readBotItem(uid, before);
    if (token !== this.token || uid !== this.uid) {
      return;
    }
    if (data.item.uid !== uid || data.item.owner.botId !== this.bot!.id) {
      this.page = undefined;
      this.problem = localized($r('app.string.bot_item_moved'));
      return;
    }
    const current = this.page?.events ?? [];
    this.page = before ? { item: data.item, earlierCursor: data.earlierCursor,
      events: data.events.filter(event => !current.some(next => next.id === event.id)).concat(current) } : data;
  }

  private async select(uid: string, older: boolean = false): Promise<void> {
    if (!this.online() || this.busy || this.pending || this.loading) {
      return;
    }
    if (uid !== this.uid) {
      this.uid = uid;
      this.page = undefined;
      this.comment = '';
      this.nextStatus = '';
    }
    this.problem = '';
    if (uid) {
      const token = ++this.token;
      this.loading = true;
      try {
        await this.readItem(uid, token, older ? this.page?.earlierCursor : undefined);
      } catch (error) {
        if (token === this.token) {
          this.problem = friendlyError(error as Error, localized($r('app.string.bot_item_open_failed')));
        }
      } finally {
        if (token === this.token) {
          this.loading = false;
        }
      }
    }
  }

  private async write(action: () => Promise<void>): Promise<void> {
    if (this.busy || !this.online()) {
      return;
    }
    this.busy = true;
    this.problem = '';
    try {
      await action();
    } catch (error) {
      if (this.visible) {
        this.problem = sendError(error as Error, localized($r('app.string.bot_item_rejected')));
      }
    } finally {
      if (this.visible) {
        await this.refresh();
      }
      this.busy = false;
    }
  }

  private post(answer: boolean): void {
    if (!this.page || this.busy || this.loading || !this.online() || !this.comment.trim()) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const item = this.page.item;
    const questionId = answer && this.caps.includes(ITEM_QUESTION_ID) ? item.question?.eventId : undefined;
    const plain = !answer && this.caps.includes(ITEM_PLAIN_COMMENT) ? true : undefined;
    const request = this.pending ??
      rpc.prepareBotItemComment(item.uid, this.comment.trim(), this.caps.includes(ITEM_COMMENT_ID), questionId, plain);
    this.pending = request;
    this.write(async () => {
      try {
        const result = await rpc.commentOnBotItem(request);
        this.pending = undefined;
        if (result.eventId === null) {
          this.problem = localized($r('app.string.bot_item_no_note'));
          return;
        }
        this.comment = '';
      } catch (error) {
        if (error instanceof RpcError && error.code !== 'timeout' && error.code !== 'disconnected') {
          this.pending = undefined;
        }
        throw error as Error;
      }
    });
  }

  private setStatus(): void {
    const status = this.nextStatus;
    const items = this.uid ? [this.uid] : this.selected.slice(0, 200);
    if (!status || !items.length || (status === 'waiting' && !this.note.trim())) {
      return;
    }
    const params: BotItemStatusWrite = { items, status };
    if (status === 'waiting') {
      params.note = this.note.trim();
    } else if (status === 'canceled') {
      params.reason = this.note.trim() || (this.caps.includes(ITEM_CANCEL_NO_REASON) ? undefined : localized($r('app.string.bot_cancel_reason')));
    }
    this.nextStatus = '';
    this.note = '';
    this.write(() => this.service!.rpcFor(this.hostId).setBotItemsStatus(params));
  }

  private snooze(item: BotItem): void {
    const target: BotItemSnoozeTarget = { item: item.uid, othersLastEventId: item.othersLastEventId };
    const until = (item.snoozedUntil ?? 0) > Date.now() ? null : Date.now() + 3600000;
    this.write(() => this.service!.rpcFor(this.hostId).snoozeBotItems([target], until));
  }

  private markRead(): void {
    const through = this.items.reduce((value, item) => Math.max(value, itemEventNumber(item.lastEventId)), this.seen);
    this.write(async () => {
      await this.service!.rpcFor(this.hostId).markBotItemsOpened(this.bot!.id, 'e' + through.toString());
      this.seen = through;
    });
  }

  private async openChat(): Promise<void> {
    const item = this.page?.item;
    if (!item || this.busy || !this.online()) {
      return;
    }
    const token = this.token;
    this.busy = true;
    try {
      const tree = await this.service!.rpcFor(this.hostId).readBotChatTree(this.bot!.id);
      const row = tree.chats.find(chat => chat.chatId === item.chat.id && !chat.run);
      if (token !== this.token || !this.visible) {
        return;
      }
      if (!row) {
        this.problem = localized($r('app.string.bot_chat_missing'));
        return;
      }
      this.onChat({ id: row.chatId, liveSessionId: row.liveSessionId ?? row.chatId,
        title: row.title, home: row.origin === 'home', closed: row.closed,
        agent: this.bot!.agent, worktreeId: this.bot!.folderWorkspaceId });
    } catch (error) {
      if (token === this.token) {
        this.problem = friendlyError(error as Error, localized($r('app.string.bot_chat_open_failed')));
      }
    } finally {
      this.busy = false;
    }
  }

  private statusMenu(): MenuElement[] {
    const statuses = ['planned', 'working', 'needs_you', 'done', 'canceled'];
    if (this.caps.includes(ITEM_WAITING)) {
      statuses.splice(2, 0, 'waiting');
    }
    return statuses.map((status): MenuElement => ({ value: botItemStatusLabel(status), action: () => {
      this.note = '';
      this.nextStatus = status;
    } }));
  }

  private itemsOverflowMenu(): MenuElement[] {
    const items: MenuElement[] = [
      {
        value: this.selectMode ? localized($r('app.string.bot_select_done')) : localized($r('app.string.bot_select_mode')),
        action: () => {
          this.selectMode = !this.selectMode;
          if (!this.selectMode) {
            this.selected = [];
          }
        }
      },
      {
        value: localized($r('app.string.bot_mark_read')),
        action: () => {
          if (this.online() && !this.busy && !this.loading) {
            this.markRead();
          }
        }
      },
      {
        value: localized($r('app.string.action_refresh')),
        action: () => {
          if (this.online() && !this.busy && !this.loading) {
            this.refresh();
          }
        }
      }
    ];
    return items;
  }

  @Builder
  statusControls() {
    Row({ space: 8 }) {
      Button(localized($r('app.string.bot_change_status'))).enabled(this.online() && !this.busy && !this.loading && !this.pending)
        .bindMenu(this.statusMenu())
      if (this.nextStatus) {
        Button(localizedArgs($r('app.string.bot_confirm_status'), botItemStatusLabel(this.nextStatus)))
          .enabled(this.online() && !this.busy && (this.nextStatus !== 'waiting' || !!this.note.trim()))
          .onClick(() => this.setStatus())
        Button(localized($r('app.string.tool_back'))).onClick(() => this.nextStatus = '')
      }
    }
    if (this.nextStatus === 'waiting' || this.nextStatus === 'canceled') {
      TextInput({ text: this.note, placeholder: this.nextStatus === 'waiting' ? localized($r('app.string.bot_waiting_for')) :
        localized($r('app.string.bot_cancel_reason_placeholder')) })
        .maxLength(200).onChange(value => this.note = value)
    }
  }

  private groupedItems(): BotItemGroups {
    const visible = this.filterMode === 'unread' ? this.items.filter(item => itemEventNumber(item.lastEventId) > this.seen) :
      this.filterMode === 'closed' ? this.items.filter(item => item.status === 'done' || item.status === 'canceled') : this.items;
    return groupBotItems(visible);
  }

  private closedSummary(): ClosedItemsSummary {
    return closedItemsSummary(this.items, 'e' + this.seen.toString());
  }

  private filterMenu(): MenuElement[] {
    return [
      { value: '全部项目', action: () => this.filterMode = 'all' },
      { value: '未读项目', action: () => this.filterMode = 'unread' },
      { value: '已关闭项目', action: () => this.filterMode = 'closed' }
    ];
  }

  private openBotSettings(): void {
    this.settingsName = this.bot!.name;
    this.settingsAgent = this.bot!.agent ?? '';
    this.settingsComputer = this.bot!.folderWorkspaceId ?? '';
    this.settingsPaused = this.bot!.paused === true;
    this.settingsTidyUp = undefined;
    this.botSettingsOpen = true;
    this.service!.rpcFor(this.hostId).readBotTidyUp(this.bot!.id).then(value => {
      if (this.visible) {
        this.settingsTidyUp = value;
      }
    }).catch(() => {});
  }

  private async saveBotSettings(): Promise<void> {
    if (this.settingsBusy || !this.online()) {
      return;
    }
    const before: BotSettingsValues = { name: this.bot!.name, agent: this.bot!.agent ?? '', paused: this.bot!.paused === true };
    const next: BotSettingsValues = { name: this.settingsName.trim() || before.name, agent: this.settingsAgent.trim() || before.agent,
      paused: this.settingsPaused };
    const patch: BotUpdatePatch = { name: next.name, agent: next.agent, paused: next.paused };
    this.settingsBusy = true;
    try {
      const updated = await this.service!.rpcFor(this.hostId).updateBot(this.bot!.id, patch);
      this.bot!.name = updated?.name ?? next.name;
      this.bot!.agent = updated?.agent ?? next.agent;
      this.bot!.paused = updated?.paused ?? next.paused;
      this.settingsName = this.bot!.name;
      this.settingsAgent = this.bot!.agent ?? '';
      this.settingsPaused = this.bot!.paused === true;
      this.botSettingsOpen = false;
    } catch (error) {
      this.settingsName = before.name;
      this.settingsAgent = before.agent;
      this.settingsPaused = before.paused;
      this.problem = sendError(error as Error, 'Bot 设置保存失败');
    } finally {
      this.settingsBusy = false;
    }
  }

  @Builder
  botSettingsSheet() {
    Scroll() {
      Column({ space: 12 }) {
        GroupedCard({ onSheet: true }) {
          Column({ space: 10 }) {
            Text('名称').fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
            TextInput({ text: this.settingsName, placeholder: 'Bot 名称' }).width('100%')
              .onChange(value => this.settingsName = value)
            Text('Agent / 模型').fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
            TextInput({ text: this.settingsAgent, placeholder: '默认 Agent 或模型' }).width('100%')
              .onChange(value => this.settingsAgent = value)
            Text('所属电脑').fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
            Text(this.settingsComputer || '当前配对电脑').fontSize(14).fontColor($r('app.color.orca_ink'))
            Row() {
              Text(this.settingsPaused ? '已暂停' : '已启用').fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: !this.settingsPaused }).enabled(!this.settingsBusy)
                .onChange(value => this.settingsPaused = !value)
            }.width('100%')
          }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
        }
        if (this.settingsTidyUp?.tidyUp) {
          GroupedCard({ onSheet: true }) {
            Column({ space: 4 }) {
              Text('长期无活动 / 记忆维护').fontSize(14).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_ink'))
              Text(this.settingsTidyUp!.tidyUp!.turnedOff ? '已暂停' :
                this.settingsTidyUp!.tidyUp!.running ? '维护进行中' :
                this.settingsTidyUp!.tidyUp!.setting?.on === false ? '未启用' : '按计划维护')
                .fontSize(13).fontColor($r('app.color.orca_secondary'))
              if (this.settingsTidyUp!.tidyUp!.last?.at) {
                Text('上次维护 ' + formatRelativeTime(this.settingsTidyUp!.tidyUp!.last!.at))
                  .fontSize(12).fontColor($r('app.color.orca_muted'))
              }
            }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
          }
        }
        Button('保存', { type: ButtonType.Normal }).width('100%').height(44)
          .enabled(!this.settingsBusy && this.online()).backgroundColor($r('app.color.orca_create_action'))
          .fontColor($r('app.color.orca_on_create_action')).onClick(() => this.saveBotSettings())
      }.width('100%').padding({ left: 16, right: 16, bottom: 22 })
    }.width('100%').height('100%')
  }

  private snoozeLabel(until?: number | null): string {
    if (!until || until <= Date.now()) {
      return '';
    }
    const date = new Date(until);
    const clock = date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
    return localizedArgs($r('app.string.bot_items_snoozed_until'), clock);
  }

  private multiKey(item: BotItem, decisionIndex: number): string {
    return item.uid + ':' + decisionIndex.toString();
  }

  private isReplyPicked(key: string, label: string): boolean {
    return (this.multiSelected[key] ?? []).includes(label);
  }

  private toggleMultiReply(key: string, label: string): void {
    const current = this.multiSelected[key] ?? [];
    const updated = current.includes(label) ? current.filter(value => value !== label) : current.concat(label);
    const next: Record<string, string[]> = {};
    for (const entry of Object.keys(this.multiSelected)) {
      next[entry] = this.multiSelected[entry];
    }
    next[key] = updated;
    this.multiSelected = next;
  }

  private clearMultiKey(key: string): void {
    if (!this.multiSelected[key]) {
      return;
    }
    const next: Record<string, string[]> = {};
    for (const entry of Object.keys(this.multiSelected)) {
      if (entry !== key) {
        next[entry] = this.multiSelected[entry];
      }
    }
    this.multiSelected = next;
  }

  private isDestructiveReply(label: string): boolean {
    return /^(拒绝|取消|放弃|删除|阻止|decline|reject|deny|cancel|delete|abort)\b/i.test(label.trim());
  }

  private canSideBySideReplies(decision: BotItemDecision): boolean {
    return !decision.multi && decision.replies.length === 2 &&
      decision.replies.every(reply => !reply.detail);
  }

  private toggleInlineReply(itemUid: string): void {
    const nextUid = this.inlineReplyUid === itemUid ? '' : itemUid;
    const duration = resolveMotionDuration(SEGMENT_MS, this.reducedEffects);
    const apply = (): void => {
      this.inlineReplyUid = nextUid;
      this.inlineReplyText = '';
    };
    if (duration <= 0) {
      apply();
      return;
    }
    try {
      this.getUIContext().animateTo({ duration, curve: Curve.EaseOut }, apply);
    } catch {
      apply();
    }
  }

  private submitInlineReply(item: BotItem): void {
    const text = this.inlineReplyText.trim();
    if (!text || this.busy || this.loading || !this.online() || this.pending) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const questionId = this.caps.includes(ITEM_QUESTION_ID) ? item.question?.eventId : undefined;
    const request = rpc.prepareBotItemComment(item.uid, text, this.caps.includes(ITEM_COMMENT_ID), questionId, undefined);
    this.write(async () => {
      const result = await rpc.commentOnBotItem(request);
      if (result.eventId === null) {
        this.problem = localized($r('app.string.bot_item_no_note'));
        return;
      }
      this.inlineReplyUid = '';
      this.inlineReplyText = '';
    });
  }

  private submitDecisionReply(item: BotItem, decision: BotItemDecision, labels: string[], multiKey: string = ''): void {
    if (this.busy || this.loading || !this.online() || this.pending) {
      return;
    }
    const text = formatDecisionAnswer(decision, labels);
    if (!text) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const questionId = this.caps.includes(ITEM_QUESTION_ID) ? item.question?.eventId : undefined;
    const request = rpc.prepareBotItemComment(item.uid, text, this.caps.includes(ITEM_COMMENT_ID), questionId, undefined);
    this.write(async () => {
      const result = await rpc.commentOnBotItem(request);
      if (result.eventId === null) {
        this.problem = localized($r('app.string.bot_item_no_note'));
        return;
      }
      if (multiKey) {
        this.clearMultiKey(multiKey);
      }
      if (this.inlineReplyUid === item.uid) {
        this.inlineReplyUid = '';
        this.inlineReplyText = '';
      }
    });
  }

  private itemRelativeTime(item: BotItem): string {
    return formatRelativeTime(botItemTimestamp(item));
  }

  @Builder
  groupHeader(title: string, count: number, expanded: boolean, onToggle: () => void, showOverflow: boolean = false,
    countLabel: string = '') {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text(title)
            .fontSize(SECTION_PROMINENT.fontSize)
            .lineHeight(lineHeightFp(SECTION_PROMINENT))
            .fontWeight(SECTION_PROMINENT.fontWeight)
            .fontColor($r('app.color.orca_ink'))
          Text(countLabel || count.toString())
            .fontSize(META.fontSize)
            .lineHeight(lineHeightFp(META))
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_muted'))
          Blank()
          DisclosureArrow({ expanded })
        }.width('100%').alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .height(40)
      .padding({ left: 2, right: 2 })
      .backgroundColor(Color.Transparent)
      .focusBox(actionFocus())
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityText(title + ' ' + count.toString())
      .onClick(onToggle)
      if (showOverflow) {
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 18, tint: $r('app.color.orca_muted') })
        }
        .width(36)
        .height(36)
        .padding(0)
        .borderRadius(18)
        .backgroundColor(Color.Transparent)
        .accessibilityText(localized($r('app.string.chat_more_actions')))
        .hoverEffect(HoverEffect.Highlight)
        .focusBox(actionFocus())
        .bindMenu(this.itemsOverflowMenu())
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder
  decisionReplyButton(item: BotItem, decision: BotItemDecision, decisionIndex: number, reply: BotItemDecisionReply, split: boolean) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        if (decision.multi) {
          UiIcon({
            glyph: this.isReplyPicked(this.multiKey(item, decisionIndex), reply.label) ?
              $r('app.media.ui_check_circle') : $r('app.media.ui_help_circle'),
            iconSize: 15,
            tint: this.isReplyPicked(this.multiKey(item, decisionIndex), reply.label) ?
              $r('app.color.orca_on_create_action') : $r('app.color.orca_muted')
          })
        }
        Column({ space: 2 }) {
          Text(reply.label)
            .fontSize(BUTTON_COMPACT.fontSize)
            .lineHeight(lineHeightFp(BUTTON_COMPACT))
            .fontWeight(reply.recommended || this.isDestructiveReply(reply.label) ? 600 : 500)
            .fontColor(
              (decision.multi && this.isReplyPicked(this.multiKey(item, decisionIndex), reply.label)) || (!decision.multi && reply.recommended) ?
                $r('app.color.orca_on_create_action') :
                this.isDestructiveReply(reply.label) ? $r('app.color.orca_answer_destructive') : $r('app.color.orca_ink')
            )
            .textAlign(split ? TextAlign.Center : TextAlign.Start)
            .maxLines(split ? 2 : 3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (reply.detail) {
            Text(reply.detail)
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontColor(
                (decision.multi && this.isReplyPicked(this.multiKey(item, decisionIndex), reply.label)) || (!decision.multi && reply.recommended) ?
                  $r('app.color.orca_on_create_action') : $r('app.color.orca_secondary')
              )
              .opacity((!decision.multi && reply.recommended) ? 0.85 : 1)
              .textAlign(TextAlign.Start)
              .width('100%')
          }
        }.layoutWeight(1).alignItems(split ? HorizontalAlign.Center : HorizontalAlign.Start)
        if (reply.recommended && !split) {
          Text(localized($r('app.string.bot_reply_recommended')))
            .fontSize(11)
            .fontWeight(600)
            .fontColor(decision.multi ? $r('app.color.orca_accent') : $r('app.color.orca_on_create_action'))
            .opacity(decision.multi ? 1 : 0.85)
            .flexShrink(0)
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .constraintSize({ minHeight: 42 })
    .padding({ left: 14, right: 14, top: 9, bottom: 9 })
    .borderRadius(RADIUS.control)
    .backgroundColor(
      (decision.multi && this.isReplyPicked(this.multiKey(item, decisionIndex), reply.label)) || (!decision.multi && reply.recommended) ?
        $r('app.color.orca_create_action') : $r('app.color.orca_answer_row')
    )
    .enabled(this.online() && !this.busy && !this.loading && !this.pending)
    .opacity(this.online() && !this.busy && !this.loading && !this.pending ? 1 : DISABLED_OPACITY)
    .focusBox(actionFocus(!decision.multi && !!reply.recommended))
    .hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    .onClick(() => {
      if (decision.multi) {
        this.toggleMultiReply(this.multiKey(item, decisionIndex), reply.label);
      } else {
        this.submitDecisionReply(item, decision, [reply.label]);
      }
    })
  }

  @Builder
  needsYouCard(item: BotItem) {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        if (this.selectMode) {
          Checkbox().select(this.selected.includes(item.uid))
            .accessibilityText(localizedArgs($r('app.string.bot_select_item'), item.title))
            .enabled(!this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(item.uid)))
            .onChange(checked => {
              this.selected = checked ? this.selected.concat(item.uid) : this.selected.filter(uid => uid !== item.uid);
            })
        } else {
          Stack({ alignContent: Alignment.Center }) {
            UiIcon({ glyph: $r('app.media.ui_help_circle'), iconSize: 18, tint: $r('app.color.orca_status_question') })
          }
          .width(26)
          .height(26)
          .borderRadius(13)
          .backgroundColor($r('app.color.orca_status_question_tint'))
          .flexShrink(0)
        }
        Column({ space: 4 }) {
          Text((itemEventNumber(item.lastEventId) > this.seen ? localized($r('app.string.bot_unread_prefix')) : '') +
            (Number.isSafeInteger(item.number) && item.number > 0 ? '#' + item.number.toString() + ' ' : '') + item.title)
            .fontSize(ROW_TITLE_MEDIUM.fontSize)
            .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
            .fontWeight(ROW_TITLE_MEDIUM.fontWeight)
            .fontColor($r('app.color.orca_ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          if (item.question?.gist || item.question?.text || this.itemRelativeTime(item)) {
            Text([item.question?.gist || item.question?.text || '',
              this.itemRelativeTime(item) ? '• ' + this.itemRelativeTime(item) : ''].filter(part => part).join('  '))
              .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_secondary'))
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top)
        .onClick(() => this.select(item.uid))
      if (item.question?.decisions && item.question.decisions.length > 0) {
        ForEach(item.question.decisions, (decision: BotItemDecision, decisionIndex: number) => {
          Column({ space: 8 }) {
            if (decision.question && item.question!.decisions!.length > 1) {
              Text(decision.question)
                .fontSize(ROW_SUBTITLE.fontSize)
                .lineHeight(lineHeightFp(ROW_SUBTITLE))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_ink')).width('100%')
            }
            if (this.canSideBySideReplies(decision)) {
              Row({ space: 8 }) {
                ForEach(decision.replies, (reply: BotItemDecisionReply) => {
                  Column() {
                    this.decisionReplyButton(item, decision, decisionIndex, reply, true)
                  }.layoutWeight(1)
                }, (reply: BotItemDecisionReply, replyIndex: number) => replyIndex.toString() + ':' + reply.label)
              }.width('100%')
            } else {
              Column({ space: 8 }) {
                ForEach(decision.replies, (reply: BotItemDecisionReply) => {
                  this.decisionReplyButton(item, decision, decisionIndex, reply, false)
                }, (reply: BotItemDecisionReply, replyIndex: number) => replyIndex.toString() + ':' + reply.label)
              }.width('100%')
            }
            if (decision.multi && (this.multiSelected[this.multiKey(item, decisionIndex)]?.length ?? 0) > 0) {
              Button(localized($r('app.string.bot_reply_send')), { type: ButtonType.Normal })
                .height(40).padding({ left: 16, right: 16 }).borderRadius(RADIUS.control)
                .fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight)
                .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
                .enabled(this.online() && !this.busy && !this.loading && !this.pending)
                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
                .onClick(() => this.submitDecisionReply(item, decision,
                  this.multiSelected[this.multiKey(item, decisionIndex)] ?? [], this.multiKey(item, decisionIndex)))
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (decision: BotItemDecision, decisionIndex: number) => decisionIndex.toString() + ':' + decision.question)
      }
      if (this.snoozeLabel(item.snoozedUntil)) {
        Text(this.snoozeLabel(item.snoozedUntil)).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
      }
      if (this.inlineReplyUid === item.uid) {
        Column({ space: 8 }) {
          TextArea({ text: this.inlineReplyText, placeholder: localized($r('app.string.bot_enter_note')) })
            .maxLength(8000)
            .constraintSize({ minHeight: 56, maxHeight: 136 })
            .width('100%')
            .fontSize(MESSAGE_INPUT.fontSize)
            .lineHeight(lineHeightFp(MESSAGE_INPUT))
            .fontColor($r('app.color.orca_ink'))
            .backgroundColor($r('app.color.orca_answer_row'))
            .borderRadius(RADIUS.control)
            .enabled(this.online() && !this.busy && !this.pending)
            .focusBox(actionFocus())
            .onChange((value: string) => {
              this.inlineReplyText = value;
            })
          Row({ space: 8 }) {
            Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
              .height(38).padding({ left: 12, right: 12 }).borderRadius(RADIUS.control)
              .fontSize(BUTTON_COMPACT.fontSize)
              .fontColor($r('app.color.orca_muted')).backgroundColor(Color.Transparent)
              .enabled(!this.busy)
              .onClick(() => this.toggleInlineReply(item.uid))
            Blank()
            Button(localized($r('app.string.bot_submit_answer')), { type: ButtonType.Normal })
              .height(38).padding({ left: 16, right: 16 }).borderRadius(RADIUS.control)
              .fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight)
              .backgroundColor($r('app.color.orca_create_action'))
              .fontColor($r('app.color.orca_on_create_action'))
              .enabled(this.online() && !this.busy && !this.loading && !this.pending && !!this.inlineReplyText.trim())
              .opacity(this.online() && !this.busy && !this.loading && !this.pending && !!this.inlineReplyText.trim() ? 1 : DISABLED_OPACITY)
              .focusBox(actionFocus(true))
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
              .onClick(() => this.submitInlineReply(item))
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%')
      } else {
        Button(localized(item.question?.decisions?.length ? $r('app.string.bot_reply_other') : $r('app.string.bot_reply_action')),
          { type: ButtonType.Normal })
          .width('100%')
          .height(40)
          .borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_answer_row'))
          .fontSize(BUTTON_COMPACT.fontSize)
          .fontColor($r('app.color.orca_secondary'))
          .focusBox(actionFocus())
          .hoverEffect(HoverEffect.Highlight)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => this.toggleInlineReply(item.uid))
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(RADIUS.surface)
    .backgroundColor($r('app.color.orca_answer_surface'))
    .border({ width: 1, color: $r('app.color.orca_answer_border') })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  compactItemRow(item: BotItem) {
    Row({ space: 8 }) {
      if (this.selectMode) {
        Checkbox().select(this.selected.includes(item.uid))
          .accessibilityText(localizedArgs($r('app.string.bot_select_item'), item.title))
          .enabled(!this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(item.uid)))
          .onChange(checked => {
            this.selected = checked ? this.selected.concat(item.uid) : this.selected.filter(uid => uid !== item.uid);
          })
      }
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          if (item.status === 'done') {
            UiIcon({ glyph: $r('app.media.ui_check_circle'), iconSize: 16, tint: $r('app.color.orca_status_done') })
          } else if (item.status === 'working') {
            WorkingSpinnerRing({ ringSize: 14 })
          } else if (item.status === 'waiting' || item.status === 'needs_you') {
            SemanticStatusDot({ status: 'question', dotSize: 10 })
          } else {
            SemanticStatusDot({ status: 'idle', dotSize: 10 })
          }
          Text((itemEventNumber(item.lastEventId) > this.seen ? localized($r('app.string.bot_unread_prefix')) : '') +
            (Number.isSafeInteger(item.number) && item.number > 0 ? '#' + item.number.toString() + ' ' : '') + item.title)
            .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE)).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.snoozeLabel(item.snoozedUntil) || this.itemRelativeTime(item)) {
            Text(this.snoozeLabel(item.snoozedUntil) || ('• ' + this.itemRelativeTime(item)))
              .fontSize(META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      }.layoutWeight(1).constraintSize({ minHeight: 48 }).padding({ left: this.selectMode ? 2 : 14, right: 14, top: 8, bottom: 8 })
        .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => this.select(item.uid))
    }.width('100%').padding({ left: this.selectMode ? 8 : 0 })
  }

  @Builder
  itemAutomationsSection() {
    Column({ space: 8 }) {
      Text($r('app.string.auto_title'))
        .fontSize(SECTION_HEADER.fontSize)
        .lineHeight(lineHeightFp(SECTION_HEADER))
        .fontWeight(SECTION_HEADER.fontWeight)
        .fontColor($r('app.color.orca_secondary'))
        .padding({ left: 2, top: 8 })
      GroupedCard() {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 10 }) {
            UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 18, tint: $r('app.color.orca_ink') })
            Text($r('app.string.auto_new'))
              .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
              .fontColor($r('app.color.orca_ink')).layoutWeight(1)
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_muted') })
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').height(52).padding({ left: 14, right: 14 })
          .backgroundColor(Color.Transparent)
          .enabled(!!this.bot).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            if (this.bot) {
              this.onAutomations(this.bot);
            }
          })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  itemDetail() {
    if (this.page) {
      Text(this.page.item.title).fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      Text(botItemStatusLabel(this.page.item.status)).fontColor($r('app.color.orca_muted'))
      if (this.page.item.description) {
        Text(this.page.item.description).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
      }
      if (this.page.item.doneMeans) {
        Text(localizedArgs($r('app.string.bot_done_means'), this.page.item.doneMeans))
          .fontColor($r('app.color.orca_ink'))
      }
      if (this.page.item.wait?.text) {
        Text(this.page.item.wait.text).fontColor($r('app.color.orca_muted'))
      }
      if (this.page.item.question?.text) {
        Notice({ title: localized($r('app.string.bot_waiting_answer')), detail: this.page.item.question.text })
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        IconButton({ glyph: $r('app.media.ui_message_circle'), label: localized($r('app.string.bot_linked_chat')), showLabel: true, filled: true,
          available: this.online() && !this.busy && !this.pending, action: () => this.openChat() }).margin(4)
        if (this.page.item.status !== 'done' && this.page.item.status !== 'canceled') {
          Button((this.page.item.snoozedUntil ?? 0) > Date.now() ? localized($r('app.string.bot_snooze_cancel')) :
          localized($r('app.string.bot_snooze_hour')))
            .margin(4).enabled(this.online() && !this.busy && !this.loading && !this.pending)
            .onClick(() => this.snooze(this.page!.item))
        }
      }
      this.statusControls()
      if (this.page.earlierCursor) {
        Button(localized($r('app.string.bot_earlier_activity'))).enabled(!this.loading && !this.busy && !this.pending)
          .onClick(() => this.select(this.uid, true))
      }
      ForEach(this.page.events, (event: BotItemEvent) => {
        Column({ space: 3 }) {
          Text(event.actor.name || (event.actor.kind === 'owner' ? localized($r('app.string.bot_owner')) : 'Bot'))
            .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
          Text(event.data.text || event.data.note || event.data.reason || event.data.title ||
            (event.data.to ? botItemStatusLabel(event.data.to) : event.kind))
            .fontColor($r('app.color.orca_ink'))
        }.width('100%').alignItems(HorizontalAlign.Start).padding(10)
          .backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.control)
      }, (event: BotItemEvent) => event.id)
      TextArea({ text: this.comment, placeholder: localized($r('app.string.bot_enter_note')) }).maxLength(8000)
        .constraintSize({ minHeight: 80, maxHeight: 150 }).enabled(!this.busy && !this.pending)
        .onChange(value => this.comment = value)
      Flex({ wrap: FlexWrap.Wrap }) {
        if (this.pending) {
          if (this.pending.requestId) {
            Button(localized($r('app.string.bot_retry_note'))).margin(4).enabled(this.online() && !this.busy && !this.loading)
              .onClick(() => this.post(false))
          }
          Button(localized($r('app.string.bot_end_confirm'))).margin(4).enabled(!this.busy)
            .onClick(() => {
              this.pending = undefined;
              this.comment = '';
              this.problem = '';
            })
        } else {
          if (!this.page.item.question || this.caps.includes(ITEM_PLAIN_COMMENT)) {
            IconButton({ glyph: $r('app.media.ui_send'), label: localized($r('app.string.bot_post_note')), showLabel: true, filled: true,
              available: this.online() && !this.busy && !this.loading && !!this.comment.trim(),
              action: () => this.post(false) }).margin(4)
          }
          if (this.page.item.question) {
            IconButton({ glyph: $r('app.media.ui_arrow_up'), label: localized($r('app.string.bot_submit_answer')), showLabel: true, solid: true,
              available: this.online() && !this.busy && !this.loading && !!this.comment.trim(),
              action: () => this.post(true) }).margin(4)
          }
        }
      }
    }
  }

  build() {
    Column() {
      if (!this.embedded) {
        DetailHeader({ title: this.uid ? localized($r('app.string.bot_task_details')) : localized($r('app.string.bot_items')), state: this.state, status: this.bot?.name ?? '',
          onBack: () => this.uid && !this.pending ? this.select('') : this.onBack(), readOnly: !this.online() })
      } else if (this.uid) {
        Row({ space: 6 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(15).fontColor([$r('app.color.orca_accent')])
              Text(localized($r('app.string.bot_items'))).fontSize(14).fontColor($r('app.color.orca_accent'))
            }
          }.height(36).padding({ left: 10, right: 10 }).backgroundColor(Color.Transparent)
            .enabled(!this.pending).focusBox(actionFocus()).onClick(() => this.select(''))
          Text(localized($r('app.string.bot_task_details'))).fontSize(14).fontColor($r('app.color.orca_muted'))
        }.width('100%').padding({ left: 6, top: 4 })
      }
      Row({ space: 8 }) {
        Text('项目').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_sliders_horizontal'), iconSize: 18, tint: $r('app.color.orca_muted') })
        }.width(36).height(36).padding(0).borderRadius(18).backgroundColor(Color.Transparent)
          .accessibilityText('筛选项目').focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .bindMenu(this.filterMenu())
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_settings'), iconSize: 18, tint: $r('app.color.orca_muted') })
        }.width(36).height(36).padding(0).borderRadius(18).backgroundColor(Color.Transparent)
          .accessibilityText('Bot 设置').focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.openBotSettings())
      }.width('100%').padding({ left: 8, right: 8, top: 4, bottom: 2 })
      if (!this.online()) {
        Notice({ title: localized($r('app.string.bot_wait_connection')) })
      }
      if (this.problem) {
        Notice({ title: this.problem, action: this.online() && !this.busy ? localized($r('app.string.action_refresh')) : '', onAction: () => this.refresh() })
      }
      Scroll() {
        Column({ space: 12 }) {
          if (this.loading) {
            Text($r('app.string.bot_reading_items')).fontColor($r('app.color.orca_muted'))
          }
          if (this.uid) {
            this.itemDetail()
          } else {
            if (this.items.length) {
              if (this.selectMode) {
                Row({ space: 8 }) {
                  Button(localized($r('app.string.bot_select_done')), { type: ButtonType.Normal })
                    .height(34).fontSize(13).padding({ left: 12, right: 12 })
                    .borderRadius(RADIUS.tile).backgroundColor($r('app.color.orca_soft_accent'))
                    .fontColor($r('app.color.orca_accent')).focusBox(actionFocus())
                    .onClick(() => {
                      this.selectMode = false;
                      this.selected = [];
                    })
                  Blank()
                  Button({ type: ButtonType.Normal }) {
                    UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 18, tint: $r('app.color.orca_muted') })
                  }
                  .width(36).height(36).padding(0).borderRadius(18).backgroundColor(Color.Transparent)
                  .accessibilityText(localized($r('app.string.chat_more_actions')))
                  .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                  .bindMenu(this.itemsOverflowMenu())
                }.width('100%')
                if (this.selected.length) {
                  this.statusControls()
                }
              }
            } else if (!this.loading && !this.problem && this.online()) {
              Notice({ title: localized($r('app.string.bot_no_items')), action: localized($r('app.string.action_refresh')), onAction: () => this.refresh() })
            }
            if (this.groupedItems().needsYou.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_needs_you')),
                this.groupedItems().needsYou.length, this.needsYouOpen,
                () => this.needsYouOpen = !this.needsYouOpen, !this.selectMode)
              if (this.needsYouOpen) {
                ForEach(this.groupedItems().needsYou, (item: BotItem) => {
                  this.needsYouCard(item)
                }, (item: BotItem) => 'ny:' + item.uid + '/' + item.lastEventId)
              }
            }
            if (this.groupedItems().active.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_active')),
                this.groupedItems().active.length, this.activeOpen,
                () => this.activeOpen = !this.activeOpen, !this.selectMode && !this.groupedItems().needsYou.length)
              if (this.activeOpen) {
                GroupedCard() {
                  ForEach(this.groupedItems().active, (item: BotItem, index: number) => {
                    if (index > 0) {
                      Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle')).margin({ left: 38, right: 14 })
                    }
                    this.compactItemRow(item)
                  }, (item: BotItem) => 'ac:' + item.uid + '/' + item.lastEventId)
                }
              }
            }
            if (this.groupedItems().closed.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_closed')),
                this.groupedItems().closed.length, this.closedOpen,
                () => this.closedOpen = !this.closedOpen,
                !this.selectMode && !this.groupedItems().needsYou.length && !this.groupedItems().active.length,
                this.closedSummary().closed.toString() + ' · 新增 ' + this.closedSummary().added.toString() + ' 项')
              if (this.closedOpen) {
                GroupedCard() {
                  ForEach(this.groupedItems().closed, (item: BotItem, index: number) => {
                    if (index > 0) {
                      Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle')).margin({ left: 38, right: 14 })
                    }
                    this.compactItemRow(item)
                  }, (item: BotItem) => 'cl:' + item.uid + '/' + item.lastEventId)
                }
              }
            }
            if (this.closedCursor) {
              Button(localized($r('app.string.bot_more_closed'))).enabled(!this.loading && !this.busy && this.online()).onClick(() => this.refresh(true))
            }
            this.itemAutomationsSection()
          }
        }.width('100%').constraintSize({ maxWidth: 780 }).padding(16).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.botSettingsOpen, this.botSettingsSheet(), {
        title: { title: 'Bot 设置' }, height: SheetSize.MEDIUM, showClose: true,
        blurStyle: surfaceSheetBlurStyle(),
        backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
        preferType: SheetType.BOTTOM
      })
  }
}
