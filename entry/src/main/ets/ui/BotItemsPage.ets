import { pairingScope, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import { UiIcon } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import {
  BOTS_ITEMS, BotItem, BotItemComment, BotItemEvent, BotItemGroups, BotItemImage,
  BotItemPage, BotItemSnoozeTarget, BotItemStatusWrite, botItemStatusLabel, botItemTimestamp,
  formatRelativeTime, groupBotItems, ITEM_CANCEL_NO_REASON, ITEM_COMMENT_ID,
  ITEM_PLAIN_COMMENT, ITEM_WAITING, itemEventNumber
} from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot, RuntimeRpc } from '../rpc/RuntimeRpc';
import {
  BotAttachmentFile, BotComment, botAttachmentImages, extractBotItemAttachments, uniqueBotFiles
} from '../rpc/BotItemAttachments';
import { ATTACHMENT_READ } from '../rpc/ChatMedia';
import { BotItemAttachments } from './BotItemAttachments';
import { BotItemPicture } from './ChatMediaSheet';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, Notice, actionFocus } from './Chrome';
import { botItemGlyph, botItemTint } from './BotItemIcon';
import { BotItemDecisionCard } from './BotItemDecisionCard';
import { askCards, beginAskRead, BotAskCard, botAskSession, BotAskSession, BotAskState } from './models/BotAskSession';
import { BotDecisionSet, needsDecisionHistory, readDecisionPage } from './models/BotItemDecisions';
import { DetailHeader } from './DetailHeader';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { friendlyError, sendError } from './models/Presentation';
import { closedItemsSummary, ClosedItemsSummary } from './models/Batch3aModels';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  BODY, BUTTON_COMPACT, DETAIL_TITLE, FOOTNOTE, META, ROW_SUBTITLE, ROW_TITLE, ROW_TITLE_MEDIUM, SECTION_HEADER,
  SECTION_PROMINENT, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';

@Component
export struct BotItemsPage {
  @Require service?: OrcaClientService = undefined;
  @Require bot?: DesktopBot = undefined;
  @Prop hostId: string = '';
  @Prop initialItemNumber: number = 0;
  @Prop initialItemUid?: string = undefined;
  @Prop initialQuestionId?: string = undefined;
  onItemsChanged?: () => void;
  @Prop @Watch('needsFilterChanged') needsOnly: boolean = false;
  @Prop canCreateAutomation: boolean = false;
  onCreateAutomation: () => void = () => {};
  onNeedsOnly: (needs: boolean) => void = () => {};
  onDetail: (back?: () => void) => void = () => {};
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
  @State private descriptionExpanded: boolean = false;
  @State private descriptionLong: boolean = true;
  @State private pairActions: boolean = false;
  @State private filesOpen: boolean = false;
  @State private loadedFiles: BotAttachmentFile[] = [];
  @State private mediaEpoch: number = 0;
  @State private runtimeId: string = '';
  private mediaHost = '';
  private mediaRpc?: RuntimeRpc;
  @State @Watch('detailChanged') private uid: string = '';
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
  @State private listAsks: BotAskState[] = [];
  @State private detailAnswers?: BotAskState = undefined;
  @State private targetQuestion: string = '';
  @State private inlineReplyUid: string = '';
  @State private filterMode: string = 'all';
  private stopObserving?: () => void;
  private epoch = 0;
  private token = 0;
  private visible = false;
  private pendingInitialItem = false;
  @State private stale: boolean = true;
  private scope = '';
  private confirmed = false;

  private previewItems(scope: string): void {
    snapshots.read(this.hostId, scope).then(page => {
      if (this.visible && this.scope === scope && !this.confirmed && page?.payload.items?.length) {
        this.items = page.payload.items;
      }
    });
  }

