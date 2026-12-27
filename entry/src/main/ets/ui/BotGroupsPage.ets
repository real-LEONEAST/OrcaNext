import { common } from '@kit.AbilityKit';
import { IconButton, IconListRow } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import { QuestionAnswer } from '../rpc/AgentControl';
import { BotGroup, BotGroupsRpc, GroupImage, GroupMessage, GroupPage, GroupPost, GroupRemoteMember,
  GroupRemoteReply, GroupReply, GroupThread } from '../rpc/BotGroupsRpc';
import { ChatItem, DesktopBot, RuntimeRpc, UploadedChatAttachment } from '../rpc/RuntimeRpc';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { homePinKey, HomePinState } from '../storage/HomeBotPins';
import { pickChatAttachments, uploadPickedChatAttachment } from './ChatAttachmentPicker';
import { ChatPromptCard } from './ChatPromptCard';
import { Notice, PageTitle, actionFocus } from './Chrome';
import { RADIUS } from './theme/Theme';
import { homePinMenu, watchHomePins } from './HomeBotList';
import { InitialGroup } from './models/HomeBotList';
import { localized, localizedArgs } from './models/Localized';
import { ChatDraftAttachment } from './models/AttachmentTransfer';
import { BotGroupPrompts, GroupPrompt } from './models/BotGroupPrompts';
import { botMentionRank, chatMentionAt, editBotMentions } from './models/ChatMentions';
import { GroupContact, groupAcceptsAttachments, groupContacts, groupPostRefused, groupPostText, groupRemoteReplyText,
  groupTranscriptText, MAX_GROUP_DRAFT_ATTACHMENTS, uploadGroupAttachments } from './models/BotGroupRoom';
import { friendlyError } from './models/Presentation';

interface GroupDraft {
  text: string;
  attachments: ChatDraftAttachment[];
  contact?: GroupContact;
  post?: GroupPost;
}

