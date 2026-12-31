import { BotChatAsk } from '../app/BotConversations';
import { pairingScope, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import { UiIcon } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import {
  BOTS_ITEMS, BotItem, BotItemComment, BotItemGroups, BotItemImage,
  BotItemPage, BotItemSnoozeTarget, BotItemStatusWrite, botItemTimestamp,
  formatRelativeTime, groupBotItems, ITEM_CANCEL_NO_REASON, ITEM_COMMENT_ID,
  ITEM_PLAIN_COMMENT, ITEM_WAITING, isBotItemUnread, itemEventNumber
} from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot, RuntimeRpc } from '../rpc/RuntimeRpc';
import {
  BotAttachmentFile, botAttachmentImages, extractBotItemAttachments
} from '../rpc/BotItemAttachments';
import { ATTACHMENT_READ } from '../rpc/ChatMedia';
import { readUtf8 } from '../protocol/Bytes';
import { BotItemAttachments } from './BotItemAttachments';
import { BotItemPicture, ChatMediaSheet } from './ChatMediaSheet';
import { attachmentRpc } from './models/AttachmentDelivery';
import type { ChatMediaRef } from './models/ChatMarkdown';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, Notice, actionFocus } from './Chrome';
import { botItemGlyph, botItemTint } from './BotItemIcon';
import { BotItemDecisionCard, BotQuestionPreview } from './BotItemDecisionCard';
import {
  askCards, beginAskRead, BotAskCard, BotAskKind, BotAskResolution, botAskSession, BotAskSession, BotAskState
} from './models/BotAskSession';
import { BotDecisionSet, needsDecisionHistory, readDecisionPage, retainEarlierEvents } from './models/BotItemDecisions';
import {
  ACTIVITY_BATCH, activityFileKey, ItemActivity, ItemActivityRow, itemStatusText, projectItemActivity
} from './models/BotItemActivity';
import { effectiveGestureBottom, withGestureBottom } from './models/Batch1Polish';
import {
  BotItemBuckets, BotItemGroupKey, formatShowMoreLabel, partitionBotItems,
  shouldShowItemsSyncBanner, sliceGroupOverflow
} from './models/BotItemDisplay';
import { DetailHeader } from './DetailHeader';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { friendlyError, sendError } from './models/Presentation';
import { closedItemsSummary, ClosedItemsSummary } from './models/Batch3aModels';
import { SemanticStatusDot, UnreadItemDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  BODY, BUTTON_COMPACT, DETAIL_TITLE, FOOTNOTE, MESSAGE_INPUT, META, ROW_SUBTITLE, ROW_TITLE, ROW_TITLE_MEDIUM, SECTION_HEADER,
  SECTION_PROMINENT, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';

interface DisplayedItemRead {
  identity: string;
  hostId: string;
  botId: string;
  epoch: number;
  uid: string;
  othersLastEventId?: string;
  lastEventId?: string;
}

@Component
export struct BotItemsPage {
  @Require service?: OrcaClientService = undefined;
  @Require bot?: DesktopBot = undefined;
  @Prop hostId: string = '';
  @Prop initialItemNumber: number = 0;
  @Prop initialItemUid?: string = undefined;
  @Prop initialQuestionId?: string = undefined;
  @Prop @Watch('requestRefresh') refreshVersion: number = 0;
  @Prop @Watch('requestRefresh') shownVersion: number = 0;
  @Prop @Watch('requestRefresh') active: boolean = true;
  private refreshQueued = false;
  @Prop chatAsks: BotChatAsk[] = [];
  @Prop chatError: boolean = false;
  @Prop chatLoading: boolean = false;
  @Prop chatConfirmed: boolean = false;
  onAsk?: (chat: BotConversation, ask?: BotChatAsk) => void;
  onCount?: (count: number) => void;
  onItemsChanged?: () => void;
  @Prop @Watch('needsFilterChanged') needsOnly: boolean = false;
  @Prop canCreateAutomation: boolean = false;
  onCreateAutomation: () => void = () => {};
  onNeedsOnly: (needs: boolean) => void = () => {};
  onDetail: (back?: () => void) => void = () => {};
  @Prop embedded: boolean = false;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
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
  @State private filesOpen: boolean = false;
  @State private activity: ItemActivity = { rows: [], earlier: 0, files: [], questionImages: [] };
  private readonly itemScroll: Scroller = new Scroller();
  private listOffset = 0;
  private viewportHeight = 0;
  private contentHeight = 0;
  private following = true;
  private afterLayout?: () => void;
  @State private historyOpen: string[] = [];
  @State private rawOpen: boolean = false;
  @State private detailKind: BotAskKind = 'pending';
  @State private detailVersion: number = 0;
  @State private detailPreview?: BotDecisionSet = undefined;
  private detailStamp = 0;
  @State private mediaEpoch: number = 0;
  @State private runtimeId: string = '';
  private mediaHost = '';
  private mediaRpc?: RuntimeRpc;
  @State private previewOpen: boolean = false;
  @State private previewMedia?: ChatMediaRef = undefined;
  @State private previewText: string = '';
  private previewRequest = 0;
  @State @Watch('detailChanged') private uid: string = '';
  @State private busy: boolean = false;
  @State private loading: boolean = false;
  @State private revalidating: boolean = false;
  @State private problem: string = '';
  @State private comment: string = '';
  @State private pending?: BotItemComment = undefined;
  @State private nextStatus: string = '';
  @State private note: string = '';
  @State private needsYouOpen: boolean = true;
  @State private activeOpen: boolean = true;
  @State private waitingOpen: boolean = true;
  @State private plannedOpen: boolean = false;
  @State private closedOpen: boolean = false;
  @State private expandedOverflow: string[] = [];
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
  private listStale: boolean = true;
  private capsEpoch = 0;
  private forceStatus = false;
  @State private localReadVersion: number = 0;
  private identity = '';
  private scope = '';
  private confirmed = false;
  private displayedItemRead?: DisplayedItemRead = undefined;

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
      const identity = host?.fault?.action === 'pair' ? '' : pairingScope(host?.profile);
      const scope = identity ? snapshotKind('items', identity, this.bot?.id) : '';
      if (this.scope !== scope) {
        this.token++;
        this.epoch = 0;
        this.loading = false;
        this.revalidating = false;
        this.identity = identity;
        this.scope = scope;
        this.confirmed = false;
        this.stale = true;
        this.listStale = true;
        this.capsEpoch = 0;
        this.items = [];
        this.expandedOverflow = [];
        this.listOffset = 0;
        this.page = undefined;
        this.listAsks = [];
        this.detailAnswers = undefined;
        this.resetDetail();
        this.closedCursor = '';
        this.seen = 0;
        this.selected = [];
        this.nextStatus = '';
        this.pending = undefined;
        this.comment = '';
        this.note = '';
        if (scope) {
          this.previewItems(scope);
          this.service?.itemReads?.hydrate(this.hostId, identity).then(changed => {
            if (changed && this.visible && this.scope === scope) {
              this.localReadVersion++;
            }
          });
        }
      }
      if (this.state === ConnectionState.Connected && host?.fault?.action !== 'pair' && this.epoch !== host?.connectionEpoch) {
        this.stale = true;
        this.listStale = true;
        this.capsEpoch = 0;
        this.previewOpen = false;
        this.mediaEpoch = 0;
        this.displayedItemRead = undefined;
        this.token++;
        this.loading = false;
        this.revalidating = false;
        this.epoch = host?.connectionEpoch ?? 0;
        this.requestRefresh();
      } else if (this.state !== ConnectionState.Connected) {
        this.previewOpen = false;
        this.stale = true;
        this.listStale = true;
        this.capsEpoch = 0;
        this.epoch = 0;
        this.mediaEpoch = 0;
        this.displayedItemRead = undefined;
        this.token++;
        this.loading = false;
        this.revalidating = false;
      }
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.displayedItemRead = undefined;
    this.cancelPosition();
    this.refreshQueued = false;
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

  private detailAsk(): BotDecisionSet | undefined {
    const state = this.detailAnswers;
    return this.detailKind === 'ready' && state?.hostId === this.hostId && state.botId === this.bot?.id &&
      state.uid === this.uid && state.questionVersion === this.detailVersion ? state.ask : undefined;
  }

  private resetDetail(): void {
    this.previewOpen = false;
    this.filesOpen = false;
    this.following = true;
    this.displayedItemRead = undefined;
    this.cancelPosition();
    this.historyOpen = [];
    this.rawOpen = false;
    this.detailKind = 'pending';
    this.detailPreview = undefined;
    this.detailStamp = 0;
    this.activity = { rows: [], earlier: 0, files: [], questionImages: [] };
  }

  private manualRefresh(): void {
    this.forceStatus = true;
    this.onItemsChanged?.();
    this.requestRefresh();
  }

  private async verifyCapabilities(token: number, hostId: string, botId: string, rpc: RuntimeRpc,
    force: boolean = false): Promise<boolean> {
    if (!force && this.capsEpoch === this.epoch && this.caps.includes(BOTS_ITEMS) &&
      this.mediaHost === hostId && this.mediaRpc === rpc) {
      return true;
    }
    const status = await rpc.status();
    if (!this.currentRead(token, hostId, botId, rpc)) {
      return false;
    }
    this.caps = status.capabilities ?? [];
    this.capsEpoch = this.epoch;
    this.mediaHost = hostId;
    this.mediaRpc = rpc;
    this.runtimeId = status.runtimeId;
    if (!this.caps.includes(BOTS_ITEMS)) {
      this.mediaEpoch = 0;
      this.problem = localized($r('app.string.bot_items_unavailable'));
      return false;
    }
    return true;
  }

  private requestRefresh(): void {
    if (!this.visible) return;
    this.refreshQueued = true;
    if (!this.active && !this.busy) {
      this.token++;
      this.loading = false;
      this.revalidating = false;
      this.stale = true;
    }
    if (this.active && this.online() && !this.loading && !this.revalidating && !this.busy && this.epoch) {
      this.refresh();
    }
  }

  private currentRead(token: number, hostId: string, botId: string, rpc: RuntimeRpc): boolean {
    const host = this.service!.getHostSnapshot(hostId);
    return this.visible && token === this.token && this.hostId === hostId && this.bot?.id === botId &&
      host?.state === ConnectionState.Connected && host.connectionEpoch === this.epoch &&
      host.fault?.action !== 'pair' && this.scope === snapshotKind('items', pairingScope(host.profile), botId) &&
      this.service!.rpcFor(hostId) === rpc;
  }

  private async refresh(older: boolean = false): Promise<void> {
    if (!this.online() || !this.visible || !this.active) {
      return;
    }
    if (!older) this.refreshQueued = false;
    const token = ++this.token;
    const silent = !older && this.items.length > 0 && !this.uid;
    if (silent) {
      this.revalidating = true;
    } else {
      this.loading = true;
    }
    if (!older) {
      this.stale = true;
      this.listStale = true;
    }
    const forceCaps = !older && this.forceStatus;
    if (!older) this.forceStatus = false;
    this.problem = '';
    try {
      const hostId = this.hostId;
      const botId = this.bot!.id;
      const rpc = this.service!.rpcFor(hostId);
      const current = (): boolean => this.currentRead(token, hostId, botId, rpc);
      if (!await this.verifyCapabilities(token, hostId, botId, rpc, forceCaps)) {
        return;
      }
      // A chat link can point to an old closed item outside every loaded list page.
      let detailFailed = false;
      if (this.uid && !older) {
        try {
          if (!await this.readItem(this.uid, token)) {
            detailFailed = true;
          }
        } catch (error) {
          if (!current()) return;
          detailFailed = true;
          this.mediaEpoch = 0;
          this.problem = friendlyError(error as Error, localized($r('app.string.bot_item_open_failed')));
        }
        if (!current()) {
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
        if (!current()) return;
      }
      const stamp = beginAskRead();
      const list = await rpc.readBotItems(botId, older ? this.closedCursor : undefined);
      if (!current()) {
        return;
      }
      const unique = new Map<string, BotItem>();
      for (const item of list.items) {
        if (item.owner.botId !== this.bot!.id || !item.uid) continue;
        const prior = unique.get(item.uid);
        if (!prior || itemEventNumber(item.lastEventId) >= itemEventNumber(prior.lastEventId)) unique.set(item.uid, item);
      }
      const owned = Array.from(unique.values());
      const old = older ? this.items.filter(item => !owned.some(next => next.uid === item.uid)) : [];
      const next = old.concat(owned);
      if (JSON.stringify(this.items) !== JSON.stringify(next)) this.items = next;
      this.confirmed = true;
      this.onCount?.(groupBotItems(next).needsYou.length);
      this.listStale = false;
      if (!this.uid || (!detailFailed && !!this.currentDetail(this.uid))) {
        this.stale = false;
      }
      snapshots.write(hostId, this.scope, { items: this.items });
      if (!this.uid) this.mediaEpoch = this.epoch;
      this.closedCursor = list.nextClosedCursor ?? '';
      if (!older) {
        const asks: BotAskState[] = [];
        for (const item of owned) {
          if (item.uid === this.uid) {
            // A close may arrive between show and list, or show may have failed.
            // Non-closed list rows can omit waitingAsk and cannot retire the draft.
            if (item.status === 'done' || item.status === 'canceled') {
              const result = this.askSession().resolve(stamp, item);
              if (result.kind === 'closed') {
                this.detailKind = 'closed';
                this.detailPreview = undefined;
              }
            }
            continue;
          }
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
          const opened = await this.readItem(match.uid, token);
          if (current()) this.stale = !opened || !this.currentDetail(match.uid);
          return;
        }
        if (!this.closedCursor) {
          this.pendingInitialItem = false;
          this.problem = localizedArgs($r('app.string.bot_item_not_found'), this.initialItemNumber);
        }
      }
      if (!this.uid) {
        // Keep the list interactive while histories load in the background.
        // A new event must be able to refresh even while a partial history is outstanding.
        this.loadPartialAsks(token);
      }
    } catch (error) {
      if (token === this.token) {
        this.problem = friendlyError(error as Error, localized($r('app.string.bot_items_read_failed')));
      }
    } finally {
      if (token === this.token) {
        this.loading = false;
        this.revalidating = false;
        if (this.refreshQueued) this.requestRefresh();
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
      () => this.currentRead(token, hostId, botId, rpc), previous);
  }

  private publishItem(data: BotItemPage, stamp: number, result: BotAskResolution, session: BotAskSession,
    older: boolean = false): void {
    const item = data.item;
    const previous = this.page?.item;
    if ((previous?.waitingAsk || previous?.question?.eventId) !== (item.waitingAsk || item.question?.eventId)) {
      this.rawOpen = false;
    }
    const state = session.state(item.uid);
    this.uid = item.uid;
    this.pendingInitialItem = false;
    this.detailStamp = stamp;
    this.detailAnswers = state;
    this.detailVersion = state.questionVersion;
    this.detailKind = result.kind;
    this.detailPreview = result.preview;
    const opening = previous?.uid !== item.uid;
    const activity = projectItemActivity(data, result.ask ?? result.preview, result.kind === 'closed',
      opening ? undefined : this.activity, older, this.following);
    if (opening) {
      this.following = true;
      this.positionAfterLayout('latest');
    } else if (older && activity.rows.length > this.activity.rows.length) {
      this.positionAfterLayout('earlier');
    } else if (!older && this.following && previous?.lastEventId !== item.lastEventId) {
      this.positionAfterLayout('latest');
    }
    this.activity = activity;
    this.mediaEpoch = this.epoch;
    this.page = data;
    if (item.status === 'done' || item.status === 'canceled') this.closedOpen = true;
    // Defer per-item local read until didLayout completes, the tail is visible, no overlay covers it,
    // and the exact (identity, host, bot, epoch, uid) matches. Never advance the shared Bot seenEventId cursor.
    if (this.visible && this.uid === item.uid && this.identity && this.bot?.id && this.epoch > 0) {
      this.displayedItemRead = {
        identity: this.identity,
        hostId: this.hostId,
        botId: this.bot.id,
        epoch: this.epoch,
        uid: item.uid,
        othersLastEventId: item.othersLastEventId,
        lastEventId: item.lastEventId
      };
      this.confirmVisibleItemRead();
    } else {
      this.displayedItemRead = undefined;
    }
  }

  private confirmVisibleItemRead(): void {
    const shown = this.displayedItemRead;
    if (!shown || !this.visible || !this.active || !this.online() || this.previewOpen ||
      !!this.afterLayout || !this.following) {
      return;
    }
    const host = this.service?.getHostSnapshot(this.hostId);
    if (!host || host.state !== ConnectionState.Connected || host.connectionEpoch !== this.epoch ||
      host.fault?.action === 'pair' || pairingScope(host.profile) !== this.identity ||
      this.hostId !== shown.hostId || this.bot?.id !== shown.botId ||
      this.identity !== shown.identity || this.epoch !== shown.epoch ||
      this.uid !== shown.uid || this.page?.item.uid !== shown.uid ||
      this.page?.item.owner.botId !== shown.botId) {
      return;
    }
    if (this.service?.itemReads?.recordViewed(shown.identity, shown.hostId, shown.botId, shown.uid,
      shown.othersLastEventId, shown.lastEventId)) {
      this.localReadVersion++;
    }
  }

  private async readItem(uid: string, token: number, before?: string): Promise<boolean> {
    const session = this.askSession();
    const epoch = this.epoch;
    let id = uid;
    let published = false;
    for (let attempt = 0; attempt < 2; attempt++) {
      // Pagination prepends history to the existing snapshot. It must never
      // promote that old item's clock above a newer edit, receipt or chat read.
      const previous = !attempt && before ? this.page : undefined;
      const stamp = previous && this.detailStamp ? this.detailStamp : beginAskRead();
      const data = await this.fetchItem(id, token, previous);
      const resolvingNumber = !this.uid && this.pendingInitialItem && id === String(this.initialItemNumber);
      if (token !== this.token || !this.visible || epoch !== this.epoch || session.hostId !== this.hostId ||
        session.botId !== this.bot?.id || (id !== this.uid && !resolvingNumber)) return false;
      if (!data) {
        if (resolvingNumber) return false;
        this.mediaEpoch = 0;
        this.stale = true;
        this.displayedItemRead = undefined;
        this.detailKind = 'invalid';
        this.detailPreview = undefined;
        this.problem = localized($r('app.string.bot_item_moved'));
        return false;
      }
      const result = session.resolve(stamp, data.item, data.events);
      const display = previous ? data : retainEarlierEvents(data, this.page);
      this.publishItem(display, stamp, result, session, !!previous);
      published = true;
      if (result.kind !== 'stale' && result.kind !== 'pending') break;
      id = data.item.uid;
    }
    return published;
  }

  private showEarlier(uid: string): void {
    if (this.uid !== uid || !this.activity.earlier || this.afterLayout) return;
    this.positionAfterLayout('earlier');
    this.activity.earlier = Math.max(0, this.activity.earlier - ACTIVITY_BATCH);
  }

  private trackPosition(): void {
    if (!this.uid || this.page?.item.uid !== this.uid) return;
    const gap = this.contentHeight - this.viewportHeight - this.itemScroll.currentOffset().yOffset;
    this.following = gap <= 48;
    if (this.following) {
      this.confirmVisibleItemRead();
    }
  }

  private cancelPosition(): void {
    if (!this.afterLayout) return;
    this.getUIContext().getUIObserver().off('didLayout', this.afterLayout);
    this.afterLayout = undefined;
  }

  // A rolling tail can replace a row with one of exactly the same height. Wait for
  // layout even then, and use the final composer/viewport size without animation.
  private positionAfterLayout(target: 'latest' | 'earlier' | 'list'): void {
    this.cancelPosition();
    const uid = this.uid;
    const height = this.contentHeight;
    const place = (): void => {
      if (this.afterLayout !== place) return;
      this.cancelPosition();
      if (!this.visible || this.uid !== uid || (uid && this.page?.item.uid !== uid)) return;
      if (target === 'list') {
        this.itemScroll.scrollTo({ xOffset: 0, yOffset: this.listOffset });
      } else if (target === 'earlier') {
        this.itemScroll.scrollBy(0, this.contentHeight - height);
      } else if (this.following) {
        this.itemScroll.scrollTo({ xOffset: 0, yOffset: Math.max(0, this.contentHeight - this.viewportHeight) });
      }
      if (target === 'latest') {
        this.confirmVisibleItemRead();
      }
    };
    this.afterLayout = place;
    this.getUIContext().getUIObserver().on('didLayout', place);
  }

  private async select(uid: string, older: boolean = false): Promise<void> {
    if (!this.online() || this.busy || this.pending || (this.loading && !this.items.length)) {
      return;
    }
    this.revalidating = false;
    if (uid !== this.uid) {
      if (!this.uid) this.listOffset = this.itemScroll.currentOffset().yOffset;
      this.uid = uid;
      this.stale = true;
      this.descriptionExpanded = false;
      this.descriptionLong = true;
      this.resetDetail();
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
      this.stale = true;
      this.listStale = true;
      this.positionAfterLayout('list');
      this.refresh();
    } else {
      const token = ++this.token;
      const hostId = this.hostId;
      const botId = this.bot!.id;
      this.loading = true;
      try {
        const rpc = this.service!.rpcFor(hostId);
        if (!older && !await this.verifyCapabilities(token, hostId, botId, rpc)) {
          return;
        }
        const ok = await this.readItem(uid, token, older ? this.page?.earlierCursor : undefined);
        // Independently confirm the opened detail even if an in-flight list refresh was superseded.
        if (!older && ok && this.currentRead(token, hostId, botId, rpc) && this.currentDetail(uid) &&
          this.capsEpoch === this.epoch && this.caps.includes(BOTS_ITEMS) && !this.problem) {
          this.stale = false;
        }
      } catch (error) {
        if (token === this.token) {
          this.problem = friendlyError(error as Error, localized($r('app.string.bot_item_open_failed')));
        }
      } finally {
        if (token === this.token) {
          this.loading = false;
          if (this.refreshQueued) this.requestRefresh();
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
          if (this.active === false) this.refreshQueued = true;
          else await this.refresh();
          if (current()) this.onItemsChanged?.();
        }
      } catch (error) {
        if (current()) {
          this.problem = friendlyError(error as Error, localized($r('app.string.bot_items_read_failed')));
        }
      } finally {
        this.busy = false;
        if (this.refreshQueued) this.requestRefresh();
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
    if (this.listStale === true || this.confirmed === false) return;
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
      const matches = tree.chats.filter(chat => chat.chatId === item.chat.id && !chat.run);
      const row = matches[0];
      if (token !== this.token || this.currentDetail(item.uid)?.chat?.id !== item.chat.id) {
        return;
      }
      if (!row || row.closed || matches.length !== 1 || tree.chats.some(other => !other.run && other !== row &&
        (other.liveSessionId ?? other.chatId) === (row.liveSessionId ?? row.chatId))) {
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
      if (this.refreshQueued) this.requestRefresh();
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
    const detail = uid ? this.page?.item : undefined;
    const menu = statuses.map((status): MenuElement => ({
      value: (detail?.status === status ? '✓ ' : '') + itemStatusText(status),
      action: () => {
        if (this.hostId !== hostId || this.bot?.id !== botId || this.epoch !== epoch ||
          !this.canChangeStatus(uid) || (status === 'waiting' && !this.caps.includes(ITEM_WAITING))) return;
        this.note = '';
        this.nextStatus = status;
      }
    }));
    if (detail && detail.uid === uid && detail.status !== 'done' && detail.status !== 'canceled' &&
      (detail.snoozedUntil ?? 0) <= Date.now()) {
      menu.push({ value: localized($r('app.string.bot_snooze_hour')), action: () => {
        if (this.hostId !== hostId || this.bot?.id !== botId || this.epoch !== epoch ||
          !this.canChangeStatus(uid) || (this.page?.item.snoozedUntil ?? 0) > Date.now()) return;
        this.snooze(uid);
      } });
    }
    return menu;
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
        enabled: !this.listStale && this.confirmed && this.online() && !this.busy && !this.loading,
        action: () => {
          if (!this.listStale && this.confirmed && this.online() && !this.busy && !this.loading) {
            this.markRead();
          }
        }
      },
      {
        value: localized($r('app.string.action_refresh')),
        action: () => {
          if (this.online() && !this.busy && !this.loading) {
            this.manualRefresh();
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
          Text(localizedArgs($r('app.string.bot_confirm_status'), itemStatusText(this.nextStatus)))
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
    this.expandedOverflow = [];
    this.selected = [];
    this.selectMode = false;
  }

  private changeFilter(mode: string): void {
    this.onNeedsOnly(mode === 'needs');
    this.filterMode = mode;
    this.expandedOverflow = [];
    this.selected = [];
    this.selectMode = false;
    if (mode === 'needs') this.needsYouOpen = true;
    if (mode === 'closed') this.closedOpen = true;
  }

  private activeFilterMode(): string {
    return this.needsOnly ? 'needs' : this.filterMode;
  }

  private allConfirmed(): boolean {
    return this.online() && this.confirmed && !this.loading && !this.revalidating && !this.problem && !this.stale &&
      (!this.embedded || (this.chatConfirmed && !this.chatLoading && !this.chatError));
  }

  private openAsk(ask: BotChatAsk): void {
    if (!this.visible || !this.active || !this.online() || !this.chatConfirmed || this.chatLoading || this.chatError) return;
    const current = this.visibleAsks().find(row => row.key === ask.key && row.chat.id === ask.chat.id &&
      row.chat.liveSessionId === ask.chat.liveSessionId && row.question === ask.question);
    if (current) this.onAsk?.(current.chat, current);
  }

  private visibleAsks(): BotChatAsk[] {
    if (this.selectMode || (!this.needsOnly && this.filterMode === 'closed')) return [];
    return !this.needsOnly && this.filterMode === 'unread' ? this.chatAsks.filter(row => row.chat.unread) : this.chatAsks;
  }

  private itemUnread(item: BotItem): boolean {
    const version = this.localReadVersion;
    if (version >= 0 && this.service?.itemReads && this.identity && this.bot?.id) {
      return this.service.itemReads.isUnread(this.identity, this.hostId, this.bot.id, item.uid, item, this.seen);
    }
    return isBotItemUnread(item, this.seen);
  }

  private itemBuckets(): BotItemBuckets {
    return partitionBotItems(this.items, this.activeFilterMode(), (item: BotItem) => this.itemUnread(item));
  }

  private groupedItems(): BotItemGroups {
    if (this.needsOnly) return { needsYou: groupBotItems(this.items).needsYou, active: [], closed: [] };
    if (this.filterMode === 'needs') return { needsYou: groupBotItems(this.items).needsYou, active: [], closed: [] };
    if (this.filterMode === 'unread') {
      return groupBotItems(this.items.filter(item => this.itemUnread(item)));
    }
    if (this.filterMode === 'closed') return { needsYou: [], active: [], closed: groupBotItems(this.items).closed };
    return groupBotItems(this.items);
  }

  private activeItems(group: string): BotItem[] {
    const buckets = this.itemBuckets();
    if (group === 'working') return buckets.working;
    if (group === 'waiting') return buckets.waiting;
    return buckets.planned;
  }

  private expandGroupOverflow(group: BotItemGroupKey): void {
    if (!this.expandedOverflow.includes(group)) {
      this.expandedOverflow = this.expandedOverflow.concat(group);
    }
  }

  private closedSummary(): ClosedItemsSummary {
    const closed = this.itemBuckets().closed;
    return {
      closed: closed.length,
      added: closed.filter(item => this.itemUnread(item)).length
    };
  }

  private filterMenu(): MenuElement[] {
    const active = this.needsOnly ? 'needs' : this.filterMode;
    const label = (mode: string, name: Resource): string => (mode === active ? '✓ ' : '') + localized(name);
    return [
      { value: label('all', $r('app.string.ws_all')), action: () => this.changeFilter('all') },
      { value: label('needs', $r('app.string.activity_attention')), action: () => this.changeFilter('needs') },
      { value: label('unread', $r('app.string.unread')), action: () => this.changeFilter('unread') },
      { value: label('closed', $r('app.string.bot_closed')), action: () => this.changeFilter('closed') }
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
    if (!this.uid && this.inlineReplyUid !== uid) this.comment = '';
    this.inlineReplyUid = this.inlineReplyUid === uid ? '' : uid;
  }

  private canReply(): boolean {
    return !this.stale && !this.revalidating && this.online() && this.caps.includes(BOTS_ITEMS) &&
      !this.busy && !this.loading && !this.pending;
  }

  private currentCard(card: BotAskCard, detail: boolean): boolean {
    const state = card.answers;
    const host = this.service?.getHostSnapshot(this.hostId);
    return this.visible && this.canReply() && host?.state === ConnectionState.Connected &&
      host.profile.hostId === this.hostId && host.connectionEpoch === this.epoch &&
      this.hostId === state.hostId && this.bot?.id === state.botId && state.ask === card.ask &&
      (detail ? !!this.currentDetail(card.ask.uid) && this.inlineReplyUid !== this.uid && this.detailAnswers === state &&
        this.detailAsk() === card.ask &&
        (!this.targetQuestion || this.targetQuestion === card.ask.eventId) :
        !this.uid && !this.selectMode && this.needsYouOpen && this.listAsks.includes(state));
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

  private groupGlyph(group: BotItemGroupKey): Resource {
    switch (group) {
      case 'needsYou': return $r('app.media.ui_help_circle');
      case 'working': return $r('app.media.ui_progress_ring');
      case 'waiting': return $r('app.media.ui_pause');
      case 'closed': return $r('app.media.ui_check_circle');
      default: return $r('app.media.ui_circle');
    }
  }

  private groupTint(group: BotItemGroupKey): Resource {
    switch (group) {
      case 'needsYou': return $r('app.color.orca_status_question');
      case 'working': return $r('app.color.orca_status_working');
      case 'waiting': return $r('app.color.orca_status_question');
      case 'closed': return $r('app.color.orca_status_done');
      default: return $r('app.color.orca_muted');
    }
  }

  @Builder
  showMoreButton(group: BotItemGroupKey, hiddenCount: number) {
    Button(formatShowMoreLabel(hiddenCount), { type: ButtonType.Normal })
      .width('100%').constraintSize({ minHeight: 42 }).borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
      .fontSize(FOOTNOTE.fontSize).fontWeight(FontWeight.Medium)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .onClick(() => this.expandGroupOverflow(group))
  }

  @Builder
  activeGroup(group: BotItemGroupKey, label: string, expanded: boolean, toggle: () => void, first: boolean) {
    if (this.activeItems(group).length) {
      this.groupHeader(label, this.activeItems(group).length, expanded, toggle,
        first && !this.selectMode && !this.groupedItems().needsYou.length && !this.visibleAsks().length,
        '', group)
      if (expanded) {
        GroupedCard() {
          ForEach(sliceGroupOverflow(this.activeItems(group), this.expandedOverflow.includes(group)).visible.map(item => item.uid),
            (uid: string, index: number) => {
              if (index > 0) {
                Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle')).margin({ left: 38, right: 14 })
              }
              BotCompactItemRow({
                item: this.activeItems(group).find(entry => entry.uid === uid)!,
                unread: this.itemUnread(this.activeItems(group).find(entry => entry.uid === uid)!),
                selectMode: this.selectMode,
                selected: this.selected.includes(uid),
                selectionEnabled: !this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(uid)),
                paused: !this.active,
                timeLabel: this.snoozeLabel(this.activeItems(group).find(entry => entry.uid === uid)!.snoozedUntil) ||
                  this.itemRelativeTime(this.activeItems(group).find(entry => entry.uid === uid)!),
                onToggleSelect: (checked: boolean) => {
                  this.selected = checked ? this.selected.concat(uid) : this.selected.filter(id => id !== uid);
                },
                onOpen: () => this.select(uid)
              })
            }, (uid: string) => 'ac:' + uid)
          if (sliceGroupOverflow(this.activeItems(group), this.expandedOverflow.includes(group)).hiddenCount > 0) {
            Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle')).margin({ left: 14, right: 14 })
            this.showMoreButton(group, sliceGroupOverflow(this.activeItems(group), this.expandedOverflow.includes(group)).hiddenCount)
          }
        }
      }
    }
  }

  @Builder
  groupHeader(title: string, count: number, expanded: boolean, onToggle: () => void, showOverflow: boolean = false,
    countLabel: string = '', group?: BotItemGroupKey) {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          if (group) {
            UiIcon({ glyph: this.groupGlyph(group), iconSize: 15, tint: this.groupTint(group) })
          }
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
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        TextArea({ text: this.comment, placeholder: localized($r('app.string.bot_enter_note')) })
          .maxLength(8000).layoutWeight(1).constraintSize({ minHeight: 44, maxHeight: 150 })
          .fontSize(MESSAGE_INPUT.fontSize).lineHeight(lineHeightFp(MESSAGE_INPUT))
          .barState(BarState.Off)
          .padding({ left: 10, right: 12, top: 11, bottom: 11 }).backgroundColor(Color.Transparent)
          .fontColor($r('app.color.orca_ink')).enabled(!this.busy && !this.pending)
          .onChange(value => this.comment = value)
        if (!this.pending) {
          Button({ type: ButtonType.Normal }) {
            Stack() {
              UiIcon({ glyph: $r('app.media.ui_arrow_up'), iconSize: 19,
                tint: this.canReply() && !!this.comment.trim() ? $r('app.color.orca_panel') :
                  $r('app.color.orca_send_disabled_ink') })
            }.width(38).height(38).borderRadius(19)
              .backgroundColor(this.canReply() && !!this.comment.trim() ? $r('app.color.orca_ink') :
                $r('app.color.orca_answer_row'))
          }.width(44).height(44).padding(0).borderRadius(22).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.bot_post_note'))).focusBox(actionFocus())
            .enabled(this.canReply() && !!this.comment.trim()).onClick(() => this.submitInlineReply(item))
        }
      }.width('100%').alignItems(VerticalAlign.Bottom)
      if (this.pending) {
        Flex({ wrap: FlexWrap.Wrap }) {
          if (this.pending.requestId) {
            Button(localized($r('app.string.bot_retry_note')), { type: ButtonType.Normal })
              .borderRadius(RADIUS.control).constraintSize({ minHeight: 44 }).backgroundColor(Color.Transparent)
              .fontColor($r('app.color.orca_accent')).focusBox(actionFocus())
              .enabled(!this.stale && this.online() && !this.busy && !this.loading).onClick(() => this.submitInlineReply(item))
          }
          Button(localized($r('app.string.bot_end_confirm')), { type: ButtonType.Normal })
            .borderRadius(RADIUS.control).constraintSize({ minHeight: 44 }).focusBox(actionFocus())
            .fontColor($r('app.color.orca_ink')).backgroundColor(Color.Transparent).enabled(!this.busy)
            .onClick(() => {
              this.pending = undefined;
              this.comment = '';
              this.problem = '';
            })
        }.width('100%')
      }
    }.width('100%').padding(6).backgroundColor($r('app.color.orca_sheet_group'))
      .border({ color: $r('app.color.orca_composer_border'), width: 0.5 }).borderRadius(RADIUS.floating)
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
          Row({ space: 6 }) {
            Text((Number.isSafeInteger(item.number) && item.number > 0 ? '#' + item.number.toString() + ' ' : '') + item.title)
              .fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(this.itemUnread(item) ? FontWeight.Bold : FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (this.itemUnread(item) || this.itemRelativeTime(item)) {
              Row({ space: 5 }) {
                if (this.itemUnread(item)) {
                  UnreadItemDot({ dotSize: 6 })
                }
                if (this.itemRelativeTime(item)) {
                  Text(this.itemRelativeTime(item))
                    .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                    .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
                    .maxLines(1).flexShrink(0)
                }
              }.alignItems(VerticalAlign.Center).flexShrink(0)
            }
          }.width('100%').alignItems(VerticalAlign.Top)
          if (item.question?.gist && !this.listAsks.some(state => state.uid === item.uid)) {
            Text(extractBotItemAttachments(item.question?.gist ?? '').cleanText)
              .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_secondary'))
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top)
        .accessibilityText((Number.isSafeInteger(item.number) && item.number > 0 ? '#' + item.number.toString() + ' ' : '') +
          item.title + (this.itemUnread(item) ? ' · ' + localized($r('app.string.read_state_unread')) : ''))
        .onClick(() => this.select(item.uid))
      ForEach(this.listAsks.filter(state => !this.selectMode && state.uid === item.uid), (state: BotAskState) => {
        BotListAsk({
          answers: state, hostId: this.hostId, botId: this.bot?.id ?? '',
          available: this.canReply(), caps: this.caps, attachments: this.listAttachments,
          isCurrent: (card: BotAskCard) => this.currentCard(card, false),
          onSubmit: (card: BotAskCard) => this.submitDecisionReply(card, false)
        })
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
  listAttachments(card: BotAskCard) {
    this.attachments(card.ask.files?.slice() ?? [], card.ask.images?.slice())
  }

  @Builder
  compactItemRow(item: BotItem) {
    BotCompactItemRow({
      item,
      unread: this.itemUnread(item),
      selectMode: this.selectMode,
      selected: this.selected.includes(item.uid),
      selectionEnabled: !this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(item.uid)),
      paused: !this.active,
      timeLabel: this.snoozeLabel(item.snoozedUntil) || this.itemRelativeTime(item),
      onToggleSelect: (checked: boolean) => {
        this.selected = checked ? this.selected.concat(item.uid) : this.selected.filter(uid => uid !== item.uid);
      },
      onOpen: () => this.select(item.uid)
    })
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
        if (this.canCreateAutomation && this.online() && !this.listStale) {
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

  private previewAttachment(file: BotAttachmentFile): boolean {
    const image = /\.(png|jpe?g|gif|webp)$/i.test(file.name);
    if (!image && !/\.(txt|md|markdown|log|json5?|ya?ml|xml|csv|diff|patch|[cm]?[jt]sx?|ets|py|sh|css|html?|c|cpp|h|java|rs|go)$/i.test(file.name)) {
      return false;
    }
    const rpc = this.mediaRpc;
    const epoch = this.mediaEpoch;
    if (!this.visible || !this.mediaAvailable() || !this.service || !rpc ||
      attachmentRpc(this.service, this.hostId, epoch) !== rpc || !this.caps.includes(ATTACHMENT_READ)) return false;
    this.previewMedia = { kind: image ? 'image' : 'text', source: file.path, title: file.name };
    this.previewText = localized($r('app.string.tool_loading'));
    this.previewOpen = true;
    const request = ++this.previewRequest;
    if (!image) this.readTextPreview(file.path, rpc, epoch, request);
    return true;
  }

  private async readTextPreview(path: string, rpc: RuntimeRpc, epoch: number, request: number): Promise<void> {
    const runtime = this.runtimeId;
    const active = (): boolean => this.visible && this.previewOpen && request === this.previewRequest &&
      this.mediaAvailable() && this.mediaEpoch === epoch && this.runtimeId === runtime && !!this.service &&
      attachmentRpc(this.service, this.hostId, epoch) === rpc;
    // Only preview a complete UTF-8 file that fits the first verified attachment range.
    // Never route an opaque attachment through workspace file APIs or execute markup.
    let bytes = new Uint8Array(0);
    try {
      await rpc.downloadAttachment(path, runtime, epoch, active, async chunk => {
        bytes = chunk;
        return chunk.byteLength;
      }, (received, total) => {
        if (received < total) throw new Error('Preview limit');
      });
      if (!active()) return;
      const text = readUtf8(bytes);
      this.previewText = text && !text.includes('\0') ? text : localized($r('app.string.tool_no_preview'));
    } catch {
      if (active()) this.previewText = localized($r('app.string.tool_no_preview'));
    }
  }

  private previewTitle(): string {
    return this.previewMedia?.title.trim() || localized($r('app.string.agent22_media_title'));
  }

  @Builder
  attachmentPreview() {
    if (this.previewMedia?.kind === 'image') {
      ChatMediaSheet({ media: this.previewMedia, hostTitle: this.previewTitle(), rpc: this.mediaRpc, online: this.mediaAvailable(),
        connectionEpoch: this.mediaEpoch })
    } else {
      Scroll() {
        Text(this.previewText).width('100%').padding(16).fontSize(BODY.fontSize)
          .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
      }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
    }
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
        onPreview: (entry: BotAttachmentFile) => this.previewAttachment(entry),
        connectionEpoch: this.mediaEpoch, online: this.mediaAvailable(), supported: this.caps.includes(ATTACHMENT_READ) })
    }, (file: BotAttachmentFile) => activityFileKey(this.hostId, file))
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

  private measureDetail(item: BotItem, width: number): void {
    if (this.page?.item.uid !== item.uid || width <= 0) return;
    let long = !!item.description;
    try {
      if (item.description) {
        const ui = this.getUIContext();
        const size = ui.getMeasureUtils().measureTextSize({ textContent: item.description, constraintWidth: width,
          lineHeight: lineHeightFp(ROW_SUBTITLE), fontSize: ROW_SUBTITLE.fontSize + 'fp',
          wordBreak: WordBreak.BREAK_WORD });
        const height = Number(size.height);
        long = !(height > 0 && height <= Math.ceil(ui.fp2px(ROW_SUBTITLE.lineHeight * 3)));
      }
    } catch {
      // Keep an explicit way to expand a long description.
    }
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
          if (item.status === 'needs_you') {
            SemanticStatusDot({ status: 'question', dotSize: 10 })
          } else {
            UiIcon({ glyph: botItemGlyph(item.status), tint: botItemTint(item.status), iconSize: 16 })
          }
          Text(itemStatusText(item.status)).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
            .fontColor($r('app.color.orca_secondary')).flexShrink(1)
          UiIcon({ glyph: $r('app.media.ui_chevron_down'), tint: $r('app.color.orca_secondary'), iconSize: 14 })
        }.constraintSize({ maxWidth: 180 }).flexShrink(1)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(localized($r('app.string.bot_change_status')) + '，' + itemStatusText(item.status))
      .enabled(this.canChangeStatus(item.uid)).bindMenu(this.statusMenu(item.uid))
    if (item.wait?.text) {
      Text(item.wait.text).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary')).width('100%').wordBreak(WordBreak.BREAK_WORD)
        .padding({ left: 16, right: 16, bottom: 8 }).copyOption(CopyOptions.LocalDevice)
    }
    if (this.nextStatus) {
      Column({ space: 8 }) {
        this.statusConfirmation(item.uid)
      }.padding({ left: 16, right: 16, bottom: 8 })
    }
  }

  @Builder
  detailAction(item: BotItem, chat: boolean, label: string, value: string) {
    GroupedDivider({ insetStart: 16 })
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        Text(label).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
          .fontColor($r('app.color.orca_ink')).textAlign(TextAlign.Start).layoutWeight(1)
        UiIcon({ glyph: chat ? $r('app.media.ui_message_circle') : $r('app.media.ui_calendar_clock'),
          tint: $r('app.color.orca_secondary'), iconSize: 14 })
        if (value) {
          Text(value).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
            .fontColor($r('app.color.orca_secondary')).constraintSize({ maxWidth: '55%' })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (chat) {
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 14, tint: $r('app.color.orca_muted') })
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .enabled(this.canReply() && !!this.currentDetail(item.uid)).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(label + ' ' + value).onClick(() => {
        if (!this.canReply() || !this.currentDetail(item.uid)) return;
        if (chat) this.openChat();
        else if ((this.page?.item.snoozedUntil ?? 0) > Date.now()) this.snooze(item.uid);
      })
  }

  @Builder
  summaryCard(item: BotItem) {
    GroupedCard({ onSheet: true }) {
      Column({ space: 8 }) {
        Text(item.title).fontSize(DETAIL_TITLE.fontSize).lineHeight(lineHeightFp(DETAIL_TITLE))
          .fontWeight(DETAIL_TITLE.fontWeight).fontColor($r('app.color.orca_ink')).width('100%')
          .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
        if (item.description) {
          this.description(item.description)
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onAreaChange((_, area) => this.measureDetail(item, Number(area.width) - 32))
    }
    GroupedCard({ onSheet: true }) {
      this.statusRow(item)
      if (item.chat?.id) {
        this.detailAction(item, true, localized($r('app.string.bot_linked_chat')), item.chat.title ?? '')
      }
      if (item.status !== 'done' && item.status !== 'canceled' && this.snoozeLabel(item.snoozedUntil)) {
        this.detailAction(item, false, this.snoozeLabel(item.snoozedUntil), localized($r('app.string.bot_snooze_cancel')))
      }
    }
  }

  @Builder
  doneCard(text: string) {
    GroupedCard({ onSheet: true }) {
      Column({ space: 2 }) {
        Text(t('bot_item_done_means_label', '完成条件')).fontSize(FOOTNOTE.fontSize)
          .lineHeight(lineHeightFp(FOOTNOTE)).fontColor($r('app.color.orca_muted'))
        Text(text).fontSize(BODY.fontSize).lineHeight(lineHeightFp(BODY)).fontColor($r('app.color.orca_ink'))
          .width('100%').wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
          .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12, bottom: 12 })
    }
  }

  private questionText(item: BotItem): string {
    const target = item.waitingAsk || item.question?.eventId;
    const text = this.page?.events.find(event => event.id === target && event.kind === 'commented' &&
      event.actor.kind !== 'owner')?.data.text;
    const summary = typeof item.question?.text === 'string' && item.question.eventId === target ? item.question.text : '';
    const gist = typeof item.question?.gist === 'string' && item.question.eventId === target ? item.question.gist : '';
    return extractBotItemAttachments(summary || (typeof text === 'string' ? text : '') || gist).cleanText;
  }

  @Builder
  fileGroup(uid: string) {
    GroupedCard({ onSheet: true }) {
      if (this.activity.files.length) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            UiIcon({ glyph: $r('app.media.ui_file_text'), tint: $r('app.color.orca_secondary'), iconSize: 18 })
            Text(t('bot_att_files', '附件') + ' · ' + this.activity.files.length.toString())
              .fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_ink')).layoutWeight(1)
              .textAlign(TextAlign.Start)
            DisclosureArrow({ expanded: this.filesOpen })
          }.width('100%')
        }.width('100%').height(48).padding({ left: 16, right: 16 }).borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).focusBox(actionFocus())
          .accessibilityDescription(localized(this.filesOpen ? $r('app.string.chat_collapse') : $r('app.string.chat_expand')))
          .onClick(() => {
            if (uid === this.uid) this.filesOpen = !this.filesOpen;
          })
        if (this.filesOpen) {
          ForEach(this.activity.files, (file: BotAttachmentFile) => {
            GroupedDivider({ insetStart: 16 })
            this.attachments([file])
          }, (file: BotAttachmentFile) => activityFileKey(this.hostId, file))
        }
      }
      if (this.page?.earlierCursor) {
        Text(t('bot_att_earlier', '可点「更早的活动」查看之前的附件。'))
          .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_secondary'))
          .width('100%').padding({ left: 16, right: 16, top: 8, bottom: 8 })
      }
    }
  }

  private actor(row: ItemActivityRow): string {
    return row.event.actor.name || (row.event.actor.kind === 'owner' ? localized($r('app.string.bot_owner')) : 'Bot');
  }

  private actionText(row: ItemActivityRow): string {
    if (row.kind === 'made') return localized($r('app.string.item_ui_created'));
    if (row.kind === 'current') return localized($r('app.string.item_ui_asked'));
    const status = row.event.data.to;
    return [status ? itemStatusText(status) : '', row.body].filter(value => value).join(' · ') ||
      localized($r('app.string.mail_updated'));
  }

  @Builder
  activityTime(row: ItemActivityRow) {
    if (formatRelativeTime(row.event.at)) {
      Text(formatRelativeTime(row.event.at)).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
        .fontColor($r('app.color.orca_muted')).fontFeature(TABULAR_NUMS_FEATURE)
    }
  }

  @Builder
  activityMedia(row: ItemActivityRow) {
    this.attachments(row.files, row.images)
  }

  @Builder
  activityRow(row: ItemActivityRow) {
    if (row.kind === 'comment' || row.kind === 'history') {
      GroupedCard({ onSheet: true, cardRadius: RADIUS.surface }) {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.actor(row)).fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_secondary')).layoutWeight(1)
            this.activityTime(row)
          }.width('100%')
          if (row.kind === 'history') {
            Button(this.historyOpen.includes(row.event.id) ? $r('app.string.chat_collapse') :
              $r('app.string.item_ui_history'), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .fontColor($r('app.color.orca_accent')).padding(0).focusBox(actionFocus()).onClick(() => {
                this.historyOpen = this.historyOpen.includes(row.event.id) ?
                  this.historyOpen.filter(id => id !== row.event.id) : this.historyOpen.concat(row.event.id);
              })
            if (this.historyOpen.includes(row.event.id)) {
              BotQuestionPreview({ context: row.body, decisions: row.decisions })
            }
          } else if (row.body) {
            Text(row.body).fontSize(BODY.fontSize).lineHeight(lineHeightFp(BODY)).width('100%')
              .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
          }
          this.activityMedia(row)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12, bottom: 12 })
      }
    } else {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(this.actor(row) + ' · ' + this.actionText(row)).fontSize(ROW_SUBTITLE.fontSize)
            .lineHeight(lineHeightFp(ROW_SUBTITLE)).layoutWeight(1).fontColor($r('app.color.orca_muted'))
            .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
          this.activityTime(row)
        }.width('100%')
        this.activityMedia(row)
      }.width('100%').padding({ left: 16, right: 16, top: 4, bottom: 4 })
    }
  }

  @Builder
  activityGroup(uid: string) {
    Row({ space: 8 }) {
      Text(t('bot_item_activity_heading', '活动记录')).fontSize(SECTION_HEADER.fontSize)
        .lineHeight(lineHeightFp(SECTION_HEADER)).fontWeight(SECTION_HEADER.fontWeight)
        .fontColor($r('app.color.orca_secondary')).layoutWeight(1)
      if (!this.activity.earlier && this.page?.earlierCursor) {
        Button($r('app.string.bot_earlier_activity'), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .fontColor($r('app.color.orca_accent')).fontSize(FOOTNOTE.fontSize).padding(0)
          .enabled(this.canReply() && !!this.currentDetail(uid)).focusBox(actionFocus())
          .onClick(() => {
            if (this.currentDetail(uid) && this.page?.earlierCursor) this.select(uid, true);
          })
      }
    }.width('100%').constraintSize({ minHeight: 36 }).padding({ left: 16, right: 16 })
    if (this.activity.earlier) {
      Button(localizedArgs($r('app.string.item_ui_earlier'), Math.min(ACTIVITY_BATCH, this.activity.earlier)),
        { type: ButtonType.Normal })
        .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .fontColor($r('app.color.orca_accent')).fontSize(FOOTNOTE.fontSize).focusBox(actionFocus())
        .onClick(() => this.showEarlier(uid))
    }
    ForEach(this.activity.rows.slice(this.activity.earlier), (row: ItemActivityRow) => {
      this.activityRow(row)
    }, (row: ItemActivityRow) => JSON.stringify([this.hostId, uid, row.event.id, row.kind,
      row.decisions.length, this.historyOpen.includes(row.event.id)]))
  }

  @Builder
  questionRecovery(item: BotItem) {
    GroupedCard({ onSheet: true }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(this.loading ? $r('app.string.item_ui_checking') : $r('app.string.item_ui_unverified'))
            .fontSize(ROW_SUBTITLE.fontSize).fontColor($r('app.color.orca_secondary')).layoutWeight(1)
          if (!this.loading) {
            Button($r('app.string.action_retry'), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .fontColor($r('app.color.orca_accent')).focusBox(actionFocus())
              .enabled(this.online() && !this.busy && !this.pending).onClick(() => {
                if (this.uid === item.uid && !this.loading && !this.busy) this.refresh();
              })
          }
        }.width('100%')
        if (this.detailPreview && this.detailAnswers?.canPreview(this.detailStamp, this.detailPreview, item.lastEventId)) {
          BotQuestionPreview({ context: this.detailPreview.context, decisions: this.detailPreview.decisions.slice() })
        } else if (this.questionText(item)) {
          Button(this.rawOpen ? $r('app.string.chat_collapse') : $r('app.string.item_ui_original'),
            { type: ButtonType.Normal })
            .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_accent')).padding(0).focusBox(actionFocus())
            .onClick(() => this.rawOpen = !this.rawOpen)
          if (this.rawOpen) {
            Text(this.questionText(item)).fontSize(BODY.fontSize).lineHeight(lineHeightFp(BODY)).width('100%')
              .fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
          }
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, top: 12, bottom: 12 })
    }
  }

  @Builder
  itemDetail() {
    ForEach(this.detailItems(), (item: BotItem) => {
      this.summaryCard(item)
      if (item.doneMeans) {
        this.doneCard(item.doneMeans)
      }
    }, (item: BotItem) => JSON.stringify([this.hostId, item]))
    if (this.activity.files.length || this.page?.earlierCursor) {
      this.fileGroup(this.uid)
    }
    if (this.activity.rows.length || this.page?.earlierCursor) {
      this.activityGroup(this.uid)
    }
    this.attachments([], this.activity.questionImages)
    if (this.targetQuestion && this.detailAsk()?.eventId !== this.targetQuestion &&
      (this.detailKind === 'closed' || !!this.detailAsk())) {
      Text($r('app.string.bot_ask_expired')).fontColor($r('app.color.orca_answer_destructive'))
      ForEach(askCards(this.detailAnswers, this.hostId, this.bot?.id ?? '', this.uid), (card: BotAskCard) => {
        Button($r('app.string.bot_ask_current'), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
          .fontColor($r('app.color.orca_accent')).focusBox(actionFocus())
          .onClick(() => {
            if (this.currentDetail(card.ask.uid) && this.detailAsk() === card.ask) this.targetQuestion = '';
          })
      }, (card: BotAskCard) => card.key)
    } else if (this.detailAsk() && this.inlineReplyUid !== this.uid && !this.pending) {
      ForEach(askCards(this.detailAnswers, this.hostId, this.bot?.id ?? '', this.uid), (card: BotAskCard) => {
        BotItemDecisionCard({
          ask: card.ask, hostId: this.hostId, caps: this.caps, answers: card.answers, available: this.canReply(),
          isCurrent: () => this.currentCard(card, true),
          onSubmit: () => this.submitDecisionReply(card, true)
        }).padding(16).backgroundColor($r('app.color.orca_answer_surface'))
          .border({ width: 1, color: $r('app.color.orca_answer_border') })
          .borderRadius(RADIUS.surface)
      }, (card: BotAskCard) => card.key)
    } else if (!this.detailAsk() && this.detailKind !== 'closed' &&
      (this.page?.item.question || this.page?.item.waitingAsk || this.targetQuestion)) {
      ForEach(this.detailItems(), (item: BotItem) => {
        this.questionRecovery(item)
      }, (item: BotItem) => JSON.stringify([item.uid, item.lastEventId, item.question?.eventId, this.detailStamp]))
    }
  }

  private listTailGesture(): number {
    return this.uid ? 0 : effectiveGestureBottom(this.gestureBottom, this.keyboardVisible);
  }

  @Builder
  detailComposer(item: BotItem) {
    if (this.caps.includes(ITEM_PLAIN_COMMENT) && (item.question || item.waitingAsk) && !this.pending) {
      Button(this.inlineReplyUid === item.uid ?
        (this.detailAsk() ? $r('app.string.bot_ask_current') : $r('app.string.action_cancel')) : $r('app.string.bot_post_note'),
        { type: ButtonType.Normal })
        .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .fontColor($r('app.color.orca_accent')).focusBox(actionFocus()).enabled(this.canReply())
        .onClick(() => {
          if (this.currentDetail(item.uid) && this.canReply()) this.toggleInlineReply(item.uid);
        })
    }
    if (this.pending || (this.inlineReplyUid === item.uid && this.caps.includes(ITEM_PLAIN_COMMENT)) ||
      (!item.question && !item.waitingAsk)) {
      this.noteEditor(item)
    }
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
              this.filterMode === 'closed' ? $r('app.string.bot_closed') : $r('app.string.ws_all'))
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
      if (this.chatLoading && !this.uid && this.online() && !this.items.length && !this.chatAsks.length) {
        Notice({ title: localized($r('app.string.bot_loading_chats')) })
      } else if (this.chatError && !this.uid && this.online()) {
        Notice({ title: localized($r('app.string.bot_chats_read_failed')), action: localized($r('app.string.action_refresh')),
          onAction: () => this.manualRefresh() })
      }
      if (this.problem) {
        Notice({ title: this.problem, action: this.online() && !this.busy ? localized($r('app.string.action_refresh')) : '', onAction: () => this.manualRefresh() })
      }
      Scroll(this.itemScroll) {
        Column({ space: this.uid ? 8 : 12 }) {
          if (shouldShowItemsSyncBanner(this.items.length, this.loading, this.online(), this.problem) === 'loading' &&
            !(this.chatLoading && !this.uid && this.online() && !this.chatAsks.length) &&
            (!this.uid || !this.page)) {
            Text($r('app.string.bot_reading_items')).fontColor($r('app.color.orca_muted'))
          } else if (this.uid && this.loading && !this.page) {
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
            } else if (!this.visibleAsks().length && this.allConfirmed()) {
              Notice({ title: localized($r('app.string.bot_no_items')), action: localized($r('app.string.action_refresh')), onAction: () => this.manualRefresh() })
            }
            if (this.allConfirmed() && this.items.length && !this.visibleAsks().length && !this.groupedItems().needsYou.length && !this.groupedItems().active.length &&
              !this.groupedItems().closed.length) {
              Notice({ title: localized($r('app.string.home_search_empty')) })
            }
            if (this.groupedItems().needsYou.length || this.visibleAsks().length) {
              this.groupHeader(localized($r('app.string.bot_items_group_needs_you')),
                this.groupedItems().needsYou.length + this.visibleAsks().length, this.needsYouOpen,
                () => this.needsYouOpen = !this.needsYouOpen, !this.selectMode, '', 'needsYou')
              if (this.needsYouOpen) {
                ForEach(this.visibleAsks(), (ask: BotChatAsk) => {
                  Notice({ title: ask.title || localized($r('app.string.bot_tab_chat')), detail: ask.question,
                    action: this.chatConfirmed && !this.chatLoading && !this.chatError ? localized($r('app.string.bot_tab_chat')) : '',
                    onAction: () => this.openAsk(ask) })
                }, (ask: BotChatAsk) => JSON.stringify([ask.key, ask.chat.id, ask.chat.liveSessionId, ask.title, ask.question, this.chatConfirmed]))
                ForEach(sliceGroupOverflow(this.groupedItems().needsYou, this.expandedOverflow.includes('needsYou')).visible,
                  (item: BotItem) => {
                    this.needsYouCard(item)
                  }, (item: BotItem) => 'ny:' + JSON.stringify([item.uid, item.lastEventId, item.othersLastEventId, this.seen, this.itemUnread(item)]))
                if (sliceGroupOverflow(this.groupedItems().needsYou, this.expandedOverflow.includes('needsYou')).hiddenCount > 0) {
                  this.showMoreButton('needsYou', sliceGroupOverflow(this.groupedItems().needsYou, this.expandedOverflow.includes('needsYou')).hiddenCount)
                }
              }
            }
            this.activeGroup('working', localized($r('app.string.bot_items_group_active')), this.activeOpen,
              () => this.activeOpen = !this.activeOpen, true)
            this.activeGroup('waiting', localized($r('app.string.bot_turn_waiting')), this.waitingOpen,
              () => this.waitingOpen = !this.waitingOpen, !this.activeItems('working').length)
            this.activeGroup('planned', localized($r('app.string.bot_turn_planned')), this.plannedOpen,
              () => this.plannedOpen = !this.plannedOpen,
              !this.activeItems('working').length && !this.activeItems('waiting').length)
            if (this.groupedItems().closed.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_closed')),
                this.groupedItems().closed.length, this.closedOpen,
                () => this.closedOpen = !this.closedOpen,
                !this.selectMode && !this.groupedItems().needsYou.length && !this.visibleAsks().length && !this.groupedItems().active.length,
                this.closedSummary().closed.toString() + ' · 新增 ' + this.closedSummary().added.toString() + ' 项', 'closed')
              if (this.closedOpen) {
                GroupedCard() {
                  ForEach(sliceGroupOverflow(this.groupedItems().closed, this.expandedOverflow.includes('closed')).visible.map(item => item.uid),
                    (uid: string, index: number) => {
                      if (index > 0) {
                        Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle')).margin({ left: 38, right: 14 })
                      }
                      BotCompactItemRow({
                        item: this.groupedItems().closed.find(entry => entry.uid === uid)!,
                        unread: this.itemUnread(this.groupedItems().closed.find(entry => entry.uid === uid)!),
                        selectMode: this.selectMode,
                        selected: this.selected.includes(uid),
                        selectionEnabled: !this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(uid)),
                        paused: !this.active,
                        timeLabel: this.snoozeLabel(this.groupedItems().closed.find(entry => entry.uid === uid)!.snoozedUntil) ||
                          this.itemRelativeTime(this.groupedItems().closed.find(entry => entry.uid === uid)!),
                        onToggleSelect: (checked: boolean) => {
                          this.selected = checked ? this.selected.concat(uid) : this.selected.filter(id => id !== uid);
                        },
                        onOpen: () => this.select(uid)
                      })
                    }, (uid: string) => 'cl:' + uid)
                  if (sliceGroupOverflow(this.groupedItems().closed, this.expandedOverflow.includes('closed')).hiddenCount > 0) {
                    Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle')).margin({ left: 14, right: 14 })
                    this.showMoreButton('closed', sliceGroupOverflow(this.groupedItems().closed, this.expandedOverflow.includes('closed')).hiddenCount)
                  }
                }
              }
            }
            if (this.closedCursor) {
              Button($r('app.string.bot_more_closed'), { type: ButtonType.Normal })
                .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
                .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
                .enabled(!this.listStale && !this.loading && !this.busy && this.online()).onClick(() => this.refresh(true))
            }
            this.itemAutomationsSection()
          }
          if (this.listTailGesture() > 0) {
            Row().width('100%').height(this.listTailGesture())
          }
        }.width('100%').constraintSize({ maxWidth: 780 }).padding(16)
          .alignItems(HorizontalAlign.Start)
          .onSizeChange((_, size) => this.contentHeight = Number(size.height))
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
        .onSizeChange((_, size) => this.viewportHeight = Number(size.height))
        .onDidScroll(() => this.trackPosition())
      ForEach(this.detailItems(), (item: BotItem) => {
        Column() {
          this.detailComposer(item)
        }.width('100%').constraintSize({ maxWidth: 780 }).padding({ left: 16, right: 16,
          bottom: withGestureBottom(8, this.gestureBottom, this.keyboardVisible) })
      }, (item: BotItem) => JSON.stringify([this.hostId, item.owner.botId, item.uid, !!item.question, !!item.waitingAsk]))
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.previewOpen, this.attachmentPreview(), {
        title: { title: this.previewTitle() }, height: SheetSize.LARGE, showClose: true,
        backgroundColor: $r('app.color.orca_sheet_surface'),
        onDisappear: () => {
          this.previewRequest++;
          this.previewMedia = undefined;
          this.previewText = '';
          this.previewOpen = false;
          this.confirmVisibleItemRead();
        }
      })
  }
}

