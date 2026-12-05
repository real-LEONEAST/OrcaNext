import { IconButton, IconListRow } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import { BotGroup, BotGroupsRpc, GroupMember, GroupMessage, GroupPost, GroupRemoteMember, GroupRemoteReply,
  GroupReply, GroupThread } from '../rpc/BotGroupsRpc';
import { DesktopBot } from '../rpc/RuntimeRpc';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { Notice, PageTitle, actionFocus } from './Chrome';
import { friendlyError } from './models/Presentation';

@Component
export struct BotGroupsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private editProblem: string = '';
  @State private groups: BotGroup[] = [];
  @State private bots: DesktopBot[] = [];
  @State private group?: BotGroup = undefined;
  @State private messages: GroupMessage[] = [];
  @State private hasEarlier: boolean = false;
  @State private thread: string = '';
  @State private draft: string = '';
  @State private edit: boolean = false;
  @State private editName: string = '';
  @State private members: string[] = [];
  private readonly drafts = new Map<string, string>();
  private readonly posts = new Map<string, GroupPost>();
  private editing?: BotGroup;
  private stopWatching?: () => void;
  private alive = false;
  private epoch = 0;
  private request = 0;
  private timer = -1;

  aboutToAppear(): void {
    this.alive = true;
    this.stopWatching = this.service!.observeHosts(() => {
      const snapshot = this.service!.getHostSnapshot(this.hostId);
      this.online = snapshot?.state === ConnectionState.Connected;
      if (!this.online) {
        this.epoch = 0;
        this.request++;
        this.loading = false;
      } else if (snapshot && snapshot.connectionEpoch !== this.epoch) {
        this.epoch = snapshot.connectionEpoch;
        this.load();
        this.loadBots();
      }
    });
    this.timer = setInterval(() => {
      if (this.group && !this.edit && !this.busy) {
        this.load(false, true);
      }
    }, 4500);
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.request++;
    clearInterval(this.timer);
    this.stopWatching?.();
  }

  private rpc(): BotGroupsRpc {
    return this.service!.rpcFor(this.hostId).groups;
  }

  private async loadBots(): Promise<void> {
    const epoch = this.epoch;
    try {
      const reply = await this.service!.rpcFor(this.hostId).listBots();
      if (this.alive && epoch === this.epoch) {
        this.bots = reply.bots ?? [];
      }
    } catch (_) {
      if (this.alive && epoch === this.epoch) {
        this.editProblem = '无法读取 Bot 名单。';
      }
    }
  }

  private roomKey(): string {
    return JSON.stringify([this.group?.id ?? '', this.thread]);
  }

  private pick(group?: BotGroup, thread: string = ''): void {
    this.drafts.set(this.roomKey(), this.draft);
    this.group = group;
    this.thread = thread;
    this.messages = [];
    this.hasEarlier = false;
    this.draft = this.drafts.get(this.roomKey()) ?? '';
    this.loading = false;
    this.problem = '';
    this.load();
  }

  private async load(older: boolean = false, quiet: boolean = false): Promise<void> {
    if (!this.online || this.loading) {
      return;
    }
    const request = ++this.request;
    const group = this.group?.id;
    const thread = this.thread || undefined;
    this.loading = true;
    if (!quiet) {
      this.problem = '';
    }
    try {
      if (!group) {
        const listed = await this.rpc().list();
        if (this.alive && request === this.request) {
          this.groups = listed;
        }
      } else {
        const before = older ? this.messages[0]?.sequence : undefined;
        const page = await this.rpc().read(group, thread, before);
        if (!this.alive || request !== this.request) {
          return;
        }
        this.group = page.group;
        const byId = new Map(this.messages.map((message: GroupMessage): [string, GroupMessage] => [message.id, message]));
        page.messages.forEach(message => byId.set(message.id, message));
        this.messages = Array.from(byId.values()).sort((left, right) => left.sequence - right.sequence);
        if (older || !before && byId.size <= page.messages.length) {
          this.hasEarlier = page.hasEarlier;
        }
        const pending = this.posts.get(this.roomKey());
        if (pending && byId.has(pending.messageId)) {
          this.posts.delete(this.roomKey());
          if (this.draft.trim() === pending.text) {
            this.draft = '';
          }
          this.problem = '';
        }
      }
    } catch (error) {
      if (this.alive && request === this.request && !quiet) {
        this.problem = friendlyError(error as Error, '无法读取群聊。请检查电脑连接或更新 Orca。');
      }
    } finally {
      if (this.alive && request === this.request) {
        this.loading = false;
      }
    }
  }

  private beginEdit(group?: BotGroup): void {
    this.editing = group;
    this.editName = group?.name ?? '';
    this.members = group?.members.map(member => member.botId) ?? [];
    this.editProblem = '';
    this.edit = true;
    this.loadBots();
  }

  private changeMember(id: string): void {
    if (this.members.includes(id)) {
      this.members = this.members.filter(member => member !== id);
    } else if (this.members.length < 32) {
      this.members = [...this.members, id];
    }
  }

  private async save(): Promise<void> {
    if (!this.online || this.busy || !this.editName.trim() || !this.members.length) {
      return;
    }
    this.busy = true;
    this.editProblem = '';
    try {
      const group = await this.rpc().save(this.editName.trim(), this.members, this.editing);
      if (this.alive) {
        this.edit = false;
        this.pick(group, this.editing ? this.thread : '');
      }
    } catch (error) {
      if (this.alive) {
        this.editProblem = friendlyError(error as Error, '无法保存群聊。请关闭编辑后刷新群聊再试。');
      }
    } finally {
      this.busy = false;
    }
  }

  private async send(): Promise<void> {
    const group = this.group;
    const text = this.draft.trim();
    if (!group || !this.online || this.busy || !text) {
      return;
    }
    const room = this.roomKey();
    const held = this.posts.get(room);
    if (held && held.text !== text) {
      this.problem = '上一条发送结果待核对。请刷新，或恢复原文后用原请求重试。';
      return;
    }
    const post = held ?? this.rpc().preparePost(group, this.thread || undefined, text);
    this.posts.set(room, post);
    await this.perform('发送结果待核对。刷新群聊后可用原请求重试。', async () => {
      try {
        await this.rpc().send(post);
      } catch (error) {
        if (error instanceof RpcError &&
          ['invalid_argument', 'not_found', 'permission_denied', 'invalid_request', 'conflict'].includes(error.code)) {
          this.posts.delete(room);
        }
        throw error as Error;
      }
      this.posts.delete(room);
      if (this.alive && this.roomKey() === room && this.draft.trim() === text) {
        this.draft = '';
      }
    });
  }

  private async perform(fallback: string, action: () => Promise<void>): Promise<void> {
    if (!this.online || this.busy) {
      return;
    }
    this.busy = true;
    this.request++;
    this.loading = false;
    this.problem = '';
    try {
      await action();
    } catch (error) {
      if (this.alive) {
        this.problem = friendlyError(error as Error, fallback);
      }
    } finally {
      this.busy = false;
      if (this.alive) {
        this.load(false, true);
      }
    }
  }

  private newThread(): void {
    const groupId = this.group?.id ?? '';
    if (groupId) {
      this.perform('无法新建话题。', async () => {
        const created = await this.rpc().newThread(groupId);
        if (this.alive) {
          this.pick(created.group, created.threadId);
        }
      });
    }
  }

  private stop(): void {
    const groupId = this.group?.id ?? '';
    if (groupId) {
      this.perform('部分 Bot 可能仍在运行。', async () => this.rpc().stop(groupId, this.thread || undefined));
    }
  }

  private remove(): void {
    const group = this.group;
    if (group && this.online && !this.busy) {
      this.getUIContext().showAlertDialog({
        title: '删除群聊？', message: group.name,
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '删除', fontColor: $r('app.color.orca_danger'), action: () => {
          this.perform('无法删除这个群聊。', async () => {
            await this.rpc().remove(group.id);
            if (this.alive) {
              this.pick();
            }
          });
        } }
      });
    }
  }

  private botName(id: string): string {
    return this.bots.find(bot => bot.id === id)?.name ?? id;
  }

  private back(): void {
    if (this.group && !this.busy) {
      this.pick();
    } else if (!this.busy) {
      this.onBack();
    }
  }

  @Builder
  editSheet() {
    Column({ space: 10 }) {
      TextInput({ text: this.editName, placeholder: '群聊名称' }).maxLength(80).onChange(text => this.editName = text)
      Button('保存群聊').width('100%').enabled(this.online && !this.busy && !!this.editName.trim() && this.members.length > 0)
        .onClick(() => this.save()).focusBox(actionFocus(true))
      if (this.editProblem) {
        Text(this.editProblem).fontColor($r('app.color.orca_danger')).fontSize(13)
      }
      Scroll() {
        Column() {
          ForEach(this.bots, (bot: DesktopBot) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 10 }) {
                Text(bot.name).layoutWeight(1).fontColor($r('app.color.orca_ink'))
                if (this.members.includes(bot.id)) {
                  SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.orca_accent')])
                }
              }.width('100%')
            }.height(46).width('100%').padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent)
              .accessibilityText(bot.name + (this.members.includes(bot.id) ? '，已选中' : '，未选中'))
              .enabled(!this.busy).onClick(() => this.changeMember(bot.id)).focusBox(actionFocus())
          }, (bot: DesktopBot) => bot.id)
        }.width('100%')
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.width('100%').height('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  messageRow(message: GroupMessage) {
    Column({ space: 5 }) {
      Text(message.author.name || '我').fontWeight(FontWeight.Medium).fontSize(13)
        .fontColor($r('app.color.orca_muted'))
      if (message.text) {
        Text(message.text).fontSize(15).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
      }
      ForEach(message.turns ?? [], (reply: GroupReply) => {
        if (reply.reply || reply.error || reply.revoked) {
          Text(reply.botName + '  ' + (reply.reply || reply.error || '已停止')).fontSize(14)
            .fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
        }
      })
      ForEach(message.remoteAsks ?? [], (reply: GroupRemoteReply) => {
        Text(reply.name + '  ' + (reply.reply?.text || (reply.state === 'failed' ? '发送失败' : '等待回复')))
          .fontSize(14).fontColor($r('app.color.orca_ink'))
      })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12).borderRadius(9)
      .backgroundColor($r('app.color.orca_panel'))
  }

  @Builder
  groupChat() {
    Scroll() {
      Row({ space: 4 }) {
        Button('主话题').onClick(() => this.pick(this.group)).enabled(!this.busy)
        ForEach(this.group?.threads ?? [], (topic: GroupThread) => {
          Button(topic.title || '新话题').onClick(() => this.pick(this.group, topic.id)).enabled(!this.busy)
        }, (topic: GroupThread) => topic.id + ':' + (topic.title ?? ''))
      }.padding({ left: 10, right: 10 })
    }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
    Text((this.group?.members ?? []).map((member: GroupMember) => this.botName(member.botId))
      .concat((this.group?.remoteMembers ?? []).map((member: GroupRemoteMember) => member.name)).join(' · '))
      .maxLines(2).fontSize(13).fontColor($r('app.color.orca_muted')).padding(10)
    Scroll() {
      Column({ space: 8 }) {
        if (this.hasEarlier) {
          Button('更早消息').enabled(!this.loading && this.online).onClick(() => this.load(true))
        }
        ForEach(this.messages, (message: GroupMessage) => {
          this.messageRow(message)
        }, (message: GroupMessage) => message.id + ':' + JSON.stringify(message.turns) + ':' +
          JSON.stringify(message.remoteAsks))
      }.width('100%').padding(10)
    }.width('100%').layoutWeight(1).align(Alignment.Top)
    Row({ space: 6 }) {
      TextArea({ text: this.draft, placeholder: '输入群消息' }).maxLength(100000)
        .constraintSize({ minHeight: 46, maxHeight: 100 }).layoutWeight(1).enabled(!this.busy)
        .onChange(text => this.draft = text)
      IconButton({ glyph: $r('app.media.ui_arrow_up'), label: '发送', solid: true,
        available: this.online && !this.busy && !!this.draft.trim(), action: () => this.send() })
    }.width('100%').padding(10)
  }

  build() {
    Column() {
      PageTitle({ title: this.group?.name ?? 'Bot 群聊', onBack: () => this.back() })
      Row({ space: 4 }) {
        Blank()
        IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: '刷新', available: this.online && !this.busy,
          action: () => this.load() })
        if (this.group) {
          IconButton({ glyph: $r('app.media.ui_users_round'), label: '成员', available: this.online && !this.busy,
            action: () => this.beginEdit(this.group) })
          IconButton({ glyph: $r('app.media.ui_message_square_plus'), label: '新话题',
            available: this.online && !this.busy, action: () => this.newThread() })
          IconButton({ glyph: $r('app.media.ui_square'), label: '停止', available: this.online && !this.busy,
            action: () => this.stop() })
          IconButton({ glyph: $r('app.media.ui_trash_2'), label: '删除', danger: true, available: this.online && !this.busy,
            action: () => this.remove() })
        } else {
          IconButton({ glyph: $r('app.media.ui_plus'), label: '新建群聊', solid: true, available: this.online && !this.busy,
            action: () => this.beginEdit() })
        }
      }.width('100%').padding({ left: 10, right: 10, bottom: 7 })
      if (!this.online || this.problem) {
        Notice({ title: this.online ? this.problem : '等待连接电脑' })
      }
      if (this.group) {
        this.groupChat()
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.groups, (group: BotGroup) => {
              IconListRow({ glyph: $r('app.media.ui_users_round'), label: group.name, available: this.online,
                action: () => this.pick(group) }).borderRadius(11).backgroundColor($r('app.color.orca_panel'))
            }, (group: BotGroup) => group.id + ':' + group.revision)
            if (!this.groups.length) {
              Notice({ title: this.loading ? '正在读取群聊' : '还没有群聊' })
            }
          }.width('100%').padding(12)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.edit, this.editSheet(), { title: { title: '群聊设置' }, height: SheetSize.MEDIUM,
        onWillDismiss: (action: DismissSheetAction) => { if (!this.busy) { action.dismiss(); } } })
  }
}