@Component
export struct BotGroupsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop initialGroupId: string = '';
  restoredGroup?: GroupPage;
  onSelection: (id: string) => void = () => {};
  @State private pins: HomePinState = { keys: [], folded: [] };
  private initialGroup = new InitialGroup();
  private stopPins?: () => void;
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private editProblem: string = '';
  @State private hostName: string = '';
  @State private capabilities: string[] = [];
  @State private groups: BotGroup[] = [];
  @State private bots: DesktopBot[] = [];
  @State private botsReady: boolean = false;
  @State private group?: BotGroup = undefined;
  @State private roomReady: boolean = false;
  @State private messages: GroupMessage[] = [];
  @State private hasEarlier: boolean = false;
  @State private thread: string = '';
  @State private draft: string = '';
  @State private attachments: ChatDraftAttachment[] = [];
  @State private contact?: GroupContact = undefined;
  @State private mentionCaret: number = -1;
  private readonly groupInput = new TextAreaController();
  @State private held?: GroupPost = undefined;
  @State private picking: boolean = false;
  @State private sheetOpen: boolean = false;
  @State private sheet: string = '';
  @State private editName: string = '';
  @State private members: string[] = [];
  @State private prompts: GroupPrompt[] = [];
  @State private promptKey: string = '';
  @State private imageTitle: string = '';
  @State private imageSource: string = '';
  @State private imageProblem: string = '';
  private readonly drafts = new Map<string, GroupDraft>();
  private promptFeed?: BotGroupPrompts;
  private editing?: BotGroup;
  private stopWatching?: () => void;
  private alive = false;
  private epoch = 0;
  private connection = 0;
  private roomGeneration = 0;
  private preview = 0;
  private request = 0;
  private timer = -1;

  aboutToAppear(): void {
    this.alive = true;
    const page = this.restoredGroup;
    if (page && this.initialGroup.take([page.group], this.initialGroupId)) {
      this.group = page.group;
      this.messages = page.messages;
      this.hasEarlier = page.hasEarlier;
      this.onSelection(page.group.id);
    }
    this.stopPins = watchHomePins(this.getUIContext(), state => this.pins = state);
    this.stopWatching = this.service!.observeHosts(() => this.syncHost());
    this.timer = setInterval(() => {
      if (this.group && !(this.sheetOpen && this.sheet === 'edit') && !this.busy) {
        this.load(false, true);
      }
    }, 4500);
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.stopPins?.();
    this.epoch = 0;
    this.request++;
    clearInterval(this.timer);
    this.stopWatching?.();
    this.closePrompts();
  }

  private hostChanged(): void {
    this.initialGroup = new InitialGroup();
    this.epoch = 0;
    this.groups = [];
    this.bots = [];
    this.group = undefined;
    this.onSelection('');
    this.messages = [];
    this.thread = '';
    this.hasEarlier = false;
    this.problem = '';
    this.editing = undefined;
    this.sheetOpen = false;
    this.clearDraft();
    this.syncHost();
  }

  private syncHost(): void {
    if (!this.alive) {
      return;
    }
    const snapshot = this.service!.getHostSnapshot(this.hostId);
    this.hostName = snapshot?.profile.name ?? localized($r('app.string.bg_host_default'));
    this.online = snapshot?.state === ConnectionState.Connected;
    const epoch = this.online ? snapshot?.connectionEpoch ?? 0 : 0;
    if (!this.online || epoch !== this.epoch) {
      this.epoch = epoch;
      this.connection++;
      this.request++;
      this.loading = false;
      this.roomReady = false;
      this.botsReady = false;
      this.capabilities = [];
      this.closePrompts();
      if (this.online) {
        this.load();
        this.loadBots();
        this.loadCapabilities();
      }
    }
  }

  private rpc(): BotGroupsRpc {
    return this.service!.rpcFor(this.hostId).groups;
  }

  private async loadBots(): Promise<void> {
    const connection = this.connection;
    try {
      const reply = await this.service!.rpcFor(this.hostId).listBots();
      if (this.alive && connection === this.connection) {
        this.bots = reply.bots ?? [];
        this.botsReady = true;
      }
    } catch (_) {
      if (this.alive && connection === this.connection) {
        this.editProblem = localized($r('app.string.bg_bots_read_failed'));
      }
    }
  }

  private async loadCapabilities(): Promise<void> {
    const connection = this.connection;
    try {
      const status = await this.service!.rpcFor(this.hostId).status();
      if (this.alive && connection === this.connection) {
        const capabilities = status.capabilities ?? [];
        if (capabilities.length !== this.capabilities.length ||
          capabilities.some(capability => !this.capabilities.includes(capability))) {
          this.closePrompts();
          this.capabilities = capabilities;
        }
        this.syncPrompts();
      }
    } catch (_) {
      // The host may still serve the original group methods.
    }
  }

  private refresh(): void {
    this.load();
    this.loadBots();
    this.loadCapabilities();
  }

  private syncPrompts(): void {
    if (!this.roomReady || !this.online || !this.group || !this.capabilities.includes('agent-session.structured.v1')) {
      return;
    }
    if (!this.promptFeed) {
      this.promptFeed = new BotGroupPrompts(this.service!.rpcFor(this.hostId), this.capabilities, this.roomScope(), prompts => {
        this.prompts = prompts;
        if (!prompts.some(prompt => prompt.key === this.promptKey)) {
          this.promptKey = prompts[0]?.key ?? '';
        }
      });
    }
    this.promptFeed.sync(this.group.members);
  }

  private closePrompts(): void {
    this.promptFeed?.close();
    this.promptFeed = undefined;
  }

  private roomKey(): string {
    return JSON.stringify([this.hostId, this.group?.id ?? '', this.thread]);
  }

  private roomScope(): string {
    return JSON.stringify([this.roomKey(), this.connection, this.roomGeneration]);
  }

  private pick(group?: BotGroup, thread: string = ''): void {
    this.drafts.set(this.roomKey(), { text: this.draft, attachments: this.attachments, contact: this.contact,
      post: this.held });
    this.request++;
    this.roomGeneration++;
    this.roomReady = false;
    this.closePrompts();
    this.sheetOpen = false;
    this.group = group;
    this.onSelection(group?.id ?? '');
    this.thread = thread;
    this.messages = [];
    this.hasEarlier = false;
    const draft = this.drafts.get(this.roomKey());
    this.draft = draft?.text ?? '';
    this.attachments = draft?.attachments ?? [];
    this.contact = draft?.contact;
    this.mentionCaret = -1;
    this.held = draft?.post;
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
          const initial = this.initialGroup.take(listed, this.initialGroupId);
          if (initial) {
            this.pick(initial);
          } else if (this.initialGroupId) {
            this.onSelection?.('');
          }
        }
      } else {
        const before = older ? this.messages[0]?.sequence : undefined;
        const page = await this.rpc().read(group, thread, before);
        if (!this.alive || request !== this.request) {
          return;
        }
        this.group = page.group;
        this.roomReady = true;
        this.syncPrompts();
        const byId = new Map(this.messages.map((message: GroupMessage): [string, GroupMessage] => [message.id, message]));
        page.messages.forEach(message => byId.set(message.id, message));
        this.messages = Array.from(byId.values()).sort((left, right) => left.sequence - right.sequence);
        if (older || !before && byId.size <= page.messages.length) {
          this.hasEarlier = page.hasEarlier;
        }
        if (this.held && byId.has(this.held.messageId)) {
          this.clearDraft();
          this.problem = '';
        }
      }
    } catch (error) {
      if (this.alive && request === this.request) {
        if (group && !older) {
          this.roomReady = false;
          this.closePrompts();
        }
        if (!quiet) {
          this.problem = friendlyError(error as Error, localized($r('app.string.bg_read_failed')));
        }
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
    this.showSheet('edit');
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
    const scope = this.roomScope();
    this.busy = true;
    this.editProblem = '';
    try {
      const group = await this.rpc().save(this.editName.trim(), this.members, this.editing);
      if (this.alive && scope === this.roomScope()) {
        this.pick(group, this.editing ? this.thread : '');
      }
    } catch (error) {
      if (this.alive && scope === this.roomScope()) {
        this.editProblem = friendlyError(error as Error, localized($r('app.string.bg_save_failed')));
      }
    } finally {
      this.busy = false;
    }
  }

  private roomCurrent(): () => boolean {
    const scope = this.roomScope();
    return (): boolean => this.alive && this.online && this.roomReady && this.roomScope() === scope;
  }

  private composerReady(): boolean {
    return this.online && this.roomReady && !this.busy && !this.picking && !this.held;
  }

  private canSend(): boolean {
    return this.online && this.roomReady && !this.busy && !this.picking &&
      (this.attachments.length === 0 || groupAcceptsAttachments(this.capabilities, this.group)) &&
      (!!this.held || !!this.draft.trim() || this.attachments.length > 0);
  }

  private clearDraft(): void {
    this.held = undefined;
    this.draft = '';
    this.contact = undefined;
    this.attachments = [];
  }

  private async pickAttachments(images: boolean): Promise<void> {
    if (!this.composerReady() || !groupAcceptsAttachments(this.capabilities, this.group) ||
      this.attachments.length >= MAX_GROUP_DRAFT_ATTACHMENTS) {
      return;
    }
    const current = this.roomCurrent();
    this.picking = true;
    this.sheetOpen = false;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const picked = await pickChatAttachments(context, images, MAX_GROUP_DRAFT_ATTACHMENTS - this.attachments.length);
      if (current()) {
        const added = picked.filter(item => !this.attachments.some(existing => existing.uri === item.uri));
        this.attachments = [...this.attachments, ...added].slice(0, MAX_GROUP_DRAFT_ATTACHMENTS);
      }
    } catch (_) {
      if (current()) {
        this.problem = localized($r('app.string.bg_attach_failed'));
      }
    } finally {
      this.picking = false;
    }
  }

  private async send(): Promise<void> {
    const group = this.group;
    if (!group || !this.canSend()) {
      return;
    }
    const current = this.roomCurrent();
    const hostId = this.hostId;
    const thread = this.thread || undefined;
    let fallback = localized($r('app.string.bg_prepare_failed'));
    await this.perform(() => fallback, async () => {
      const rpc = this.service!.rpcFor(hostId);
      if (!this.held) {
        try {
          if (this.contact) {
            const roster = await rpc.listBots();
            if (!current()) {
              return;
            }
            this.bots = roster.bots ?? [];
          }
          const text = groupPostText(group, this.bots, this.draft, this.contact);
          if (text.length > 100000) {
            fallback = localized($r('app.string.bg_too_long'));
            throw new RpcError('invalid_argument', 'Group message is too long');
          }
          const paths = await uploadGroupAttachments(rpc, group, this.capabilities, this.attachments, current,
            (target: RuntimeRpc, sessionId: string, item: ChatDraftAttachment,
              active: () => boolean): Promise<UploadedChatAttachment> =>
              uploadPickedChatAttachment(target, sessionId, item, active, () => {}));
          if (!current()) {
            return;
          }
          const post = rpc.groups.preparePost(group, thread, text, paths.images, paths.files);
          if (post.text.length > 100000) {
            fallback = localized($r('app.string.bg_attach_too_long'));
            throw new RpcError('invalid_argument', 'Group message is too long');
          }
          this.held = post;
        } catch (error) {
          if (error instanceof RpcError && error.code === 'group_contact_changed') {
            fallback = localized($r('app.string.bg_members_changed'));
          } else if (error instanceof RpcError && error.code === 'group_images_too_large') {
            fallback = localized($r('app.string.bg_images_too_large'));
          }
          throw error as Error;
        }
      }
      fallback = localized($r('app.string.bg_send_unconfirmed'));
      try {
        await rpc.groups.send(this.held!);
      } catch (error) {
        if (groupPostRefused(error as Error)) {
          this.held = undefined;
          fallback = localized($r('app.string.bg_send_rejected'));
        }
        throw error as Error;
      }
      if (current()) {
        this.clearDraft();
      }
    });
  }

  private async perform(fallback: string | (() => string), action: () => Promise<void>): Promise<void> {
    if (!this.online || this.busy) {
      return;
    }
    const scope = this.roomScope();
    this.busy = true;
    this.request++;
    this.loading = false;
    this.problem = '';
    try {
      await action();
    } catch (error) {
      if (this.alive && scope === this.roomScope()) {
        this.problem = friendlyError(error as Error, typeof fallback === 'string' ? fallback : fallback());
      }
    } finally {
      this.busy = false;
      if (this.alive) {
        this.load(false, true);
      }
    }
  }

  private showSheet(sheet: string): void {
    this.sheet = sheet;
    this.sheetOpen = true;
  }

  private async previewImage(image: GroupImage): Promise<void> {
    if (!this.online || !this.roomReady || !this.capabilities.includes('agent-session.attachments.phone.v1')) {
      return;
    }
    const current = this.roomCurrent();
    const preview = ++this.preview;
    this.imageTitle = image.name;
    this.imageSource = '';
    this.imageProblem = '';
    this.showSheet('image');
    try {
      const source = await this.rpc().readImage(image);
      if (current() && preview === this.preview && this.sheetOpen && this.sheet === 'image') {
        this.imageSource = source;
      }
    } catch (_) {
      if (preview === this.preview && this.sheetOpen && this.sheet === 'image') {
        this.imageProblem = localized($r('app.string.bg_image_preview_failed'));
      }
    }
  }

  private answer(prompt: GroupPrompt, option?: string, answers?: QuestionAnswer[]): void {
    const feed = this.promptFeed;
    if (this.roomReady && feed) {
      this.perform(localized($r('app.string.bg_answer_unconfirmed')),
        async () => feed.respond(prompt, option, answers));
    }
  }

  private newThread(): void {
    const groupId = this.group?.id ?? '';
    if (groupId) {
      const scope = this.roomScope();
      this.perform(localized($r('app.string.bg_new_topic_failed')), async () => {
        const created = await this.rpc().newThread(groupId);
        if (this.alive && scope === this.roomScope()) {
          this.pick(created.group, created.threadId);
        }
      });
    }
  }

  private stop(): void {
    const groupId = this.group?.id ?? '';
    if (groupId) {
      this.perform(localized($r('app.string.bg_stop_partial')), async () => this.rpc().stop(groupId, this.thread || undefined));
    }
  }

  private remove(): void {
    const group = this.group;
    if (group && this.online && !this.busy) {
      const scope = this.roomScope();
      this.getUIContext().showAlertDialog({
        title: localized($r('app.string.bg_delete_title')), message: group.name,
        primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
        secondaryButton: { value: localized($r('app.string.action_delete')), fontColor: $r('app.color.orca_danger'), action: () => {
          if (scope !== this.roomScope()) {
            return;
          }
          this.perform(localized($r('app.string.bg_delete_failed')), async () => {
            await this.rpc().remove(group.id);
            if (this.alive && scope === this.roomScope()) {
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

  private contactSuggestions(): GroupContact[] {
    if (!this.composerReady() || !this.botsReady) {
      return [];
    }
    const contacts = this.contacts();
    const mention = chatMentionAt(this.draft, this.mentionCaret, contacts.map(contact => contact.name));
    return mention ? contacts.filter(contact => botMentionRank(contact.name, mention.query) >= 0)
      .sort((left, right) => botMentionRank(left.name, mention.query) - botMentionRank(right.name, mention.query))
      .slice(0, 8) : [];
  }

  private applyContact(contact: GroupContact): void {
    const mention = chatMentionAt(this.draft, this.mentionCaret, this.contacts().map(row => row.name));
    if (mention && this.botsReady && this.composerReady() && contact.mentionable) {
      const next = this.draft.slice(0, mention.start) + this.draft.slice(mention.end);
      this.draft = next;
      this.contact = contact;
      this.mentionCaret = -1;
      setTimeout(() => {
        if (this.draft === next) {
          this.groupInput.caretPosition(mention.start);
        }
      }, 0);
    }
  }

  @Builder
  contactCompletions() {
    if (this.contactSuggestions().length) {
      Scroll() {
        Column() {
          Text($r('app.string.bg_members')).fontSize(12).fontColor($r('app.color.orca_muted')).padding({ left: 14, top: 7 })
          ForEach(this.contactSuggestions(), (contact: GroupContact) => {
            IconListRow({ glyph: $r('app.media.nav_bots'), label: contact.name,
              detail: contact.computer ?? this.hostName, available: contact.mentionable, arrow: false,
              action: () => this.applyContact(contact) })
          }, (contact: GroupContact) => contact.key + ':' + contact.name + ':' + contact.mentionable)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: 172 }).scrollBar(BarState.Off)
        .backgroundColor($r('app.color.orca_panel')).border({ width: 1, color: $r('app.color.orca_outline') })
        .borderRadius(RADIUS.surface).clip(true)
    }
  }

  private contacts(): GroupContact[] {
    return this.group ? groupContacts(this.group, this.bots) : [];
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
      TextInput({ text: this.editName, placeholder: localized($r('app.string.bg_name_placeholder')) }).maxLength(80).onChange(text => this.editName = text)
      Button(localized($r('app.string.bg_save'))).width('100%').enabled(this.online && !this.busy && !!this.editName.trim() && this.members.length > 0)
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
            }.height(46).width('100%').padding({ left: 8, right: 8 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .accessibilityText(bot.name + (this.members.includes(bot.id) ? ' · ' + localized($r('app.string.bg_selected')) :
              ' · ' + localized($r('app.string.bg_not_selected'))))
              .enabled(!this.busy).onClick(() => this.changeMember(bot.id)).focusBox(actionFocus())
          }, (bot: DesktopBot) => bot.id)
          if (this.editing) {
            ForEach(this.editing.remoteMembers ?? [], (member: GroupRemoteMember) => {
              Text(member.name + ' · ' + (member.computer || localized($r('app.string.bg_other_computer')))).fontSize(15).width('100%')
                .padding(8).fontColor($r('app.color.orca_ink'))
            }, (member: GroupRemoteMember) => JSON.stringify([member.environmentId, member.botId]))
          }
          Text(localizedArgs($r('app.string.bg_cross_computer_hint'), this.hostName)).fontSize(13).width('100%')
            .fontColor($r('app.color.orca_muted')).padding(8)
        }.width('100%')
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  contactSheet() {
    Scroll() {
      Column({ space: 6 }) {
        if (this.contact) {
          Button(localized($r('app.string.bg_clear_mentions'))).width('100%').onClick(() => {
            this.contact = undefined;
            this.sheetOpen = false;
          }).enabled(this.composerReady()).focusBox(actionFocus())
        }
        ForEach(this.contacts(), (contact: GroupContact) => {
          Button(contact.name + ' · ' + (contact.computer || this.hostName), { type: ButtonType.Normal })
            .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).focusBox(actionFocus())
            .enabled(this.composerReady() && this.botsReady && contact.mentionable).onClick(() => {
              this.contact = contact;
              this.sheetOpen = false;
            })
        }, (contact: GroupContact) => contact.key + ':' + contact.name)
      }.width('100%').padding(16)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  promptSheet() {
    Scroll() {
      Column({ space: 10 }) {
        if (!this.prompts.length) {
          Notice({ title: localized($r('app.string.bg_no_prompts')) })
        }
        ForEach(this.prompts, (prompt: GroupPrompt) => {
          Button(this.botName(prompt.botId) + (prompt.item.body.kind === 'approval' ?
            ' · ' + localized($r('app.string.bg_approval_suffix')) :
            ' · ' + localized($r('app.string.bg_question_suffix'))),
            { type: ButtonType.Normal }).width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).focusBox(actionFocus())
            .backgroundColor(prompt.key === this.promptKey ?
              $r('app.color.orca_list_selected') : $r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_ink')).enabled(!this.busy).onClick(() => this.promptKey = prompt.key)
        }, (prompt: GroupPrompt) => prompt.key)
        ForEach(this.prompts.filter(prompt => prompt.key === this.promptKey), (prompt: GroupPrompt) => {
          ChatPromptCard({ item: prompt.item, canRespond: this.online && this.roomReady && !this.busy,
            onDecision: (_item: ChatItem, option: string) => this.answer(prompt, option),
            onAnswer: (_item: ChatItem, answers: QuestionAnswer[]) => this.answer(prompt, undefined, answers) })
        }, (prompt: GroupPrompt) => prompt.key)
        if (this.problem) {
          Notice({ title: this.problem })
        }
      }.width('100%').padding(16)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  imageSheet() {
    Column() {
      if (this.imageProblem) {
        Notice({ title: this.imageProblem })
      } else if (this.imageSource) {
        Image(this.imageSource).width('100%').layoutWeight(1).objectFit(ImageFit.Contain)
          .accessibilityText(this.imageTitle).onError(() => {
            this.imageProblem = localized($r('app.string.bg_image_failed'));
          })
      } else {
        Notice({ title: localized($r('app.string.bg_reading_image')) })
      }
    }.width('100%').height('100%').padding(16)
  }

  @Builder
  attachmentSheet() {
    Column({ space: 8 }) {
      Button(localized($r('app.string.bg_choose_image'))).width('100%').constraintSize({ minHeight: 44 }).focusBox(actionFocus())
        .enabled(this.composerReady()).onClick(() => this.pickAttachments(true))
      Button(localized($r('app.string.bg_choose_file'))).width('100%').constraintSize({ minHeight: 44 }).focusBox(actionFocus())
        .enabled(this.composerReady()).onClick(() => this.pickAttachments(false))
    }.width('100%').padding(16)
  }

  private sheetTitle(): string {
    switch (this.sheet) {
      case 'edit': return localized($r('app.string.bg_settings'));
      case 'contacts': return localized($r('app.string.bg_contacts'));
      case 'prompts': return localized($r('app.string.bg_prompts'));
      case 'image': return this.imageTitle;
      case 'attachments': return localized($r('app.string.bg_attachments'));
      default: return '';
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet === 'edit') {
      this.editSheet()
    } else if (this.sheet === 'contacts') {
      this.contactSheet()
    } else if (this.sheet === 'prompts') {
      this.promptSheet()
    } else if (this.sheet === 'image') {
      this.imageSheet()
    } else if (this.sheet === 'attachments') {
      this.attachmentSheet()
    }
  }

  @Builder
  messageRow(message: GroupMessage) {
    Column({ space: 5 }) {
      Text(message.author.name || localized($r('app.string.bg_me'))).fontWeight(FontWeight.Medium).fontSize(13)
        .fontColor($r('app.color.orca_muted'))
      if (message.text) {
        Text(groupTranscriptText(message.text)).fontSize(15).fontColor($r('app.color.orca_ink'))
          .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }
      ForEach(message.images ?? [], (image: GroupImage) => {
        Button(image.name, { type: ButtonType.Normal }).constraintSize({ minHeight: 40 }).borderRadius(RADIUS.control)
          .accessibilityText(localizedArgs($r('app.string.bg_preview_image'), image.name)).focusBox(actionFocus()).onClick(() => this.previewImage(image))
          .enabled(this.online && this.roomReady && this.capabilities.includes('agent-session.attachments.phone.v1'))
      }, (image: GroupImage, index: number) => image.path + ':' + index.toString())
      ForEach(message.turns ?? [], (reply: GroupReply) => {
        if (reply.reply || reply.error || reply.revoked) {
          Text(reply.botName + '  ' + (reply.reply || reply.error || localized($r('app.string.bg_stopped')))).fontSize(14)
            .fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
            .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
        }
      })
      ForEach(message.remoteAsks ?? [], (reply: GroupRemoteReply) => {
        Text(reply.name + ' · ' + (reply.computer || localized($r('app.string.bg_other_computer'))) + '  ' + groupRemoteReplyText(reply))
          .fontSize(14).fontColor($r('app.color.orca_ink'))
      })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12).borderRadius(9)
      .backgroundColor($r('app.color.orca_panel'))
  }

  @Builder
  groupChat() {
    Scroll() {
      Row({ space: 4 }) {
        Button(localized($r('app.string.bg_main_topic'))).onClick(() => this.pick(this.group)).enabled(!this.busy)
        ForEach(this.group?.threads ?? [], (topic: GroupThread) => {
          Button(topic.title || localized($r('app.string.bg_new_topic'))).onClick(() => this.pick(this.group, topic.id)).enabled(!this.busy)
        }, (topic: GroupThread) => topic.id + ':' + (topic.title ?? ''))
      }.padding({ left: 10, right: 10 })
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
    Row({ space: 6 }) {
      Text(this.contacts().map(contact => contact.name + (contact.computer ? ' (' + contact.computer + ')' : ''))
        .join(' · ')).maxLines(2).fontSize(13).layoutWeight(1).fontColor($r('app.color.orca_muted'))
      Button(this.contact ? '@' + this.contact.name : localized($r('app.string.bg_mention')), { type: ButtonType.Normal })
        .constraintSize({ maxWidth: 160, minHeight: 40 }).borderRadius(RADIUS.control).enabled(this.composerReady() && this.botsReady)
        .focusBox(actionFocus()).onClick(() => this.showSheet('contacts'))
    }.width('100%').padding({ left: 10, right: 10 })
    Scroll() {
      Column({ space: 8 }) {
        if (this.hasEarlier) {
          Button(localized($r('app.string.bg_earlier'))).enabled(!this.loading && this.online && !this.busy).onClick(() => this.load(true))
        }
        ForEach(this.messages, (message: GroupMessage) => {
          this.messageRow(message)
        }, (message: GroupMessage) => message.id + ':' + JSON.stringify(message.turns) + ':' +
          JSON.stringify(message.remoteAsks) + ':' + JSON.stringify(message.images))
      }.width('100%').padding(10)
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    if (this.prompts.length) {
      Button(localizedArgs($r('app.string.bg_prompts_count'), this.prompts.length), { type: ButtonType.Normal })
        .height(44).borderRadius(RADIUS.control).enabled(this.online && this.roomReady && !this.busy).focusBox(actionFocus())
        .onClick(() => this.showSheet('prompts'))
    }
    if (this.attachments.length) {
      Scroll() {
        Row({ space: 5 }) {
          ForEach(this.attachments, (item: ChatDraftAttachment) => {
            Button(item.name + ' ×', { type: ButtonType.Normal }).height(40).constraintSize({ maxWidth: 200 }).borderRadius(RADIUS.control)
              .accessibilityText(localizedArgs($r('app.string.bg_remove_attachment'), item.name)).enabled(!this.busy && !this.held && !this.picking)
              .onClick(() => this.attachments = this.attachments.filter(row => row.uri !== item.uri))
              .focusBox(actionFocus())
          }, (image: ChatDraftAttachment) => image.uri)
        }.padding({ left: 10, right: 10 })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      if (this.group?.remoteMembers?.length) {
        Text($r('app.string.bg_attachment_hint')).fontSize(12).width('100%')
          .fontColor($r('app.color.orca_muted')).padding({ left: 10, right: 10 })
      }
    }
    this.contactCompletions()
    Row({ space: 6 }) {
      if (groupAcceptsAttachments(this.capabilities, this.group)) {
        IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bg_add_attachment')),
          available: this.composerReady() && this.attachments.length < MAX_GROUP_DRAFT_ATTACHMENTS,
          action: () => this.showSheet('attachments') })
      }
      TextArea({ text: this.draft, placeholder: localized($r('app.string.bg_input_placeholder')), controller: this.groupInput }).maxLength(100000)
        .constraintSize({ minHeight: 46, maxHeight: 100 }).layoutWeight(1).enabled(this.composerReady())
        .onChange(text => {
          this.mentionCaret = editBotMentions(this.draft, text).caret;
          this.draft = text;
        })
      IconButton({ glyph: $r('app.media.ui_arrow_up'), label: this.held ? localized($r('app.string.bg_retry_send')) : localized($r('app.string.composer_send')), solid: true,
        available: this.canSend(), action: () => this.send() })
    }.width('100%').padding(10)
  }

  build() {
    Column() {
      PageTitle({ title: this.group?.name ?? localized($r('app.string.bg_title')), onBack: () => this.back() })
      Row({ space: 4 }) {
        Blank()
        IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.bg_refresh')), available: this.online && !this.busy,
          action: () => this.refresh() })
        if (this.group) {
          IconButton({ glyph: $r('app.media.ui_users_round'), label: localized($r('app.string.bg_members_label')), available: this.online && !this.busy,
            action: () => this.beginEdit(this.group) })
          IconButton({ glyph: $r('app.media.ui_message_square_plus'), label: localized($r('app.string.bg_new_topic_label')),
            available: this.online && !this.busy, action: () => this.newThread() })
          IconButton({ glyph: $r('app.media.ui_square'), label: localized($r('app.string.bg_stop')), available: this.online && !this.busy,
            action: () => this.stop() })
          IconButton({ glyph: $r('app.media.ui_trash_2'), label: localized($r('app.string.bg_delete')), danger: true, available: this.online && !this.busy,
            action: () => this.remove() })
        } else {
          IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bg_new_group')), solid: true, available: this.online && !this.busy,
            action: () => this.beginEdit() })
        }
      }.width('100%').padding({ left: 10, right: 10, bottom: 7 })
      if (!this.online || this.problem) {
        Notice({ title: this.online ? this.problem : localized($r('app.string.bg_wait_connection')) })
      }
      if (this.group) {
        this.groupChat()
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.groups, (group: BotGroup) => {
              IconListRow({ glyph: $r('app.media.ui_users_round'), label: group.name, available: this.online,
                action: () => this.pick(group) }).backgroundColor($r('app.color.orca_panel'))
                .bindContextMenu(homePinMenu(homePinKey(this.hostId, 'group', group.id),
                  this.pins.keys.includes(homePinKey(this.hostId, 'group', group.id)), this.getUIContext()),
                  ResponseType.LongPress)
            }, (group: BotGroup) => group.id + ':' + group.revision)
            if (!this.groups.length) {
              Notice({ title: this.loading ? localized($r('app.string.bg_loading')) : localized($r('app.string.bg_empty')) })
            }
          }.width('100%').padding(12)
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.sheetOpen, this.sheetContent(), { title: { title: this.sheetTitle() },
        height: this.sheet === 'attachments' ? 190 :
          this.sheet === 'edit' || this.sheet === 'contacts' ? SheetSize.MEDIUM : SheetSize.LARGE,
        onWillDismiss: (action: DismissSheetAction) => { if (!this.busy) { action.dismiss(); } },
        onDisappear: () => { this.imageSource = ''; this.preview++; } })
  }
}
