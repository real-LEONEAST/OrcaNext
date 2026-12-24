import { IconButton, IconListRow } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import {
  BOTS_ITEMS, BotItem, BotItemComment, BotItemEvent, BotItemGroups, BotItemPage, BotItemSnoozeTarget, BotItemStatusWrite,
  botItemStatusLabel, groupBotItems, ITEM_CANCEL_NO_REASON, ITEM_COMMENT_ID, ITEM_PLAIN_COMMENT, ITEM_QUESTION_ID,
  ITEM_WAITING, itemEventNumber
} from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, Notice, actionFocus } from './Chrome';
import { DetailHeader } from './DetailHeader';
import { localized, localizedArgs } from './models/Localized';
import { friendlyError, sendError } from './models/Presentation';
import { CHIP_RADIUS } from './theme/Theme';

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
  @State private needsYouOpen: boolean = true;
  @State private activeOpen: boolean = true;
  @State private closedOpen: boolean = false;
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
    return groupBotItems(this.items);
  }

  private snoozeLabel(until?: number | null): string {
    if (!until || until <= Date.now()) {
      return '';
    }
    const date = new Date(until);
    const clock = date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
    return localizedArgs($r('app.string.bot_items_snoozed_until'), clock);
  }

  @Builder
  groupHeader(title: string, count: number, expanded: boolean, warning: boolean, onToggle: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        if (warning) {
          Stack({ alignContent: Alignment.Center }) {
            Text('?').fontSize(11).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_warning'))
          }.width(18).height(18).borderRadius(9)
            .border({ width: 1.2, color: $r('app.color.orca_warning') })
        }
        Text(title).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor(warning ? $r('app.color.orca_warning') : $r('app.color.orca_muted'))
        Text(count.toString()).fontSize(11).fontWeight(FontWeight.Medium)
          .fontColor(warning ? $r('app.color.orca_warning') : $r('app.color.orca_muted'))
          .padding({ left: 6, right: 6, top: 1, bottom: 1 }).borderRadius(8)
          .backgroundColor($r('app.color.orca_raised'))
        Blank()
        DisclosureArrow({ expanded })
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').height(38).padding({ left: 4, right: 4 }).backgroundColor(Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(title + ' ' + count.toString())
      .onClick(onToggle)
  }

  @Builder
  itemRow(item: BotItem, highlightQuestion: boolean) {
    Row({ space: 6 }) {
      Checkbox().select(this.selected.includes(item.uid)).accessibilityText(localizedArgs($r('app.string.bot_select_item'), item.title))
        .enabled(!this.busy && !this.loading && (this.selected.length < 200 || this.selected.includes(item.uid)))
        .onChange(checked => {
          this.selected = checked ? this.selected.concat(item.uid) : this.selected.filter(uid => uid !== item.uid);
        })
      if (highlightQuestion) {
        Button({ type: ButtonType.Normal }) {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Stack({ alignContent: Alignment.Center }) {
                Text('?').fontSize(12).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_warning'))
              }.width(22).height(22).borderRadius(11)
                .border({ width: 1.4, color: $r('app.color.orca_warning') }).flexShrink(0)
              Text((itemEventNumber(item.lastEventId) > this.seen ? localized($r('app.string.bot_unread_prefix')) : '') +
                (Number.isSafeInteger(item.number) && item.number > 0 ? '#' + item.number.toString() + ' ' : '') + item.title)
                .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              Text(botItemStatusLabel(item.status)).fontSize(11).fontColor($r('app.color.orca_warning')).flexShrink(0)
            }.width('100%').alignItems(VerticalAlign.Center)
            if (item.question?.text) {
              Text(item.question.text).fontSize(13).lineHeight('19fp').fontColor($r('app.color.orca_muted'))
                .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
            if (this.snoozeLabel(item.snoozedUntil)) {
              Text(this.snoozeLabel(item.snoozedUntil)).fontSize(11).fontColor($r('app.color.orca_muted')).width('100%')
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).padding({ left: 6, right: 12, top: 10, bottom: 10 })
          .borderRadius(CHIP_RADIUS).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .accessibilityText([item.title, item.question?.text ?? ''].filter(part => part).join('，'))
          .onClick(() => this.select(item.uid))
      } else {
        IconListRow({
          glyph: item.status === 'done' ? $r('app.media.ui_check') : $r('app.media.ui_clipboard_list'),
          label: (itemEventNumber(item.lastEventId) > this.seen ? localized($r('app.string.bot_unread_prefix')) : '') +
            (Number.isSafeInteger(item.number) && item.number > 0 ? '#' + item.number.toString() + ' ' : '') + item.title,
          detail: this.snoozeLabel(item.snoozedUntil) || botItemStatusLabel(item.status),
          action: () => this.select(item.uid)
        }).layoutWeight(1)
      }
    }.width('100%').padding({ left: 8 }).borderRadius(12)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: highlightQuestion ? 0.8 : 0.5,
        color: highlightQuestion ? $r('app.color.orca_warning') : $r('app.color.orca_outline') })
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
            if (this.groupedItems().needsYou.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_needs_you')),
                this.groupedItems().needsYou.length, this.needsYouOpen, true,
                () => this.needsYouOpen = !this.needsYouOpen)
              if (this.needsYouOpen) {
                ForEach(this.groupedItems().needsYou, (item: BotItem) => {
                  this.itemRow(item, true)
                }, (item: BotItem) => 'ny:' + item.uid + '/' + item.lastEventId)
              }
            }
            if (this.groupedItems().active.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_active')),
                this.groupedItems().active.length, this.activeOpen, false,
                () => this.activeOpen = !this.activeOpen)
              if (this.activeOpen) {
                ForEach(this.groupedItems().active, (item: BotItem) => {
                  this.itemRow(item, false)
                }, (item: BotItem) => 'ac:' + item.uid + '/' + item.lastEventId)
              }
            }
            if (this.groupedItems().closed.length) {
              this.groupHeader(localized($r('app.string.bot_items_group_closed')),
                this.groupedItems().closed.length, this.closedOpen, false,
                () => this.closedOpen = !this.closedOpen)
              if (this.closedOpen) {
                ForEach(this.groupedItems().closed, (item: BotItem) => {
                  this.itemRow(item, false)
                }, (item: BotItem) => 'cl:' + item.uid + '/' + item.lastEventId)
              }
            }
            if (this.closedCursor) {
              Button(localized($r('app.string.bot_more_closed'))).enabled(!this.loading && !this.busy && this.online()).onClick(() => this.refresh(true))
            }
          }
        }.width('100%').constraintSize({ maxWidth: 780 }).padding(16).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
  }
}
