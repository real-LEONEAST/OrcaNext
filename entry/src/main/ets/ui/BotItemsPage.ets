import { IconButton, IconListRow } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import {
  BOTS_ITEMS, BotItem, BotItemComment, BotItemEvent, BotItemPage, BotItemSnoozeTarget, BotItemStatusWrite,
  botItemStatusLabel, ITEM_CANCEL_NO_REASON, ITEM_COMMENT_ID, ITEM_PLAIN_COMMENT, ITEM_QUESTION_ID,
  ITEM_WAITING, itemEventNumber
} from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { Notice } from './Chrome';
import { DetailHeader } from './DetailHeader';
import { localized, localizedArgs } from './models/Localized';
import { friendlyError, sendError } from './models/Presentation';

@Component
export struct BotItemsPage {
  @Require service?: OrcaClientService = undefined;
  @Require bot?: DesktopBot = undefined;
  @Prop hostId: string = '';
  @Prop initialItemNumber: number = 0;
  onBack: () => void = () => {};
  onChat: (chat: BotConversation) => void = () => {};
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
  private stopObserving?: () => void;
  private epoch = 0;
  private token = 0;
  private visible = false;
  private pendingInitialItem = false;

  aboutToAppear(): void {
    this.visible = true;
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
            .fontSize(12).fontColor($r('app.color.orca_muted'))
          Text(event.data.text || event.data.note || event.data.reason || event.data.title ||
            (event.data.to ? botItemStatusLabel(event.data.to) : event.kind))
            .fontColor($r('app.color.orca_ink'))
        }.width('100%').alignItems(HorizontalAlign.Start).padding(8)
          .backgroundColor($r('app.color.orca_panel')).borderRadius(8)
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
      DetailHeader({ title: this.uid ? localized($r('app.string.bot_task_details')) : localized($r('app.string.bot_items')), state: this.state, status: this.bot?.name ?? '',
        onBack: () => this.uid && !this.pending ? this.select('') : this.onBack(), readOnly: !this.online() })
      if (!this.online()) {
        Notice({ title: localized($r('app.string.bot_wait_connection')) })
      }
      if (this.problem) {
        Notice({ title: this.problem, action: this.online() && !this.busy ? localized($r('app.string.action_refresh')) : '', onAction: () => this.refresh() })
      }
      Scroll() {
        Column({ space: 10 }) {
          if (this.loading) {
            Text($r('app.string.bot_reading_items')).fontColor($r('app.color.orca_muted'))
          }
          if (this.uid) {
            this.itemDetail()
          } else {
            if (this.items.length) {
              Row({ space: 8 }) {
                Blank()
                IconButton({ glyph: $r('app.media.ui_check'), label: localized($r('app.string.bot_mark_read')), available: this.online() &&
                  !this.busy && !this.loading, action: () => this.markRead() })
                IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.action_refresh')), available: this.online() &&
                  !this.busy && !this.loading, action: () => this.refresh() })
              }
              if (this.selected.length) {
                this.statusControls()
              }
            } else if (!this.loading && !this.problem && this.online()) {
              Notice({ title: localized($r('app.string.bot_no_items')), action: localized($r('app.string.action_refresh')), onAction: () => this.refresh() })
            }
            ForEach(this.items, (item: BotItem) => {
              Row({ space: 6 }) {
                Checkbox().select(this.selected.includes(item.uid)).accessibilityText(localizedArgs($r('app.string.bot_select_item'), item.title))
                  .enabled(!this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(item.uid)))
                  .onChange(checked => {
                    this.selected = checked ? this.selected.concat(item.uid) : this.selected.filter(uid => uid !== item.uid);
                  })
                IconListRow({
                  glyph: item.status === 'done' ? $r('app.media.ui_check') : $r('app.media.ui_clipboard_list'),
                  label: (itemEventNumber(item.lastEventId) > this.seen ? localized($r('app.string.bot_unread_prefix')) : '') + item.title,
                  detail: botItemStatusLabel(item.status), action: () => this.select(item.uid)
                }).layoutWeight(1)
              }.width('100%').padding({ left: 8 }).borderRadius(10).backgroundColor($r('app.color.orca_panel'))
            }, (item: BotItem) => item.uid + '/' + item.lastEventId)
            if (this.closedCursor) {
              Button(localized($r('app.string.bot_more_closed'))).enabled(!this.loading && !this.busy && this.online()).onClick(() => this.refresh(true))
            }
          }
        }.width('100%').constraintSize({ maxWidth: 780 }).padding(16).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
  }
}