  aboutToAppear(): void {
    this.visible = true;
    this.uid = this.initialItemUid?.trim() ?? '';
    this.targetQuestion = this.initialQuestionId?.trim() ?? '';
    this.pendingInitialItem = !this.uid && Number.isSafeInteger(this.initialItemNumber) && this.initialItemNumber > 0;
    this.stopObserving = this.service!.observeHosts(() => {
      const host = this.service!.getHostSnapshot(this.hostId);
      this.state = host?.state ?? ConnectionState.Idle;
      const scope = host?.fault?.action === 'pair' ? '' :
        snapshotKind('items', pairingScope(host?.profile), this.bot?.id);
      if (this.scope !== scope) {
        this.token++;
        this.epoch = 0;
        this.scope = scope;
        this.confirmed = false;
        this.stale = true;
        this.items = [];
        this.page = undefined;
        this.listAsks = [];
        this.detailAnswers = undefined;
        this.closedCursor = '';
        this.seen = 0;
        this.selected = [];
        this.nextStatus = '';
        this.pending = undefined;
        this.comment = '';
        this.note = '';
        if (scope) this.previewItems(scope);
      }
      if (this.state === ConnectionState.Connected && this.epoch !== host?.connectionEpoch) {
        this.stale = true;
        this.mediaEpoch = 0;
        this.epoch = host?.connectionEpoch ?? 0;
        this.refresh();
      } else if (this.state !== ConnectionState.Connected) {
        this.stale = true;
        this.epoch = 0;
        this.mediaEpoch = 0;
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

  private detailChanged(): void {
    if (this.embedded) this.onDetail(this.uid ? () => this.backToList() : undefined);
  }

  private backToList(): void {
    if (this.pending || this.busy || this.loading) return;
    if (this.online()) {
      this.select('');
    } else {
      this.onBack();
    }
  }

  private online(): boolean {
    return this.state === ConnectionState.Connected;
  }

  private askSession(): BotAskSession {
    return botAskSession(this.hostId, this.bot!.id);
  }

  private get detailAsk(): BotDecisionSet | undefined {
    return this.detailAnswers?.ask;
  }

  private async refresh(older: boolean = false): Promise<void> {
    if (!this.online()) {
      return;
    }
    const token = ++this.token;
    this.loading = true;
    if (!older) this.stale = true;
    this.problem = '';
    try {
      const hostId = this.hostId;
      const rpc = this.service!.rpcFor(hostId);
      const status = await rpc.status();
      if (token !== this.token || this.hostId !== hostId) {
        return;
      }
      this.caps = status.capabilities ?? [];
      if (!this.caps.includes(BOTS_ITEMS)) {
        this.mediaEpoch = 0;
        this.problem = localized($r('app.string.bot_items_unavailable'));
        return;
      }
      this.mediaHost = hostId;
      this.mediaRpc = rpc;
      this.runtimeId = status.runtimeId;
      // A chat link can point to an old closed item outside every loaded list page.
      if (this.uid && !older) {
        await this.readItem(this.uid, token);
        if (token !== this.token) {
          return;
        }
      } else if (this.pendingInitialItem && !older) {
        try {
          await this.readItem(String(this.initialItemNumber), token);
        } catch (error) {
          // Older hosts may only support UID lookup. Retain the owned-list fallback below.
          if (!(error instanceof RpcError) || error.code === 'disconnected' || error.code === 'timeout') {
            throw error as Error;
          }
        }
        if (token !== this.token) return;
      }
      const stamp = beginAskRead();
      const list = await rpc.readBotItems(this.bot!.id, older ? this.closedCursor : undefined);
      if (token !== this.token) {
        return;
      }
      const owned = list.items.filter(item => item.owner.botId === this.bot!.id);
      const old = older ? this.items.filter(item => !owned.some(next => next.uid === item.uid)) : [];
      const next = old.concat(owned);
      if (JSON.stringify(this.items) !== JSON.stringify(next)) this.items = next;
      this.confirmed = true;
      this.stale = false;
      snapshots.write(hostId, this.scope, { items: this.items });
      if (!this.uid) this.mediaEpoch = this.epoch;
      this.closedCursor = list.nextClosedCursor ?? '';
      if (!older) {
        const asks: BotAskState[] = [];
        for (const item of owned) {
          // The detail read already resolved this item's full event history.
          if (item.uid === this.uid) continue;
          const ask = this.askSession().accept(stamp, item);
          if (ask) {
            asks.push(this.askSession().state(item.uid));
          }
        }
        this.listAsks = asks;
      }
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
      if (!this.uid) {
        this.loadPartialAsks(token);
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

  private async loadPartialAsks(token: number): Promise<void> {
    for (const item of this.items.filter(item => needsDecisionHistory(item) &&
      !this.listAsks.some(state => state.ask?.uid === item.uid))) {
      if (token !== this.token || this.uid) {
        return;
      }
      try {
        const stamp = beginAskRead();
        const page = await this.fetchItem(item.uid, token);
        if (page && page.item.uid === item.uid && token === this.token) {
          const ask = this.askSession().accept(stamp, page.item, page.events);
          if (ask) {
            this.listAsks = this.listAsks.concat(this.askSession().state(item.uid));
          }
        }
      } catch (error) {
        if (token === this.token) {
          this.problem = friendlyError(error as Error, localized($r('app.string.bot_item_open_failed')));
        }
      }
    }
  }

  private fetchItem(uid: string, token: number, previous?: BotItemPage): Promise<BotItemPage | undefined> {
    const hostId = this.hostId;
    const botId = this.bot!.id;
    const rpc = this.service!.rpcFor(hostId);
    return readDecisionPage(uid, botId, (before, item) => rpc.readBotItem(item, before, botId),
      () => token === this.token && this.visible && this.hostId === hostId && this.bot?.id === botId, previous);
  }

  private async readItem(uid: string, token: number, before?: string): Promise<void> {
    const stamp = beginAskRead();
    const data = await this.fetchItem(uid, token, before ? this.page : undefined);
    const resolvingNumber = !this.uid && this.pendingInitialItem && uid === String(this.initialItemNumber);
    if (token !== this.token || (uid !== this.uid && !resolvingNumber)) {
      return;
    }
    if (resolvingNumber && !data) return;
    this.page = data;
    if (!before || !data) {
      const ask = data ? this.askSession().accept(stamp, data.item, data.events) : undefined;
      this.detailAnswers = ask ? this.askSession().state(ask.uid) : undefined;
    }
    if (!data) {
      this.mediaEpoch = 0;
      this.problem = localized($r('app.string.bot_item_moved'));
      return;
    }
    this.uid = data.item.uid;
    this.pendingInitialItem = false;
    this.mediaEpoch = this.epoch;
    this.loadedFiles = uniqueBotFiles(data.events.filter(event => event.kind === 'commented')
      .map(event => extractBotItemAttachments(event.data.text ?? '')));
    if (data.item.status === 'done' || data.item.status === 'canceled') {
      this.closedOpen = true;
    }
  }

  private async select(uid: string, older: boolean = false): Promise<void> {
    if (!this.online() || this.busy || this.pending || this.loading) {
      return;
    }
    if (uid !== this.uid) {
      this.uid = uid;
      this.descriptionExpanded = false;
      this.descriptionLong = true;
      this.pairActions = false;
      this.filesOpen = false;
      this.loadedFiles = [];
      this.targetQuestion = '';
      this.pendingInitialItem = false;
      this.page = undefined;
      this.detailAnswers = undefined;
      this.inlineReplyUid = '';
      this.comment = '';
      this.nextStatus = '';
    }
    this.problem = '';
    if (!uid) {
      this.refresh();
    } else {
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
    if (this.stale || !this.visible || this.busy || !this.online()) {
      return;
    }
    const hostId = this.hostId;
    const botId = this.bot?.id;
    const epoch = this.epoch;
    const current = (): boolean => this.visible && this.online() && this.hostId === hostId &&
      this.bot?.id === botId && this.epoch === epoch;
    this.busy = true;
    this.problem = '';
    try {
      await action();
    } catch (error) {
      if (current()) {
        this.problem = sendError(error as Error, localized($r('app.string.bot_item_rejected')));
      }
    } finally {
      try {
        if (current()) {
          await this.refresh();
          if (current()) this.onItemsChanged?.();
        }
      } catch (error) {
        if (current()) {
          this.problem = friendlyError(error as Error, localized($r('app.string.bot_items_read_failed')));
        }
      } finally {
        this.busy = false;
      }
    }
  }

  private submitInlineReply(item: BotItem): void {
    if (this.stale || this.busy || this.loading || !this.visible || !this.online() || !this.comment.trim() ||
      (this.uid ? !this.currentDetail(item.uid) : this.inlineReplyUid !== item.uid)) {
      return;
    }
    if ((this.pending && this.pending.item !== item.uid) ||
      (!this.caps.includes(ITEM_PLAIN_COMMENT) && (item.question || item.waitingAsk))) {
      return;
    }
    const plain = this.caps.includes(ITEM_PLAIN_COMMENT) ? true : undefined;
    this.write(async () => {
      const rpc = this.service!.rpcFor(this.hostId);
      const request = this.pending ??
        rpc.prepareBotItemComment(item.uid, this.comment.trim(), this.caps.includes(ITEM_COMMENT_ID), undefined, plain);
      this.pending = request;
      try {
        const result = await rpc.commentOnBotItem(request);
        this.pending = undefined;
        if (result.eventId === null) {
          this.problem = localized($r('app.string.bot_item_no_note'));
          return;
        }
        this.comment = '';
        this.inlineReplyUid = '';
      } catch (error) {
        if (error instanceof RpcError && error.code !== 'timeout' && error.code !== 'disconnected') {
          this.pending = undefined;
        }
        throw error as Error;
      }
    });
  }

  private currentDetail(uid: string): BotItem | undefined {
    const item = this.page?.item;
    const host = this.service?.getHostSnapshot(this.hostId);
    if (!uid || !this.visible || this.uid !== uid || item?.uid !== uid || item.owner.botId !== this.bot?.id ||
      !this.mediaAvailable() || host?.profile.hostId !== this.hostId || host.state !== ConnectionState.Connected ||
      host.connectionEpoch !== this.epoch) return undefined;
    return item;
  }

  private canChangeStatus(uid: string): boolean {
    return this.canReply() && (uid ? !!this.currentDetail(uid) :
      this.visible && !this.uid && this.selectMode && this.selected.length > 0);
  }

  private setStatus(uid: string): void {
    if (!this.canChangeStatus(uid)) return;
    const status = this.nextStatus;
    const items = uid ? [uid] : this.selected.slice(0, 200);
    if (!status || !items.length || (status === 'waiting' && (!this.caps.includes(ITEM_WAITING) || !this.note.trim()))) {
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

  private snooze(uid: string): void {
    const item = this.currentDetail(uid);
    if (!item || !this.canReply() || item.status === 'done' || item.status === 'canceled') return;
    const target: BotItemSnoozeTarget = { item: item.uid, othersLastEventId: item.othersLastEventId };
    const until = (item.snoozedUntil ?? 0) > Date.now() ? null : Date.now() + 3600000;
    this.write(() => this.service!.rpcFor(this.hostId).snoozeBotItems([target], until));
  }

  private markRead(): void {
    const through = this.items.reduce((value, item) => Math.max(value, itemEventNumber(item.lastEventId)), this.seen);
    this.write(async () => {
      await this.service!.rpcFor(this.hostId).markBotItemsOpened(this.bot!.id, 'e' + through.toString());
      // write() refreshes the owner list. Only its seenEventId advances the item cursor.
    });
  }

  private async openChat(): Promise<void> {
    const item = this.currentDetail(this.uid);
    if (!item?.chat?.id || !this.canReply()) {
      return;
    }
    const token = this.token;
    this.busy = true;
    try {
      const tree = await this.service!.rpcFor(this.hostId).readBotChatTree(this.bot!.id);
      const row = tree.chats.find(chat => chat.chatId === item.chat.id && !chat.run);
      if (token !== this.token || this.currentDetail(item.uid)?.chat?.id !== item.chat.id) {
        return;
      }
      if (!row) {
        this.problem = localized($r('app.string.bot_chat_missing'));
        return;
      }
      this.onChat({ id: row.chatId, liveSessionId: row.liveSessionId ?? row.chatId,
        activityUnread: row.activityUnread ?? row.unread, unseen: row.unseen, turnDone: row.turnDone,
        unread: !!row.unread || !!row.unseen,
        title: row.title, home: row.origin === 'home', closed: row.closed,
        agent: this.bot!.agent ?? '', worktreeId: this.bot!.folderWorkspaceId });
    } catch (error) {
      if (token === this.token && this.currentDetail(item.uid)) {
        this.problem = friendlyError(error as Error, localized($r('app.string.bot_chat_open_failed')));
      }
    } finally {
      this.busy = false;
    }
  }

  private statusMenu(uid: string): MenuElement[] {
    const hostId = this.hostId;
    const botId = this.bot?.id;
    const epoch = this.epoch;
    const statuses = ['planned', 'working', 'needs_you', 'done', 'canceled'];
    if (this.caps.includes(ITEM_WAITING)) {
      statuses.splice(2, 0, 'waiting');
    }
    return statuses.map((status): MenuElement => ({ value: botItemStatusLabel(status), action: () => {
      if (this.hostId !== hostId || this.bot?.id !== botId || this.epoch !== epoch ||
        !this.canChangeStatus(uid) || (status === 'waiting' && !this.caps.includes(ITEM_WAITING))) return;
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
        enabled: !this.stale && this.online() && !this.busy && !this.loading,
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
  statusConfirmation(uid: string) {
    if (this.nextStatus === 'waiting' || this.nextStatus === 'canceled') {
      TextInput({ text: this.note, placeholder: this.nextStatus === 'waiting' ? localized($r('app.string.bot_waiting_for')) :
        localized($r('app.string.bot_cancel_reason_placeholder')) })
        .borderRadius(RADIUS.control).maxLength(200).enabled(this.canChangeStatus(uid))
        .onChange(value => {
          if (this.canChangeStatus(uid)) this.note = value;
        })
    }
    if (this.nextStatus) {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Normal }) {
          Text(localizedArgs($r('app.string.bot_confirm_status'), botItemStatusLabel(this.nextStatus)))
            .fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight).textAlign(TextAlign.Center)
            .fontColor($r('app.color.orca_on_create_action'))
        }.layoutWeight(1).constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_create_action')).padding(8).focusBox(actionFocus(true))
          .enabled(this.canChangeStatus(uid) && (this.nextStatus !== 'waiting' || !!this.note.trim()))
          .onClick(() => this.setStatus(uid))
        Button(localized($r('app.string.tool_back')), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
          .fontColor($r('app.color.orca_ink')).focusBox(actionFocus()).onClick(() => {
            if (this.uid === uid) this.nextStatus = '';
          })
      }.width('100%')
    }
  }

  @Builder
  statusControls() {
    Button(localized($r('app.string.bot_change_status')), { type: ButtonType.Normal })
      .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
      .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
      .enabled(this.canChangeStatus('')).bindMenu(this.statusMenu(''))
    this.statusConfirmation('')
  }

  private needsFilterChanged(): void {
    if (this.needsOnly || this.filterMode === 'needs') {
      this.filterMode = 'all';
      this.needsYouOpen = true;
    }
    this.selected = [];
    this.selectMode = false;
  }

  private changeFilter(mode: string): void {
    this.onNeedsOnly(mode === 'needs');
    this.filterMode = mode;
    this.selected = [];
    this.selectMode = false;
    if (mode === 'needs') this.needsYouOpen = true;
    if (mode === 'closed') this.closedOpen = true;
  }

  private groupedItems(): BotItemGroups {
    if (this.needsOnly || this.filterMode === 'needs') {
      return { needsYou: groupBotItems(this.items).needsYou, active: [], closed: [] };
    }
    const visible = this.filterMode === 'unread' ? this.items.filter(item => itemEventNumber(item.lastEventId) > this.seen) :
      this.filterMode === 'closed' ? this.items.filter(item => item.status === 'done' || item.status === 'canceled') : this.items;
    return groupBotItems(visible);
  }

  private closedSummary(): ClosedItemsSummary {
    return closedItemsSummary(this.items, 'e' + this.seen.toString());
  }

  private filterMenu(): MenuElement[] {
    return [
      { value: localized($r('app.string.ws_all')), action: () => this.changeFilter('all') },
      { value: localized($r('app.string.activity_attention')), action: () => this.changeFilter('needs') },
      { value: localized($r('app.string.unread')), action: () => this.changeFilter('unread') },
      { value: localized($r('app.string.bot_closed')), action: () => this.changeFilter('closed') }
    ];
  }

  private snoozeLabel(until?: number | null): string {
    if (!until || until <= Date.now()) {
      return '';
    }
    const date = new Date(until);
    const clock = date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
    return localizedArgs($r('app.string.bot_items_snoozed_until'), clock);
  }

  private toggleInlineReply(uid: string): void {
    this.inlineReplyUid = this.inlineReplyUid === uid ? '' : uid;
    this.comment = '';
  }

  private canReply(): boolean {
    return !this.stale && this.online() && this.caps.includes(BOTS_ITEMS) && !this.busy && !this.loading && !this.pending;
  }

  private currentCard(card: BotAskCard, detail: boolean): boolean {
    const state = card.answers;
    const host = this.service?.getHostSnapshot(this.hostId);
    return this.visible && this.canReply() && host?.state === ConnectionState.Connected &&
      host.profile.hostId === this.hostId && host.connectionEpoch === this.epoch &&
      this.hostId === state.hostId && this.bot?.id === state.botId && state.ask === card.ask &&
      (detail ? !!this.currentDetail(card.ask.uid) && this.inlineReplyUid !== this.uid && this.detailAnswers === state &&
        (!this.targetQuestion || this.targetQuestion === card.ask.eventId) :
        !this.uid && this.needsYouOpen && this.listAsks.includes(state));
  }

  private submitDecisionReply(card: BotAskCard, detail: boolean): void {
    if (!this.currentCard(card, detail)) return;
    const ask = card.ask;
    const session = this.askSession();
    const token = this.token;
    const epoch = this.epoch;
    const current = (): boolean => this.visible && this.online() && token === this.token && epoch === this.epoch &&
      this.hostId === session.hostId && this.bot?.id === session.botId &&
      this.service?.getHostSnapshot(session.hostId)?.connectionEpoch === epoch;
    this.write(async () => {
      if (!current()) return;
      const rpc = this.service!.rpcFor(session.hostId);
      const result = await session.send(ask, this.caps, rpc, current);
      if (!current()) return;
      if (result === 'sent') {
        this.targetQuestion = '';
      } else if (result === 'changed') {
        this.problem = localized($r('app.string.bot_ask_changed'));
      } else if (result === 'unconfirmed') {
        this.problem = localized($r('app.string.bot_ask_unconfirmed'));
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
      .borderRadius(RADIUS.control)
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
  noteEditor(item: BotItem) {
    TextArea({ text: this.comment, placeholder: localized($r('app.string.bot_enter_note')) }).maxLength(8000)
      .constraintSize({ minHeight: 80, maxHeight: 150 }).enabled(!this.busy && !this.pending)
      .backgroundColor($r('app.color.orca_answer_row'))
      .onChange(value => this.comment = value)
    Flex({ wrap: FlexWrap.Wrap }) {
      if (this.pending) {
        if (this.pending.requestId) {
          Button(localized($r('app.string.bot_retry_note')), { type: ButtonType.Normal })
            .margin(4).borderRadius(RADIUS.control).constraintSize({ minHeight: 44 })
            .enabled(!this.stale && this.online() && !this.busy && !this.loading).onClick(() => this.submitInlineReply(item))
        }
        Button(localized($r('app.string.bot_end_confirm')), { type: ButtonType.Normal })
          .margin(4).borderRadius(RADIUS.control).constraintSize({ minHeight: 44 })
          .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_raised')).enabled(!this.busy)
          .onClick(() => {
            this.pending = undefined;
            this.comment = '';
            this.problem = '';
          })
      } else {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 6 }) {
            UiIcon({ glyph: $r('app.media.ui_send'), tint: $r('app.color.orca_ink'), iconSize: 16 })
            Text($r('app.string.bot_post_note')).fontSize(BUTTON_COMPACT.fontSize).fontColor($r('app.color.orca_ink'))
          }
        }.constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12 }).borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
          .enabled(this.canReply() && !!this.comment.trim()).onClick(() => this.submitInlineReply(item))
      }
    }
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
          if (item.question?.gist || this.itemRelativeTime(item)) {
            Text([extractBotItemAttachments(item.question?.gist ?? '').cleanText,
              this.itemRelativeTime(item) ? '• ' + this.itemRelativeTime(item) : ''].filter(part => part).join('  '))
              .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_secondary'))
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top)
        .onClick(() => this.select(item.uid))
      ForEach(this.listAsks.filter(state => state.uid === item.uid), (state: BotAskState) => {
        BotListAsk({ answers: state, hostId: this.hostId, botId: this.bot?.id ?? '', content: this.listAnswer })
      }, (state: BotAskState) => JSON.stringify([state.hostId, state.botId, state.uid]))
      if (this.snoozeLabel(item.snoozedUntil)) {
        Text(this.snoozeLabel(item.snoozedUntil)).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
      }
      if ((!item.question && !item.waitingAsk) || this.pending?.item === item.uid) {
        Button(this.inlineReplyUid === item.uid ? $r('app.string.action_cancel') : $r('app.string.bot_reply_action'),
          { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
          .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
          .enabled(this.canReply()).onClick(() => this.toggleInlineReply(item.uid))
        if (this.inlineReplyUid === item.uid) {
          this.noteEditor(item)
        }
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.orca_answer_surface'))
    .border({ width: 1, color: $r('app.color.orca_answer_border') })
    .borderRadius(RADIUS.surface)
    .alignItems(HorizontalAlign.Start)
  }

  @LocalBuilder
  listAnswer(card: BotAskCard) {
    this.attachments(card.ask.files?.slice() ?? [], card.ask.images?.slice())
    BotItemDecisionCard({
      ask: card.ask, hostId: this.hostId, caps: this.caps, answers: card.answers, available: this.canReply(),
      isCurrent: () => this.currentCard(card, false),
      onSubmit: () => this.submitDecisionReply(card, false)
    })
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
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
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
            UiIcon({ glyph: $r('app.media.ui_calendar_clock'), iconSize: 18, tint: $r('app.color.orca_ink') })
            Text($r('app.string.bot_view_automations'))
              .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
              .fontColor($r('app.color.orca_ink')).layoutWeight(1)
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_muted') })
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').height(52).padding({ left: 14, right: 14 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .enabled(!!this.bot).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            if (this.bot) {
              this.onAutomations(this.bot);
            }
          })
        if (this.canCreateAutomation && this.online() && !this.stale) {
          GroupedDivider({ insetStart: 14 })
          Button({ type: ButtonType.Normal }) {
            Row({ space: 10 }) {
              UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 18, tint: $r('app.color.orca_accent') })
              Text($r('app.string.auto_new')).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
                .fontColor($r('app.color.orca_accent')).layoutWeight(1)
            }.width('100%')
          }.width('100%').height(52).padding({ left: 14, right: 14 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .enabled(!this.busy && !this.pending).onClick(() => this.onCreateAutomation())
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private mediaAvailable(): boolean {
    return this.online() && this.mediaHost === this.hostId && this.mediaEpoch > 0 && this.mediaEpoch === this.epoch;
  }

  @Builder
  attachments(files: BotAttachmentFile[], images?: BotItemImage[]) {
    if (this.mediaAvailable()) {
      ForEach(botAttachmentImages(images), (picture: BotItemImage) => {
        BotItemPicture({ media: { kind: 'image', source: picture.path, title: picture.name },
          rpc: this.mediaRpc, connectionEpoch: this.mediaEpoch })
      }, (picture: BotItemImage) => picture.path)
    }
    ForEach(files, (file: BotAttachmentFile) => {
      BotItemAttachments({ file, service: this.service, hostId: this.hostId, runtimeId: this.runtimeId,
        connectionEpoch: this.mediaEpoch, online: this.mediaAvailable(), supported: this.caps.includes(ATTACHMENT_READ) })
    }, (file: BotAttachmentFile) => file.path)
  }

  @Builder
  commentBody(comment: BotComment, images?: BotItemImage[]) {
    if (comment.cleanText) {
      Text(comment.cleanText).fontSize(BODY.fontSize).lineHeight(lineHeightFp(BODY)).width('100%')
        .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
    }
    this.attachments(comment.files, images)
  }

  private detailNumber(): string {
    const number = this.page?.item.number ?? 0;
    return Number.isSafeInteger(number) && number > 0 ? '#' + number.toString() :
      localized($r('app.string.bot_task_details'));
  }

  private detailItems(): BotItem[] {
    const item = this.page?.item;
    return item && item.uid === this.uid && item.owner.botId === this.bot?.id ? [item] : [];
  }

  private snoozeAction(item: BotItem): string {
    return (item.snoozedUntil ?? 0) > Date.now() ? localized($r('app.string.bot_snooze_cancel')) :
      localized($r('app.string.bot_snooze_hour'));
  }

  private measureDetail(item: BotItem, width: number): void {
    if (this.page?.item.uid !== item.uid || width <= 0) return;
    let pair = false;
    let long = !!item.description;
    try {
      const ui = this.getUIContext();
      const measure = ui.getMeasureUtils();
      // Allow for the icon, its gap and the padding inside each equal-width action.
      const budget = Math.floor((width - 8) / 2) - 18 - 6 - 20;
      pair = ui.px2vp(ui.fp2px(100)) <= 125 &&
        [localized($r('app.string.bot_linked_chat')), this.snoozeAction(item)].every(label => {
          const size = measure.measureText({ textContent: label, fontSize: BUTTON_COMPACT.fontSize + 'fp',
            fontWeight: BUTTON_COMPACT.fontWeight });
          return size > 0 && Math.ceil(ui.px2vp(size)) <= budget;
        });
      if (item.description) {
        const size = measure.measureTextSize({ textContent: item.description, constraintWidth: width,
          lineHeight: lineHeightFp(ROW_SUBTITLE), fontSize: ROW_SUBTITLE.fontSize + 'fp',
          wordBreak: WordBreak.BREAK_WORD });
        const height = Number(size.height);
        long = !(height > 0 && height <= Math.ceil(ui.fp2px(ROW_SUBTITLE.lineHeight * 3)));
      }
    } catch {
      // Keep full-width actions and an explicit way to expand a long description.
    }
    if (this.pairActions !== pair) this.pairActions = pair;
    if (this.descriptionLong !== long) this.descriptionLong = long;
  }

  @Builder
  description(text: string) {
    if (this.descriptionLong && !this.descriptionExpanded) {
      Text(text).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_WORD).width('100%')
        .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.LocalDevice)
    } else {
      Text(text).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_WORD).width('100%')
        .copyOption(CopyOptions.LocalDevice)
    }
    if (this.descriptionLong) {
      Button(this.descriptionExpanded ? $r('app.string.chat_collapse') : $r('app.string.chat_expand'),
        { type: ButtonType.Normal })
        .fontSize(FOOTNOTE.fontSize).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
        .padding({ left: 0, right: 12 }).constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
        .focusBox(actionFocus()).onClick(() => this.descriptionExpanded = !this.descriptionExpanded)
    }
  }

  @Builder
  statusRow(item: BotItem) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(t('bot_item_status_label', '状态')).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
          .fontColor($r('app.color.orca_ink')).layoutWeight(1).textAlign(TextAlign.Start)
        Row({ space: 6 }) {
          UiIcon({ glyph: botItemGlyph(item.status), tint: botItemTint(item.status), iconSize: 16 })
          Text(botItemStatusLabel(item.status)).fontSize(BUTTON_COMPACT.fontSize).lineHeight(lineHeightFp(BUTTON_COMPACT))
            .fontWeight(BUTTON_COMPACT.fontWeight).fontColor($r('app.color.orca_ink')).flexShrink(1)
          UiIcon({ glyph: $r('app.media.ui_chevron_down'), tint: $r('app.color.orca_secondary'), iconSize: 14 })
        }.padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(RADIUS.tile)
          .constraintSize({ maxWidth: '72%' }).backgroundColor(item.status === 'needs_you' ?
            $r('app.color.orca_status_question_tint') : $r('app.color.orca_raised'))
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 44 }).padding(0).borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(localized($r('app.string.bot_change_status')) + '，' + botItemStatusLabel(item.status))
      .enabled(this.canChangeStatus(item.uid)).bindMenu(this.statusMenu(item.uid))
    if (item.wait?.text) {
      Text(item.wait.text).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary')).width('100%').wordBreak(WordBreak.BREAK_WORD)
        .copyOption(CopyOptions.LocalDevice)
    }
    this.statusConfirmation(item.uid)
  }

  @Builder
  detailAction(uid: string, chat: boolean, label: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        UiIcon({ glyph: chat ? $r('app.media.ui_message_circle') : $r('app.media.ui_calendar_clock'),
          tint: $r('app.color.orca_ink'), iconSize: 18 })
        Text(label).fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight)
          .lineHeight(lineHeightFp(BUTTON_COMPACT)).fontColor($r('app.color.orca_ink')).flexShrink(1)
      }.justifyContent(FlexAlign.Center).width('100%')
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
      .enabled(this.canReply() && !!this.currentDetail(uid)).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(label).onClick(() => {
        if (!this.canReply() || !this.currentDetail(uid)) return;
        if (chat) this.openChat();
        else this.snooze(uid);
      })
  }

  @Builder
  detailActions(item: BotItem) {
    if (this.snoozeLabel(item.snoozedUntil)) {
      Text(this.snoozeLabel(item.snoozedUntil)).fontSize(FOOTNOTE.fontSize)
        .lineHeight(lineHeightFp(FOOTNOTE)).fontColor($r('app.color.orca_secondary'))
    }
    if (item.status === 'done' || item.status === 'canceled') {
      this.detailAction(item.uid, true, localized($r('app.string.bot_linked_chat')))
    } else if (this.pairActions) {
      Row({ space: 8 }) {
        Column() {
          this.detailAction(item.uid, true, localized($r('app.string.bot_linked_chat')))
        }.layoutWeight(1)
        Column() {
          this.detailAction(item.uid, false, this.snoozeAction(item))
        }.layoutWeight(1)
      }.width('100%')
    } else {
      Column({ space: 8 }) {
        this.detailAction(item.uid, true, localized($r('app.string.bot_linked_chat')))
        this.detailAction(item.uid, false, this.snoozeAction(item))
      }.width('100%')
    }
  }

  @Builder
  summaryCard(item: BotItem) {
    GroupedCard() {
      Column({ space: 8 }) {
        Text(item.title).fontSize(DETAIL_TITLE.fontSize).lineHeight(lineHeightFp(DETAIL_TITLE))
          .fontWeight(DETAIL_TITLE.fontWeight).fontColor($r('app.color.orca_ink')).width('100%')
          .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
        if (item.description) {
          this.description(item.description)
        }
        GroupedDivider({ insetStart: 0 })
        this.statusRow(item)
        this.detailActions(item)
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onAreaChange((_, area) => this.measureDetail(item, Number(area.width) - 32))
    }
  }

  @Builder
  doneCard(text: string) {
    GroupedCard() {
      Column({ space: 6 }) {
        Text(t('bot_item_done_means_label', '完成条件')).fontSize(FOOTNOTE.fontSize)
          .lineHeight(lineHeightFp(FOOTNOTE)).fontColor($r('app.color.orca_secondary'))
        Text(text).fontSize(BODY.fontSize).lineHeight(lineHeightFp(BODY)).fontColor($r('app.color.orca_ink'))
          .width('100%').wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
          .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12, bottom: 12 })
    }
  }

  private questionText(item?: BotItem): string {
    return typeof item?.question?.text === 'string' ? item.question.text : '';
  }

  @Builder
  fileGroup(uid: string) {
    GroupedCard() {
      Column({ space: 8 }) {
        if (this.loadedFiles.length) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 8 }) {
              UiIcon({ glyph: $r('app.media.ui_file_text'), tint: $r('app.color.orca_secondary'), iconSize: 18 })
              Text(t('bot_att_files', '附件') + ' · ' + this.loadedFiles.length.toString())
                .fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                .textAlign(TextAlign.Start)
              UiIcon({ glyph: $r('app.media.ui_chevron_down'), tint: $r('app.color.orca_secondary'), iconSize: 14 })
                .rotate({ angle: this.filesOpen ? 180 : 0 })
            }.width('100%')
          }.width('100%').constraintSize({ minHeight: 44 }).padding(0).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).focusBox(actionFocus())
            .onClick(() => {
              if (uid === this.uid) this.filesOpen = !this.filesOpen;
            })
          if (this.filesOpen) {
            ForEach(this.loadedFiles, (file: BotAttachmentFile) => {
              GroupedDivider({ insetStart: 0 })
              this.attachments([file])
            }, (file: BotAttachmentFile) => file.path)
          }
        }
        if (this.page?.earlierCursor) {
          Text(t('bot_att_earlier', '可点「更早的活动」查看之前的附件。'))
            .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_secondary'))
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 8, bottom: 8 })
    }
  }