// Keep a stable item uid key so unread-only changes update the dot and bold weight in-place without rebuilding WorkingSpinnerRing.
@Component
struct BotCompactItemRow {
  @Require @Prop item: BotItem;
  @Prop unread: boolean = false;
  @Prop selectMode: boolean = false;
  @Prop selected: boolean = false;
  @Prop selectionEnabled: boolean = true;
  @Prop paused: boolean = false;
  @Prop timeLabel: string = '';
  onToggleSelect: (checked: boolean) => void = () => {};
  onOpen: () => void = () => {};

  private titleText(): string {
    return (Number.isSafeInteger(this.item.number) && this.item.number > 0 ?
      '#' + this.item.number.toString() + ' ' : '') + this.item.title;
  }

  build() {
    Row({ space: 8 }) {
      if (this.selectMode) {
        Checkbox().select(this.selected)
          .accessibilityText(localizedArgs($r('app.string.bot_select_item'), this.item.title))
          .enabled(this.selectionEnabled)
          .onChange(checked => this.onToggleSelect(checked))
      }
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          if (this.item.status === 'done') {
            UiIcon({ glyph: $r('app.media.ui_check_circle'), iconSize: 16, tint: $r('app.color.orca_status_done') })
          } else if (this.item.status === 'working') {
            WorkingSpinnerRing({ ringSize: 14, paused: this.paused })
          } else if (this.item.status === 'waiting' || this.item.status === 'needs_you') {
            SemanticStatusDot({ status: 'question', dotSize: 10 })
          } else {
            SemanticStatusDot({ status: 'idle', dotSize: 10 })
          }
          Text(this.titleText())
            .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
            .fontWeight(this.unread ? FontWeight.Bold : FontWeight.Regular)
            .fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.unread || this.timeLabel) {
            Row({ space: 5 }) {
              if (this.unread) {
                UnreadItemDot({ dotSize: 6 })
              }
              if (this.timeLabel) {
                Text(this.timeLabel)
                  .fontSize(META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
                  .fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
              }
            }.alignItems(VerticalAlign.Center).flexShrink(0)
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      }.layoutWeight(1).constraintSize({ minHeight: 48 }).padding({ left: this.selectMode ? 2 : 14, right: 14, top: 8, bottom: 8 })
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(this.titleText() + (this.unread ? ' · ' + localized($r('app.string.read_state_unread')) : ''))
        .onClick(() => this.onOpen())
    }.width('100%').padding({ left: this.selectMode ? 8 : 0 })
  }
}

// Array observation alone does not track a nested state's closure from another view.
@Component
struct BotListAsk {
  @ObjectLink answers: BotAskState;
  @Prop hostId: string = '';
  @Prop botId: string = '';
  @Prop available: boolean = false;
  @Prop caps: string[] = [];
  @Require isCurrent: (card: BotAskCard) => boolean = () => false;
  @Require onSubmit: (card: BotAskCard) => void = () => {};
  @BuilderParam attachments: (card: BotAskCard) => void;

  build() {
    ForEach(askCards(this.answers, this.hostId, this.botId, this.answers.uid), (card: BotAskCard) => {
      this.attachments(card)
      // ArkUI can only update live props on a direct child of the view that issues the update.
      BotItemDecisionCard({
        ask: card.ask, hostId: this.hostId, caps: this.caps, answers: card.answers, available: this.available,
        isCurrent: () => this.isCurrent(card),
        onSubmit: () => this.onSubmit(card)
      })
    }, (card: BotAskCard) => card.key)
  }
}