  @Builder
  activityGroup(uid: string) {
    GroupedCard() {
      Row({ space: 8 }) {
        Text(t('bot_item_activity_heading', '活动记录')).fontSize(SECTION_HEADER.fontSize)
          .lineHeight(lineHeightFp(SECTION_HEADER)).fontWeight(SECTION_HEADER.fontWeight)
          .fontColor($r('app.color.orca_secondary')).layoutWeight(1)
        if (this.page?.earlierCursor) {
          Button($r('app.string.bot_earlier_activity'), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_accent')).fontSize(FOOTNOTE.fontSize).padding(0)
            .enabled(this.canReply() && !!this.currentDetail(uid)).focusBox(actionFocus())
            .onClick(() => {
              if (this.currentDetail(uid) && this.page?.earlierCursor) this.select(uid, true);
            })
        }
      }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 16, right: 16 })
      ForEach(this.page?.events ?? [], (event: BotItemEvent) => {
        GroupedDivider({ insetStart: 16, insetEnd: 16 })
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(event.actor.name || (event.actor.kind === 'owner' ? localized($r('app.string.bot_owner')) : 'Bot'))
              .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_secondary')).layoutWeight(1)
            if (formatRelativeTime(event.at)) {
              Text(formatRelativeTime(event.at)).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                .fontColor($r('app.color.orca_muted')).fontFeature(TABULAR_NUMS_FEATURE)
            }
          }.width('100%')
          if (event.kind === 'commented') {
            this.commentBody(extractBotItemAttachments(event.data.text ?? ''), event.data.images)
          } else {
            Text(event.data.text || event.data.note || event.data.reason || event.data.title ||
              (event.data.to ? botItemStatusLabel(event.data.to) : event.kind))
              .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
              .wordBreak(WordBreak.BREAK_WORD).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12, bottom: 12 })
      }, (event: BotItemEvent) => event.id)
    }
  }

  @Builder
  itemDetail() {
    ForEach(this.detailItems(), (item: BotItem) => {
      this.summaryCard(item)
      if (item.doneMeans) {
        this.doneCard(item.doneMeans)
      }
      if (this.loadedFiles.length || this.page?.earlierCursor) {
        this.fileGroup(item.uid)
      }
    }, (item: BotItem) => JSON.stringify([this.hostId, item]))
    if (this.targetQuestion && this.detailAsk?.eventId !== this.targetQuestion) {
      Text($r('app.string.bot_ask_expired')).fontColor($r('app.color.orca_answer_destructive'))
      ForEach(askCards(this.detailAnswers, this.hostId, this.bot?.id ?? '', this.uid), (card: BotAskCard) => {
        Button($r('app.string.bot_ask_current'), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
          .fontColor($r('app.color.orca_accent')).focusBox(actionFocus())
          .onClick(() => {
            if (this.currentDetail(card.ask.uid) && this.detailAsk === card.ask) this.targetQuestion = '';
          })
      }, (card: BotAskCard) => card.key)
    } else if (this.detailAsk && this.inlineReplyUid !== this.uid && !this.pending) {
      ForEach(askCards(this.detailAnswers, this.hostId, this.bot?.id ?? '', this.uid), (card: BotAskCard) => {
        this.attachments(card.ask.files?.slice() ?? [], card.ask.images?.slice())
        BotItemDecisionCard({
          ask: card.ask, hostId: this.hostId, caps: this.caps, answers: card.answers, available: this.canReply(),
          isCurrent: () => this.currentCard(card, true),
          onSubmit: () => this.submitDecisionReply(card, true)
        }).padding(16).backgroundColor($r('app.color.orca_answer_surface'))
          .border({ width: 1, color: $r('app.color.orca_answer_border') })
          .borderRadius(RADIUS.surface)
      }, (card: BotAskCard) => card.key)
    } else if (!this.detailAsk && this.page?.item.question) {
      this.commentBody(extractBotItemAttachments(this.questionText(this.page?.item)), this.page?.item.question?.images)
    }
    ForEach(this.detailItems(), (item: BotItem) => {
      if (this.page?.events.length || this.page?.earlierCursor) {
        this.activityGroup(item.uid)
      }
      if (this.detailAsk && this.caps.includes(ITEM_PLAIN_COMMENT)) {
        Button(this.inlineReplyUid === item.uid ? $r('app.string.action_cancel') : $r('app.string.bot_post_note'),
          { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
          .fontColor($r('app.color.orca_ink')).focusBox(actionFocus()).enabled(this.canReply())
          .onClick(() => {
            if (this.currentDetail(item.uid) && this.canReply()) this.toggleInlineReply(item.uid);
          })
      }
      if (this.pending || this.inlineReplyUid === item.uid || (!this.detailAsk &&
        (this.caps.includes(ITEM_PLAIN_COMMENT) || (!item.question && !item.waitingAsk)))) {
        this.noteEditor(item)
      }
    }, (item: BotItem) => JSON.stringify([this.hostId, item.owner.botId, item.uid, !!item.question, !!item.waitingAsk]))
  }

  build() {
    Column() {
      if (!this.embedded) {
        DetailHeader({ title: localized($r('app.string.bot_items')) + (this.uid ? '  ' + this.detailNumber() : ''),
          state: this.state, status: this.bot?.name ?? '',
          onBack: () => this.uid && !this.pending ? this.select('') : this.onBack(), readOnly: !this.online() })
      } else if (this.uid) {
        Row({ space: 6 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(15).fontColor([$r('app.color.orca_accent')])
              Text(localized($r('app.string.bot_items'))).fontSize(14).fontColor($r('app.color.orca_accent'))
            }
          }.constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .enabled(!this.pending && !this.busy && !this.loading).focusBox(actionFocus()).onClick(() => this.backToList())
          Blank()
          Text(this.detailNumber()).fontSize(FOOTNOTE.fontSize).lineHeight(lineHeightFp(FOOTNOTE))
            .fontColor($r('app.color.orca_secondary')).fontFeature(TABULAR_NUMS_FEATURE)
        }.width('100%').constraintSize({ maxWidth: 780 }).padding({ left: 6, right: 16, top: 4 })
      }
      if (!this.uid) {
        Row({ space: 8 }) {
          Text(this.needsOnly || this.filterMode === 'needs' ? $r('app.string.activity_attention') :
            this.filterMode === 'unread' ? $r('app.string.unread') :
              this.filterMode === 'closed' ? $r('app.string.bot_closed') : $r('app.string.ws_projects'))
            .fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_sliders_horizontal'), iconSize: 18, tint: $r('app.color.orca_muted') })
          }.width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .accessibilityText(t('bot_item_filter_label', '筛选')).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .bindMenu(this.filterMenu())
        }.width('100%').constraintSize({ maxWidth: 780 }).padding({ left: 16, right: 8, top: 4, bottom: 2 })
      }
      if (!this.online()) {
        Notice({ title: localized($r('app.string.bot_wait_connection')) })
      }
      if (this.problem) {
        Notice({ title: this.problem, action: this.online() && !this.busy ? localized($r('app.string.action_refresh')) : '', onAction: () => this.refresh() })
      }
      Scroll() {
        Column({ space: 12 }) {
          if (this.items.length && (this.stale || this.loading)) {
            Text(this.loading ? $r('app.string.cache_sync_updating') : $r('app.string.cache_sync_read_only'))
              .fontSize(12).fontColor($r('app.color.orca_muted'))
          } else if (this.loading) {
            Text($r('app.string.bot_reading_items')).fontColor($r('app.color.orca_muted'))
          }
          if (this.uid) {
            if (this.page?.item.uid === this.uid) {
              this.itemDetail()
            }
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
                  .width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                  .accessibilityText(localized($r('app.string.chat_more_actions')))
                  .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                  .bindMenu(this.itemsOverflowMenu())
                }.width('100%')
                if (this.selected.length) {
                  this.statusControls()
                }
              }
            } else if (!this.stale && !this.loading && !this.problem && this.online()) {
              Notice({ title: localized($r('app.string.bot_no_items')), action: localized($r('app.string.action_refresh')), onAction: () => this.refresh() })
            }
            if (this.items.length && !this.groupedItems().needsYou.length && !this.groupedItems().active.length &&
              !this.groupedItems().closed.length) {
              Notice({ title: localized($r('app.string.home_search_empty')) })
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
              Button($r('app.string.bot_more_closed'), { type: ButtonType.Normal })
                .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
                .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
                .enabled(!this.stale && !this.loading && !this.busy && this.online()).onClick(() => this.refresh(true))
            }
            this.itemAutomationsSection()
          }
        }.width('100%').constraintSize({ maxWidth: 780 }).padding(16).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}

// Array observation alone does not track a nested state's closure from another view.
@Component
struct BotListAsk {
  @ObjectLink answers: BotAskState;
  @Prop hostId: string = '';
  @Prop botId: string = '';
  @BuilderParam content: (card: BotAskCard) => void;

  build() {
    ForEach(askCards(this.answers, this.hostId, this.botId, this.answers.uid), (card: BotAskCard) => {
      this.content(card)
    }, (card: BotAskCard) => card.key)
  }
}
