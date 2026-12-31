import { image } from '@kit.ImageKit';
import { decodeChatThumbnail } from './ChatMediaSheet';
import { ChatImageReads, ChatImageIdentity, ChatImageDecoded, LocalChatPreview } from './models/ChatImageReads';
import { common } from '@kit.AbilityKit';
import { KeyCode } from '@kit.InputKit';
import { BotAvatar } from './BotAvatar';
import { BotGroupEditor } from './BotGroupEditor';
import { BotGroupFaces } from './BotGroupFaces';
import { BotGroupTranscript, GroupImageSelection } from './BotGroupTranscript';
import { DIVIDER_INSET_AVATAR, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { GroupEntryMode, groupEditIssue, groupPortrait, GroupRosterBot, mergeGroupWindow,
  sameGroupMessage, topicChoices, TopicChoice } from './models/BotGroupPresentation';
import { IconButton, IconListRow, UiIcon } from './IconControls';
import { OrcaClientService } from '../app/OrcaClientService';
import { QuestionAnswer } from '../rpc/AgentControl';
import { BotGroup, BotGroupsRpc, GroupImage, GroupMessage, GroupPage, GroupPost, matchesGroupPost } from '../rpc/BotGroupsRpc';
import { ChatItem, DesktopBot, RuntimeRpc, UploadedChatAttachment } from '../rpc/RuntimeRpc';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { ClosedGroupThreadsStore } from '../storage/ClosedGroupThreadsStore';
import { createUnconfirmed } from './models/BotCreateTargets';
import { homePinKey, HomePinState } from '../storage/HomeBotPins';
import { pickChatAttachments, uploadPickedChatAttachment } from './ChatAttachmentPicker';
import { AttachmentChip } from './ChatComposer';
import { ChatPromptCard } from './ChatPromptCard';
import { ActionIcon, Notice, LoadingSkeleton, actionFocus } from './Chrome';
import { clampPanOffset, doubleTapZoom, ImageZoom, MIN_SCALE, pinchZoom } from './models/ImageZoom';
import { DISCLOSURE_MS, motionAnimateParam, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { homePinMenu, watchHomePins } from './HomeBotList';
import { InitialGroup } from './models/HomeBotList';
import { localized, localizedArgs } from './models/Localized';
import { AttachmentIssue, AttachmentPhase, ChatDraftAttachment } from './models/AttachmentTransfer';
import { BotGroupPrompts, GroupPrompt } from './models/BotGroupPrompts';
import { botMentionRank, chatMentionAt, editBotMentions } from './models/ChatMentions';
import { GroupWorkFeed, GroupContact, GroupImagePreviews, groupAcceptsAttachments, groupContacts, groupPostHasAttachments,
  groupPostRefused, attachmentNotice, groupAttachmentTarget, groupPairing, groupPostText, groupTranscriptText, groupTransfer,
  selectAttachments, traceAttachment,
  MAX_GROUP_DRAFT_ATTACHMENTS, uploadGroupAttachments } from './models/BotGroupRoom';
import { friendlyError } from './models/Presentation';

interface GroupDraft {
  text: string;
  attachments: ChatDraftAttachment[];
  contact?: GroupContact;
  post?: GroupPost;
  deferred?: GroupPost[];
}

interface GroupImageSize {
  width: number;
  height: number;
}

interface DraftSession {
  generation: number;
  owners: Map<string, number>;
  revisions: Map<string, number>;
  drafts: Map<string, GroupDraft>;
}

// Shared only by pages belonging to the same in-memory client session.
const sessionDrafts = new WeakMap<OrcaClientService, DraftSession>();

@Component
export struct BotGroupsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop initialGroupId: string = '';
  // The route passes the gesture-only inset, zero when the IME covers the bottom.
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  restoredGroup?: GroupPage;
  entryMode: GroupEntryMode = 'list';
  onGroupChanged?: (hostId: string, groupId: string) => void;
  bindBack?: (handler?: () => boolean) => void;
  private boundHost = '';
  private pairing = '';
  @State private directId: string = '';
  private routeInvalidated = false;
  private rosterRequest = 0;
  private editRequest = 0;
  @State private listed: boolean = false;
  @State private roomLoaded: boolean = false;
  @State private syncProblem: string = '';
  @State private editorOpen: boolean = false;
  @State private createPending: boolean = false;
  private cancellingEdit = false;
  @State private review: boolean = false;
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
  @State private closedIds: string[] = [];
  @State private workingCount?: number = undefined;
  @State private createUnknown: boolean = false;
  private readonly workFeed = new GroupWorkFeed();
  private closedStore?: ClosedGroupThreadsStore;
  @State private draft: string = '';
  @State private attachments: ChatDraftAttachment[] = [];
  @State private attachmentMessage: string = '';
  private afterAttachmentSheet?: () => void;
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
  @State @Watch('onImageSourceChanged') private imageSource: string = '';
  @State private imageProblem: string = '';
  @State private zoom: ImageZoom = { scale: 1, offsetX: 0, offsetY: 0 };
  private viewportW: number = 0;
  private viewportH: number = 0;
  private imageW: number = 0;
  private imageH: number = 0;
  private panStart?: ImageZoom = undefined;
  private pinchStart?: ImageZoom = undefined;
  private pinchX: number = 0;
  private pinchY: number = 0;
  private drafts = new Map<string, GroupDraft>();
  private draftOwners?: Map<string, number>;
  private revisions = new Map<string, number>();
  private instanceGeneration = 0;
  private imagePath = '';
  private previews?: GroupImagePreviews;
  private cardReads?: ChatImageReads<image.PixelMap>;
  @State private cardEpoch: number = 0;
  private imageMessage?: GroupMessage;
  private imageScope = '';
  private imageIndex = 0;
  private imageKey = '';
  private imageThumbnail = false;
  private imageFallback = '';
  private swipeStart = -1;
  @State private deferred: GroupPost[] = [];
  private exiting = false;
  private statusRequest = 0;
  @State private sheetBatch: number = 0;
  private promptFeed?: BotGroupPrompts;
  @State private editing?: BotGroup = undefined;
  private stopWatching?: () => void;
  private alive = false;
  private epoch = 0;
  private connection = 0;
  private roomGeneration = 0;
  @State private preview: number = 0;
  private request = 0;
  @Prop @Watch('pollingChanged') active: boolean = true;
  private timer = -1;

  aboutToAppear(): void {
    this.alive = true;
    this.exiting = false;
    let session = sessionDrafts.get(this.service!);
    if (!session) {
      session = { generation: 0, owners: new Map<string, number>(), revisions: new Map<string, number>(),
        drafts: new Map<string, GroupDraft>() };
      sessionDrafts.set(this.service!, session);
    }
    this.instanceGeneration = ++session.generation;
    this.draftOwners = session.owners;
    this.revisions = session.revisions;
    this.drafts = session.drafts;
    this.boundHost = this.hostId;
    this.pairing = groupPairing(this.service?.getHostSnapshot?.(this.hostId));
    this.bindBack?.(() => {
      this.back();
      return true;
    });
    if (this.entryMode === 'create' && this.initialGroupId) this.entryMode = 'room';
    this.createPending = this.entryMode === 'create' && !this.routeInvalidated && !this.group;
    try {
      this.closedStore = new ClosedGroupThreadsStore(this.getUIContext().getHostContext() as common.UIAbilityContext);
    } catch {
      // A missing Preferences store must never block opening a room or the group editor.
    }
    const page = this.createPending ? undefined : this.restoredGroup;
    if (page && this.initialGroup.take([page.group], this.initialGroupId)) {
      this.group = page.group;
      this.readClosed();
      this.restoreDraft();
      this.messages = page.messages;
      this.hasEarlier = page.hasEarlier;
      this.roomLoaded = true;
      this.onSelection(page.group.id);
    } else if (this.entryMode === 'room') {
      this.directId = this.initialGroupId;
    }
    this.stopPins = watchHomePins(this.getUIContext(), state => { if (this.alive) { this.pins = state; } });
    this.stopWatching = this.service!.observeHosts(() => this.syncHost());
    this.syncTimer();
  }

  private pollingChanged(): void {
    if (!this.active) this.clearPreviews();
    this.syncHost();
    this.syncTimer();
  }

  private syncTimer(): void {
    clearInterval(this.timer);
    this.timer = -1;
    if (!this.alive || !this.active) return;
    this.timer = setInterval(() => {
      if (this.alive && this.active && (this.group || this.directId) && !this.editorOpen && !this.busy && !this.picking) {
        this.load(false, true);
      }
    }, 4500);
  }

  aboutToDisappear(): void {
    this.deactivate();
    this.bindBack?.(undefined);
    this.stopPins?.();
    this.epoch = 0;
    clearInterval(this.timer);
    this.stopWatching?.();
  }

  private hostChanged(): void {
    if (!this.alive) {
      return;
    }
    this.clearPreviews();
    this.interruptGroupUploads();
    this.saveDraft(this.boundHost);
    this.deferred = [];
    this.boundHost = this.hostId;
    this.pairing = groupPairing(this.service?.getHostSnapshot?.(this.hostId));
    this.routeInvalidated = true;
    this.createPending = false;
    this.cancellingEdit = false;
    this.directId = '';
    this.roomGeneration++;
    this.editorOpen = false;
    this.listed = false;
    this.roomLoaded = false;
    this.syncProblem = '';
    this.mentionCaret = -1;
    this.initialGroup = new InitialGroup();
    this.epoch = -1;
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
    if (!this.alive || !this.active) {
      return;
    }
    const snapshot = this.service!.getHostSnapshot(this.hostId);
    if (this.pairing && groupPairing(snapshot) !== this.pairing) {
      const selected = this.attachments.length > 0;
      this.hostChanged();
      if (selected) this.attachmentFeedback('target', true);
      return;
    }
    this.pairing = groupPairing(snapshot);
    this.hostName = snapshot?.profile.name ?? localized($r('app.string.bg_host_default'));
    const wasOnline = this.online;
    this.online = snapshot?.state === ConnectionState.Connected;
    const epoch = this.online ? snapshot?.connectionEpoch ?? 0 : 0;
    if (!this.online || !wasOnline || epoch !== this.epoch) {
      this.interruptGroupUploads();
      if (this.editorOpen && !this.editing && this.busy) this.createUnknown = true;
      this.epoch = epoch;
      this.connection++;
      this.clearPreviews();
      this.request++;
      this.busy = false;
      this.picking = false;
      this.sheetOpen = false;
      this.loading = false;
      this.roomReady = false;
      this.botsReady = false;
      this.capabilities = [];
      this.closePrompts();
      if (this.online) {
        if (!this.createPending && !this.cancellingEdit) {
          if (this.editorOpen) {
            this.refreshEdit();
          } else {
            this.load();
            this.loadBots();
          }
        }
        this.loadCapabilities();
      }
    }
  }

  private rpc(): BotGroupsRpc {
    return this.service!.rpcFor(this.hostId).groups;
  }

  private async loadBots(): Promise<void> {
    const scope = this.roomScope();
    const request = ++this.rosterRequest;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const reply = await rpc.listBots();
      if (this.alive && scope === this.roomScope() && request === this.rosterRequest) {
        this.bots = reply.bots ?? [];
        this.botsReady = reply.botsEnabled !== false && Array.isArray(reply.bots);
        if (!this.botsReady) {
          this.editProblem = localized($r('app.string.bg_bots_read_failed'));
        } else if (this.editorOpen) {
          // Optional metadata must not block the editor on older hosts.
          this.loadPurposes(rpc, request, scope);
        }
      }
    } catch (_) {
      if (this.alive && scope === this.roomScope() && request === this.rosterRequest) {
        this.botsReady = false;
        this.editProblem = localized($r('app.string.bg_bots_read_failed'));
      }
    }
  }

  private async loadPurposes(rpc: RuntimeRpc, request: number, scope: string): Promise<void> {
    try {
      const roster = await rpc.readBotRoster();
      if (!this.alive || !this.editorOpen || scope !== this.roomScope() || request !== this.rosterRequest) return;
      this.bots = this.bots.map((bot): GroupRosterBot => {
        const specialty = roster.bots.find(item => item.id === bot.id)?.specialty;
        return { id: bot.id, name: bot.name, agent: bot.agent, paused: bot.paused,
          folderWorkspaceId: bot.folderWorkspaceId, avatar: bot.avatar, avatarColor: bot.avatarColor,
          avatarOutfit: bot.avatarOutfit, purpose: typeof specialty === 'string' ? specialty.trim() : undefined };
      });
    } catch {
      // bots.list remains authoritative when bots.roster is unavailable.
    }
  }

  private async loadCapabilities(): Promise<void> {
    const scope = this.roomScope();
    const request = ++this.statusRequest;
    try {
      const status = await this.service!.rpcFor(this.hostId).status();
      if (this.alive && scope === this.roomScope() && request === this.statusRequest) {
        const capabilities = status.capabilities ?? [];
        if (capabilities.length !== this.capabilities.length ||
          capabilities.some(capability => !this.capabilities.includes(capability))) {
          this.closePrompts();
          this.capabilities = capabilities;
          if (!capabilities.includes('agent-session.attachments.phone.v1')) this.clearPreviews();
        }
        this.syncPrompts();
      }
    } catch (_) {
      // The host may still serve the original group methods.
    }
  }

  private refresh(): void {
    if (this.createPending || this.cancellingEdit) return;
    this.load();
    this.loadBots();
    this.loadCapabilities();
  }

  private syncPrompts(): void {
    if (this.online && this.roomReady && this.ownsRoom() && this.group && this.service) {
      const scope = this.roomScope();
      this.workFeed.sync(this.service.rpcFor(this.hostId), this.group, this.capabilities, scope, count => {
        if (this.alive && this.roomReady && scope === this.roomScope()) this.workingCount = count;
      });
    }
    if (!this.roomReady || !this.online || !this.ownsRoom() || !this.group ||
      !this.capabilities.includes('agent-session.structured.v1')) {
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
    this.workFeed.close();
    this.workingCount = undefined;
    this.promptFeed?.close();
    this.promptFeed = undefined;
    this.prompts = [];
    this.promptKey = '';
  }

  private roomKey(): string {
    return this.draftKey(this.hostId);
  }

  private draftKey(hostId: string): string {
    return JSON.stringify([hostId, this.group?.id ?? this.directId ?? '', this.thread, this.pairing || '']);
  }

  private interruptGroupUploads(): void {
    for (const item of this.attachments ?? []) {
      if (item.transfer?.phase === 'uploading') {
        this.attachments = groupTransfer(this.attachments, item.uri, 'queued');
        this.attachmentMessage = localized($r('app.string.bg_prepare_failed'));
      }
    }
  }

  private roomScope(): string {
    return JSON.stringify([this.roomKey(), this.connection, this.roomGeneration, this.ownsRoom()]);
  }

  private ownsRoom(): boolean {
    const owner = this.draftOwners?.get(this.roomKey());
    return owner === undefined || owner <= this.instanceGeneration;
  }

  private observeRevision(revision: number): number {
    const key = this.roomKey();
    const current = this.group?.revision ?? 0;
    const minimum = Math.max(this.revisions.get(key) ?? 0, Number.isSafeInteger(current) ? current : 0,
      Number.isSafeInteger(revision) ? revision : 0);
    this.revisions.set(key, minimum);
    return minimum;
  }

  private saveDraft(hostId: string): void {
    if (!this.group) {
      return;
    }
    const key = this.draftKey(hostId);
    // Keep ownership even after a newer page clears the draft. An old
    // disappearance must neither overwrite new data nor resurrect a sent post.
    if (this.draftOwners && this.draftOwners.get(key) !== this.instanceGeneration) {
      return;
    }
    if (!this.draft && !this.attachments?.length && !this.contact && !this.held && !this.deferred?.length) {
      this.drafts.delete(key);
      return;
    }
    // Derivatives belong to this page, never to the session's shared draft.
    const attachments = this.attachments.map((item): ChatDraftAttachment => {
      if (!item.thumbnail) return item;
      return { uri: item.uri, name: item.name, image: item.image, bytes: item.bytes, destination: item.destination,
        transfer: item.transfer };
    });
    this.drafts.set(key, { text: this.draft, attachments, contact: this.contact,
      post: this.held, deferred: this.deferred });
  }

  private restoreDraft(): void {
    const key = this.roomKey();
    if (this.group && this.draftOwners && this.ownsRoom()) {
      this.draftOwners.set(key, this.instanceGeneration);
      this.observeRevision(this.group.revision);
    }
    const draft = this.drafts.get(key);
    this.draft = draft?.text ?? '';
    this.attachments = draft?.attachments ?? [];
    this.attachmentMessage = '';
    this.contact = draft?.contact;
    this.mentionCaret = -1;
    this.held = draft?.post;
    this.deferred = draft?.deferred ?? [];
  }

  private deactivate(): void {
    if (this.exiting) {
      return;
    }
    this.exiting = true;
    this.alive = false;
    this.createPending = false;
    this.cancellingEdit = false;
    this.request++;
    this.roomGeneration++;
    this.connection++;
    this.clearPreviews();
    this.sheetBatch++;
    if (this.afterAttachmentSheet) {
      this.afterAttachmentSheet = undefined;
      this.attachmentFeedback('target', true);
    }
    this.interruptGroupUploads();
    this.saveDraft(this.hostId);
    this.closePrompts();
  }

  private exitPage(): void {
    if (!this.exiting) {
      this.deactivate();
      this.onBack();
    }
  }

  private readClosed(): void {
    try {
      this.closedIds = this.group ? this.closedStore?.read(this.hostId, this.group.id) ?? [] : [];
    } catch {
      this.closedIds = [];
    }
  }

  private pick(group?: BotGroup, thread: string = ''): void {
    if (this.exiting) {
      return;
    }
    this.interruptGroupUploads();
    this.saveDraft(this.hostId);
    this.request++;
    this.directId = '';
    this.busy = false;
    this.roomGeneration++;
    this.roomLoaded = false;
    this.syncProblem = '';
    this.clearPreviews();
    this.picking = false;
    this.roomReady = false;
    this.closePrompts();
    this.sheetOpen = false;
    this.group = group;
    this.onSelection(group?.id ?? '');
    this.thread = thread;
    this.readClosed();
    this.messages = [];
    this.hasEarlier = false;
    this.restoreDraft();
    this.loading = false;
    this.problem = '';
    this.load();
    if (this.online && this.service) {
      this.loadBots();
      this.loadCapabilities();
    }
  }

  private async load(older: boolean = false, quiet: boolean = false, reset: boolean = false,
    retryStale: boolean = true): Promise<void> {
    if (!this.alive || !this.online || !this.ownsRoom() || this.loading || this.editorOpen || this.busy ||
      this.createPending || this.cancellingEdit ||
      (older && (!this.roomReady || !this.messages.length))) {
      return;
    }
    const request = ++this.request;
    const scope = this.roomScope();
    const current = (): boolean => this.alive && request === this.request && scope === this.roomScope();
    const group = this.group?.id || this.directId;
    const thread = this.thread || undefined;
    this.loading = true;
    if (!quiet) {
      this.problem = '';
    }
    try {
      if (!group) {
        const listed = await this.rpc().list();
        if (current()) {
          this.groups = listed;
          this.listed = true;
          this.syncProblem = '';
          const initial = this.routeInvalidated || this.entryMode === 'room' || this.entryMode === 'create' ? undefined :
            this.initialGroup.take(listed, this.initialGroupId);
          if (initial) {
            this.pick(initial);
          } else if (this.initialGroupId) {
            this.onSelection?.('');
          }
        }
      } else {
        const before = older ? this.messages[0]?.sequence : undefined;
        const page = await this.rpc().read(group, thread, before);
        if (!current() || (older && this.messages[0]?.sequence !== before)) {
          return;
        }
        // Even an earlier page can prove that the current roster is obsolete.
        const minimum = this.observeRevision(page.group.revision);
        if (!older && (!Number.isSafeInteger(page.group.revision) || page.group.revision < minimum)) {
          if (!retryStale) {
            throw new RpcError('protocol', 'Stale group revision');
          }
          this.roomReady = false;
          this.clearPreviews();
          this.closePrompts();
          this.loading = false;
          // Retry once immediately. The regular poll handles persistent lag.
          await this.load(false, true, true, false);
          return;
        }
        if (this.directId) {
          if (!this.initialGroup.take([page.group], this.directId)) {
            return;
          }
          this.group = page.group;
          this.directId = '';
          this.readClosed();
          this.restoreDraft();
          this.onSelection(page.group.id);
          if (!current()) {
            return;
          }
        }
        const window = mergeGroupWindow(this.group ?? page.group, reset ? [] : this.messages,
          this.hasEarlier, page, before);
        if (window.reload || (older && minimum > (this.group?.revision ?? 0))) {
          // Never allow a write to cancel the authoritative reload and use a
          // session that the earlier page just showed may no longer belong here.
          this.roomReady = false;
          this.clearPreviews();
          this.closePrompts();
          this.roomGeneration++;
          this.picking = false;
          this.loading = false;
          this.loadBots();
          this.loadCapabilities();
          await this.load(false, true, true);
          return;
        }
        // Only a fresh tail read owns the revision, approval sessions and write gate.
        if (!older) {
          if (this.group && groupAttachmentTarget(this.roomKey(), this.group) !==
            groupAttachmentTarget(this.roomKey(), page.group)) this.clearPreviews();
          this.group = page.group;
          this.roomReady = true;
          this.roomLoaded = true;
          this.syncProblem = '';
          this.syncPrompts();
        }
        if (this.messages.length !== window.messages.length ||
          this.messages.some((message, index) => !sameGroupMessage(message, window.messages[index]))) {
          this.messages = window.messages;
          if (this.imageMessage && !this.currentAlbum()) this.clearPreviews();
        }
        this.hasEarlier = window.hasEarlier;
        const pending = this.held;
        if (this.deferred.length) {
          this.deferred = this.deferred.filter(post => {
            if (!page.messages.some(message => matchesGroupPost(post, message))) return true;
            this.previews?.confirm(this.roomScope(), post);
            return false;
          });
          this.saveDraft(this.hostId);
        }
        if (pending && page.messages.some(message => matchesGroupPost(pending, message))) {
          this.previews?.confirm(this.roomScope(), pending);
          this.clearDraft();
          this.problem = '';
        }
      }
    } catch (error) {
      if (current()) {
        if (group && !older && error instanceof RpcError && error.code === 'not_found') {
          if (!thread) {
            this.routeInvalidated = true;
          }
          this.pick(thread ? this.group : undefined);
          return;
        }
        if (group && !older) {
          this.roomReady = false;
          this.clearPreviews();
          this.closePrompts();
        }
        this.syncProblem = friendlyError(error as Error, localized($r('app.string.bg_read_failed')));
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private editorHostReady(): void {
    if (!this.createPending || !this.alive || this.exiting || this.routeInvalidated ||
      !this.hostId || this.boundHost !== this.hostId || this.group || this.directId) return;
    // Consume before opening. The same host can appear again after a layout change.
    this.createPending = false;
    this.beginEdit();
  }

  private beginEdit(group?: BotGroup): void {
    if (!this.alive || this.exiting || this.createPending || this.cancellingEdit || this.editorOpen ||
      !this.ownsRoom() || (group && !this.roomReady)) {
      return;
    }
    this.request++;
    this.loading = false;
    this.createUnknown = false;
    this.editing = group;
    this.editName = group?.name ?? '';
    this.members = group?.members.map(member => member.botId) ?? [];
    this.review = false;
    this.editorOpen = true;
    if (this.online) {
      this.refreshEdit();
    }
  }

  // Never replace the typed name or the selected ids when rebasing a draft.
  private async refreshEdit(): Promise<void> {
    if (!this.online || !this.editorOpen) {
      return;
    }
    const scope = this.roomScope();
    const request = ++this.editRequest;
    const group = this.editing;
    this.editProblem = '';
    this.rosterRequest++;
    this.botsReady = false;
    try {
      if (group) {
        const latest = (await this.rpc().list()).find(row => row.id === group.id);
        if (!this.alive || scope !== this.roomScope() || request !== this.editRequest || !this.editorOpen) {
          return;
        }
        if (!latest) {
          this.editProblem = localized($r('app.string.bg_read_failed'));
          return;
        }
        if (this.group && this.group.id === latest.id && this.observeRevision(latest.revision) > this.group.revision) {
          this.roomReady = false;
          this.clearPreviews();
          this.closePrompts();
        }
        if (latest.revision !== group.revision) {
          this.review = true;
          this.editing = latest;
        }
      }
      await this.loadBots();
    } catch (_) {
      if (this.alive && scope === this.roomScope() && request === this.editRequest && this.editorOpen) {
        this.editProblem = localized($r('app.string.bg_read_failed'));
      }
    }
  }

  private cancelEdit(action?: DismissSheetAction): void {
    if (this.busy || this.cancellingEdit || !this.editorOpen) return;
    this.cancellingEdit = true;
    this.editRequest++;
    if (action) {
      action.dismiss();
    } else {
      this.editorOpen = false;
    }
  }

  private editorDismissed(): void {
    if (!this.alive || this.exiting || !this.cancellingEdit) return;
    this.cancellingEdit = false;
    this.editorOpen = false;
    if (!this.group && !this.routeInvalidated && this.entryMode === 'create') {
      this.exitPage();
      return;
    }
    if (this.group) this.focusDraft();
    if (this.online) this.refresh();
  }

  private async save(): Promise<void> {
    if (!this.alive || !this.online || !this.ownsRoom() || this.busy || this.cancellingEdit ||
      !this.editorOpen || !this.botsReady || this.review || this.createUnknown ||
      groupEditIssue(this.editName, this.members, this.bots, this.editing)) {
      return;
    }
    const scope = this.roomScope();
    this.busy = true;
    this.editProblem = '';
    try {
      let group: BotGroup;
      if (this.editing) {
        group = await this.rpc().save(this.editName.trim(), this.members, this.editing);
      } else {
        const result = await this.rpc().createResult(this.editName.trim(), this.members);
        if (!this.alive || scope !== this.roomScope()) return;
        if (result.status !== 'confirmed' || !result.value) {
          this.createUnknown = result.status !== 'refused';
          this.editProblem = localized(this.createUnknown ? $r('app.string.remembered_write_unknown_roster') :
            $r('app.string.remembered_write_refused'));
          return;
        }
        group = result.value;
      }
      if (this.alive && scope === this.roomScope()) {
        this.createPending = false;
        if (this.entryMode === 'create') this.entryMode = 'room';
        this.editorOpen = false;
        this.busy = false;
        this.onGroupChanged?.(this.hostId, group.id);
        this.pick(group, this.editing ? this.thread : '');
      }
    } catch (error) {
      if (this.alive && scope === this.roomScope()) {
        if (!this.editing && createUnconfirmed(error as Error)) {
          this.createUnknown = true;
          return;
        }
        if (this.editing) {
          // Older hosts report stale revisions as generic write failures.
          this.review = error instanceof RpcError && error.code === 'conflict';
          await this.refreshEdit();
        }
        if (this.alive && scope === this.roomScope() && !this.review && !this.editProblem) {
          this.editProblem = friendlyError(error as Error, localized($r('app.string.bg_save_failed')));
        }
      }
    } finally {
      if (this.alive && scope === this.roomScope()) {
        this.busy = false;
      }
    }
  }

  private roomCurrent(): () => boolean {
    const scope = this.roomScope();
    return (): boolean => this.alive && this.online && this.ownsRoom() && this.roomReady && this.roomScope() === scope &&
      (!this.pairing || this.livePairing());
  }

  private livePairing(): boolean {
    const live = this.service?.getHostSnapshot?.(this.hostId);
    return !!this.pairing && live?.state === ConnectionState.Connected && live.connectionEpoch === this.epoch &&
      groupPairing(live) === this.pairing;
  }

  private attachmentsChanged(): boolean {
    const target = groupAttachmentTarget(this.roomKey(), this.group);
    return this.attachments.some(item => !!item.destination && item.destination !== target);
  }

  private composerReady(): boolean {
    return this.alive && this.online && this.ownsRoom() && this.roomReady && !this.busy && !this.picking && !this.held;
  }

  private canSend(): boolean {
    return this.alive && this.online && this.ownsRoom() && this.roomReady && !this.busy && !this.picking &&
      (this.attachments.length === 0 || (groupAcceptsAttachments(this.capabilities, this.group) &&
        !this.attachmentsChanged())) &&
      (!!this.held || !!this.draft.trim() || this.attachments.length > 0);
  }

  private removable(): boolean {
    return !this.busy && !this.picking &&
      (!this.held || this.attachmentsChanged() || !groupAcceptsAttachments(this.capabilities, this.group));
  }

  private removeAttachment(uri: string): void {
    if (!this.removable() || !this.attachments.some(item => item.uri === uri)) {
      return;
    }
    if (this.held) {
      this.deferHeld();
    } else {
      this.attachments = this.attachments.filter(item => item.uri !== uri);
      this.attachmentMessage = '';
      this.saveDraft(this.hostId);
    }
  }

  private deferHeld(): void {
    if (!this.alive || !this.ownsRoom() || !this.held || this.busy || this.picking) {
      return;
    }
    // The old payload and revision belong to that message id. A fresh draft
    // starts empty, including when the host has since changed the roster.
    this.deferred = [...this.deferred, this.held];
    this.clearDraft();
    this.problem = '';
  }

  private pendingSummary(post: GroupPost, index: number): string {
    const prefix = '#' + (index + 1) + ' · ';
    const text = groupTranscriptText(post.text, localized($r('app.string.bg_attachment'))).trim();
    if (!post.images?.length) {
      return prefix + text;
    }
    const file = post.images[0].split(/[\\/]/).pop() ?? '';
    return prefix + localized($r('app.string.agent22_media_image')) + ' × ' + post.images.length +
      ' · ' + (text || file);
  }

  private canRetryDeferred(post: GroupPost): boolean {
    return this.alive && this.online && this.ownsRoom() && this.roomReady && !this.loading && !this.busy && !this.picking &&
      (!groupPostHasAttachments(post) || (groupAcceptsAttachments(this.capabilities, this.group) &&
        (post.revision === undefined || post.revision === this.group?.revision) && (!this.pairing || this.livePairing())));
  }

  private async retryDeferred(post: GroupPost): Promise<void> {
    const saved = this.deferred.find(item => item.messageId === post.messageId);
    if (!saved || !this.canRetryDeferred(saved)) {
      return;
    }
    const current = this.roomCurrent();
    await this.perform(localized($r('app.string.bg_send_unconfirmed')), async () => {
      const confirmed = await this.rpc().send(saved);
      if (confirmed && current()) {
        this.previews?.confirm(this.roomScope(), saved);
        this.deferred = this.deferred.filter(item => item.messageId !== saved.messageId);
        this.saveDraft(this.hostId);
      }
    });
  }

  private confirmDiscard(post: GroupPost, index: number): void {
    const scope = this.roomScope();
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.queue_remove')),
      message: this.pendingSummary(post, index) + '\n' + localized($r('app.string.pres_send_unconfirmed')),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.queue_remove')), fontColor: $r('app.color.orca_danger'),
        action: () => {
          if (this.alive && !this.busy && scope === this.roomScope()) {
            this.deferred = this.deferred.filter(item => item.messageId !== post.messageId);
            this.saveDraft(this.hostId);
          }
        } }
    });
  }

  private clearDraft(): void {
    this.held = undefined;
    this.draft = '';
    this.contact = undefined;
    this.attachments = [];
    this.attachmentMessage = '';
    this.saveDraft(this.hostId);
  }

  private attachmentFeedback(issue: AttachmentIssue, stale: boolean = false, ui?: UIContext): void {
    traceAttachment(issue, 0, this.attachments.length);
    const message = attachmentNotice(issue);
    if (this.alive && !stale) this.attachmentMessage = message;
    if (issue === 'target' || stale || !this.alive || !this.active || !this.group) {
      try { (ui ?? this.getUIContext()).getPromptAction().showToast({ message }); } catch {}
    }
  }

  private chooseAttachment(images: boolean): void {
    traceAttachment('tap', 0, this.attachments.length);
    const current = this.roomCurrent();
    const ui = this.getUIContext();
    const target = groupAttachmentTarget(this.roomKey(), this.group);
    this.afterAttachmentSheet = () => {
      traceAttachment('sheet-closed', 0, this.attachments.length);
      if (!current() || target !== groupAttachmentTarget(this.roomKey(), this.group)) {
        this.attachmentFeedback('target', true, ui);
        return;
      }
      this.pickAttachments(images);
    };
    this.sheetOpen = false;
  }

  private async pickAttachments(images: boolean): Promise<void> {
    if (!this.composerReady() || !this.active || !groupAcceptsAttachments(this.capabilities, this.group) ||
      !this.livePairing()) {
      this.attachmentFeedback('unavailable');
      return;
    }
    if (this.attachments.length >= MAX_GROUP_DRAFT_ATTACHMENTS) {
      this.attachmentFeedback('limit');
      return;
    }
    const current = this.roomCurrent();
    const scope = this.roomScope();
    const key = this.roomKey();
    const ui = this.getUIContext();
    const target = groupAttachmentTarget(key, this.group);
    const valid = (): boolean => current() && target === groupAttachmentTarget(this.roomKey(), this.group);
    const stale = (): void => this.attachmentFeedback('target', key !== this.roomKey() || !this.ownsRoom() ||
      (scope !== this.roomScope() && this.picking), ui);
    this.picking = true;
    this.attachmentMessage = '';
    this.problem = '';
    try {
      const context = ui.getHostContext() as common.UIAbilityContext;
      traceAttachment('picker-start', 0, this.attachments.length);
      const picked = await pickChatAttachments(context, images, MAX_GROUP_DRAFT_ATTACHMENTS - this.attachments.length);
      traceAttachment('returned', picked.length, this.attachments.length);
      if (!valid()) {
        stale();
      } else if (!picked.length) {
        this.attachmentFeedback('cancelled');
      } else if (this.held || this.busy || !groupAcceptsAttachments(this.capabilities, this.group)) {
        this.attachmentFeedback('unavailable');
      } else {
        const result = selectAttachments(this.attachments, picked, MAX_GROUP_DRAFT_ATTACHMENTS, target);
        this.attachmentMessage = result.notice;
        this.attachments = [...this.attachments, ...result.added];
        if (result.added.length) traceAttachment('queued', result.added.length, this.attachments.length);
        this.saveDraft(this.hostId);
      }
    } catch (_) {
      if (valid()) this.attachmentFeedback('picker-failed');
      else stale();
    } finally {
      if (this.alive && scope === this.roomScope()) {
        this.picking = false;
        if (this.active) this.focusDraft();
      }
    }
  }

  private focusDraft(): void {
    const scope = this.roomScope();
    setTimeout(() => {
      if (this.alive && scope === this.roomScope() && this.composerReady() && !this.editorOpen && !this.sheetOpen) {
        this.getUIContext().getFocusController().requestFocus('group-input-' + this.roomKey());
      }
    }, 50);
  }

  private async send(): Promise<void> {
    const group = this.group;
    if (!group || !this.canSend()) {
      return;
    }
    const room = this.roomCurrent();
    const destination = groupAttachmentTarget(this.roomKey(), group);
    const count = this.attachments.length;
    const hostId = this.hostId;
    const thread = this.thread || undefined;
    let fallback = localized($r('app.string.bg_prepare_failed'));
    this.attachmentMessage = '';
    await this.perform(() => fallback, async () => {
      const rpc = this.service!.rpcFor(hostId);
      const current = (): boolean => room() && (!count || (this.active &&
        groupAcceptsAttachments(this.capabilities, this.group) && this.service!.rpcFor(hostId) === rpc &&
        groupAttachmentTarget(this.roomKey(), this.group) === destination && !this.attachmentsChanged()));
      if (!current()) {
        if (count) this.attachmentFeedback('target');
        return;
      }
      const retry = !!this.held;
      if (!this.held) {
        try {
          if (this.contact) {
            const request = ++this.rosterRequest;
            const roster = await rpc.listBots();
            if (!current() || request !== this.rosterRequest) {
              return;
            }
            this.bots = roster.bots ?? [];
            this.botsReady = roster.botsEnabled !== false && Array.isArray(roster.bots);
            if (!this.botsReady) {
              throw new RpcError('group_contact_changed', 'Unavailable group roster');
            }
          }
          const text = groupPostText(group, this.bots, this.draft, this.contact);
          if (text.length > 100000) {
            fallback = localized($r('app.string.bg_too_long'));
            throw new RpcError('invalid_argument', 'Group message is too long');
          }
          const paths = await uploadGroupAttachments(rpc, group, this.capabilities, this.attachments, current,
            (target: RuntimeRpc, sessionId: string, item: ChatDraftAttachment,
              active: () => boolean): Promise<UploadedChatAttachment> =>
              uploadPickedChatAttachment(target, sessionId, item, active, (received, total) => {
                if (active()) this.attachments = groupTransfer(this.attachments, item.uri, 'uploading',
                  total ? Math.floor(received * 100 / total) : 99);
              }), (uri: string, phase: AttachmentPhase, stored?: UploadedChatAttachment, thumbnail?: string) => {
              if (current()) this.attachments = groupTransfer(this.attachments, uri, phase, 0, stored, thumbnail);
            });
          if (!current()) {
            if (count) this.attachmentFeedback('target', !room());
            return;
          }
          const post = rpc.groups.preparePost(group, thread, text, paths.images, paths.files);
          if (post.text.length > 100000) {
            fallback = localized($r('app.string.bg_attach_too_long'));
            throw new RpcError('invalid_argument', 'Group message is too long');
          }
          this.held = post;
          if (this.pairing && this.attachments.some(item => !!item.thumbnail)) {
            if (!this.previews) this.previews = new GroupImagePreviews();
            this.previews.stage(this.roomScope(), post, this.attachments);
          }
          // Publish the id before the RPC can time out or another page takes over.
          this.saveDraft(hostId);
        } catch (error) {
          if (count && room()) {
            this.interruptGroupUploads();
            this.saveDraft(hostId);
          }
          if (error instanceof RpcError && error.code === 'group_contact_changed') {
            fallback = localized($r('app.string.bg_members_changed'));
          } else if (error instanceof RpcError && error.code === 'group_images_too_large') {
            fallback = localized($r('app.string.bg_images_too_large'));
          } else if ((error as Error).message === 'Chat attachment is too large') {
            fallback = attachmentNotice('too-large');
          }
          throw error as Error;
        }
      }
      fallback = localized($r('app.string.bg_send_unconfirmed'));
      const submitted = this.held!;
      try {
        if (count) traceAttachment('submit', count, count);
        const confirmed = await rpc.groups.send(submitted);
        if (count) traceAttachment(confirmed ? 'confirmed' : 'unconfirmed', count, count);
        if (!confirmed) {
          return;
        }
      } catch (error) {
        if (count) traceAttachment('unconfirmed', count, count);
        if (!retry && current() && groupPostRefused(error as Error)) {
          this.held = undefined;
          this.saveDraft(hostId);
          fallback = localized($r('app.string.bg_send_rejected'));
        }
        throw error as Error;
      }
      if (current()) {
        this.previews?.confirm(this.roomScope(), submitted);
        this.clearDraft();
      }
    });
  }

  private async perform(fallback: string | (() => string), action: () => Promise<void>): Promise<void> {
    if (!this.alive || !this.online || !this.ownsRoom() || !this.roomReady || this.busy || this.editorOpen) {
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
      if (this.alive && scope === this.roomScope()) {
        this.busy = false;
        this.load(false, true);
      }
    }
  }

  private showSheet(sheet: string): void {
    if (this.afterAttachmentSheet) {
      this.afterAttachmentSheet = undefined;
      this.attachmentFeedback('target', true);
    }
    this.sheetBatch++;
    this.sheet = sheet;
    this.sheetOpen = true;
  }

  private sheetOptions(batch: number): SheetOptions {
    return {
      title: { title: this.sheetTitle().trim() || localized($r('app.string.bg_attachments')) },
      height: this.sheet === 'attachments' ? 190 : SheetSize.LARGE,
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.busy && batch === this.sheetBatch) {
          if (this.sheet === 'image') this.clearViewer();
          action.dismiss();
        }
      },
      onDisappear: () => {
        if (this.afterAttachmentSheet && batch === this.sheetBatch) {
          const action = this.afterAttachmentSheet;
          this.afterAttachmentSheet = undefined;
          action();
        }
        if (!this.alive || batch !== this.sheetBatch) {
          return;
        }
        if (this.sheet === 'image') this.clearViewer();
        if (this.sheet === 'contacts') {
          this.focusDraft();
        }
      }
    };
  }

  private groupReads(): ChatImageReads<image.PixelMap> {
    if (!this.cardReads) {
      this.cardReads = new ChatImageReads<image.PixelMap>({
        current: (id: ChatImageIdentity): boolean => !!this.cardMessage(id),
        read: (id: ChatImageIdentity, active: () => boolean) => this.readCard(id, active),
        decode: async (data: string, active: () => boolean): Promise<ChatImageDecoded<image.PixelMap> | undefined> => {
          const decoded = await decodeChatThumbnail(data, active);
          if (!decoded) return undefined;
          return { pixel: decoded.picture, bytes: decoded.bytes, width: decoded.width, height: decoded.height };
        },
        release: (pixel: image.PixelMap): void => { pixel.release().catch(() => {}); },
        maxBytes: 8 * 1024 * 1024
      });
    }
    return this.cardReads;
  }

  private cardMessage(id: ChatImageIdentity): GroupMessage | undefined {
    if (!this.pairing || !this.canPreview() || id.hostId !== this.hostId || id.connectionEpoch !== this.cardEpoch ||
      id.worktreeId !== this.roomScope()) return undefined;
    return this.messages.find(row => JSON.stringify([row.id, row.author.kind, row.author.id]) === id.sessionId &&
      row.groupId === this.group?.id &&
      row.threadId === (this.thread || undefined) && row.images?.some(item => item.path === id.source));
  }

  private async readCard(id: ChatImageIdentity, active: () => boolean): Promise<string | LocalChatPreview> {
    const row = this.cardMessage(id);
    const item = row?.images?.find(file => file.path === id.source);
    if (!row || !item || !active()) return '';
    if (!this.previews) this.previews = new GroupImagePreviews();
    const cache = this.previews;
    const key = cache.key(id.worktreeId, row.id, row.author.kind, item.path);
    if (!key) return '';
    const rpc = this.rpc();
    const remote = async (): Promise<string> => {
      if (!active() || this.rpc() !== rpc) return '';
      const source = await rpc.readImage(item);
      if (!active() || this.rpc() !== rpc || this.cardMessage(id)?.author.kind !== row.author.kind) return '';
      if (this.previews === cache) cache.put(key, { source, pending: false, thumbnail: false });
      return source;
    };
    const hit = cache.get(key);
    if (hit?.thumbnail) return { preview: hit.source, fallback: remote };
    return hit?.source ?? await remote();
  }

  private clearPreviews(): void {
    this.cardEpoch++;
    this.cardReads?.clear();
    this.clearViewer();
  }

  private clearViewer(): void {
    this.previews = undefined;
    for (const item of this.attachments) {
      if (item.thumbnail) item.thumbnail = undefined;
    }
    if (this.sheet === 'image') this.sheetOpen = false;
    this.preview++;
    this.imageMessage = undefined;
    this.imageScope = '';
    this.imageIndex = 0;
    this.imageKey = '';
    this.imagePath = '';
    this.imageTitle = '';
    this.imageSource = '';
    this.imageThumbnail = false;
    this.imageFallback = '';
    this.imageProblem = '';
    this.resetZoom();
  }

  private canPreview(): boolean {
    const current = this.roomCurrent();
    return this.active && current() && this.capabilities.includes('agent-session.attachments.phone.v1');
  }

  private currentAlbum(): boolean {
    const message = this.imageMessage;
    if (!message) return true;
    const row = this.messages.find(item => item.id === message.id);
    return !!row && this.imageScope === this.roomScope() && row.groupId === this.group?.id &&
      row.threadId === (this.thread || undefined) && row.author.kind === message.author.kind &&
      row.author.id === message.author.id &&
      row.images?.length === message.images?.length &&
      !!row.images?.every((image, index) => image.path === message.images?.[index].path);
  }

  private async openImages(selection: GroupImageSelection): Promise<void> {
    const message = selection.message;
    const image = message.images?.[selection.index];
    if (!image || !this.canPreview() || !this.group || message.groupId !== this.group.id ||
      message.threadId !== (this.thread || undefined) ||
      !this.messages.some(row => row.id === message.id && sameGroupMessage(row, message))) return;
    this.imageMessage = message;
    this.imageScope = this.roomScope();
    this.imageIndex = selection.index;
    await this.previewImage(image);
  }

  private async previewImage(image: GroupImage): Promise<void> {
    if (!this.canPreview() || !this.currentAlbum()) return;
    const count = this.imageMessage?.images?.length ?? 1;
    this.preview++;
    this.imagePath = image.path;
    this.imageTitle = (count > 1 ? (this.imageIndex + 1) + ' / ' + count + '  ' : '') + image.name;
    this.imageSource = '';
    this.imageFallback = '';
    this.imageProblem = '';
    this.resetZoom();
    if (!this.imageMessage || !this.sheetOpen || this.sheet !== 'image') this.showSheet('image');
    this.imageKey = '';
    if (this.pairing && this.imageMessage) {
      if (!this.previews) this.previews = new GroupImagePreviews();
      this.imageKey = this.previews.key(this.imageScope, this.imageMessage.id, this.imageMessage.author.kind, image.path);
    }
    const hit = this.previews?.get(this.imageKey);
    this.imageThumbnail = hit?.thumbnail ?? false;
    if (hit) {
      this.imageSource = hit.source;
      return;
    }
    await this.readPreview(image);
  }

  private currentImage(preview: number, path: string): boolean {
    return preview === this.preview && path === this.imagePath && this.sheetOpen && this.sheet === 'image' &&
      this.canPreview() && this.currentAlbum();
  }

  private upgradeThumbnail(): void {
    const image = this.imageMessage?.images?.[this.imageIndex];
    if (!image || !this.imageThumbnail || this.zoom.scale <= MIN_SCALE ||
      !this.currentImage(this.preview, image.path)) return;
    this.imageThumbnail = false;
    this.readPreview(image);
  }

  private async readPreview(image: GroupImage): Promise<void> {
    const current = this.roomCurrent();
    const preview = this.preview;
    try {
      const rpc = this.rpc();
      const source = await rpc.readImage(image);
      if (current() && this.currentImage(preview, image.path) && (!this.imageMessage || rpc === this.rpc())) {
        this.imageFallback = this.imageSource;
        this.previews?.put(this.imageKey, { source, pending: false, thumbnail: false });
        this.imageProblem = '';
        this.imageSource = source;
      }
    } catch (_) {
      if (current() && this.currentImage(preview, image.path)) {
        if (this.imageSource) this.imageThumbnail = true;
        else this.imageProblem = localized($r('app.string.bg_image_preview_failed'));
      }
    }
  }

  private imageDecoded(preview: number, path: string): (size?: GroupImageSize) => void {
    const source = this.imageSource;
    return (size?: GroupImageSize) => {
      if (!size || source !== this.imageSource || !this.currentImage(preview, path)) return;
      this.imageW = size.width;
      this.imageH = size.height;
      this.setZoom(this.zoom.scale, this.zoom.offsetX, this.zoom.offsetY);
    };
  }

  private imageDecodeError(preview: number, path: string): () => void {
    const source = this.imageSource;
    return () => {
      if (source === this.imageSource && this.currentImage(preview, path)) {
        this.previews?.remove(this.imageKey);
        const image = this.imageMessage?.images?.[this.imageIndex];
        if (image && this.imageThumbnail) {
          this.imageThumbnail = false;
          this.imageSource = '';
          this.readPreview(image);
        } else if (this.imageFallback) {
          this.imageSource = this.imageFallback;
          this.imageFallback = '';
          this.imageThumbnail = true;
          this.previews?.put(this.imageKey, { source: this.imageSource, pending: false, thumbnail: true });
        } else {
          this.imageProblem = localized($r('app.string.bg_image_failed'));
        }
      }
    };
  }

  private onImageSourceChanged(): void {
    if (!this.imageSource) this.resetZoom();
  }

  private resetZoom(): void {
    this.swipeStart = -1;
    this.panStart = undefined;
    this.pinchStart = undefined;
    this.imageW = 0;
    this.imageH = 0;
    this.zoom = { scale: 1, offsetX: 0, offsetY: 0 };
  }

  private setZoom(scale: number, x: number, y: number): void {
    const offset = clampPanOffset(x, y, scale, this.viewportW, this.viewportH, this.imageW, this.imageH);
    this.zoom = { scale, offsetX: offset.offsetX, offsetY: offset.offsetY };
  }

  private resizeViewport(size: SizeOptions): void {
    this.viewportW = Number(size.width);
    this.viewportH = Number(size.height);
    this.setZoom(this.zoom.scale, this.zoom.offsetX, this.zoom.offsetY);
  }

  private doubleTap(event: GestureEvent): void {
    const finger = event.fingerList.find((value: FingerInfo) => !!value);
    const next = doubleTapZoom(this.zoom.scale, finger?.localX ?? this.viewportW / 2,
      finger?.localY ?? this.viewportH / 2, this.viewportW, this.viewportH, this.imageW, this.imageH);
    const reduced = AppStorage.get<boolean>(REDUCED_EFFECTS_STORAGE_KEY) ?? false;
    this.getUIContext().animateTo(motionAnimateParam(DISCLOSURE_MS, reduced), () => {
      this.zoom = next;
    });
    this.upgradeThumbnail();
  }

  private beginPinch(event: GestureEvent): void {
    this.swipeStart = -1;
    this.panStart = undefined;
    this.pinchStart = this.zoom;
    this.pinchX = event.pinchCenterX - this.viewportW / 2;
    this.pinchY = event.pinchCenterY - this.viewportH / 2;
    this.updatePinch(event);
  }

  private updatePinch(event: GestureEvent): void {
    const start = this.pinchStart;
    if (!start) return;
    const next = pinchZoom(start.scale, start.offsetX, start.offsetY, event.scale, this.pinchX, this.pinchY,
      event.pinchCenterX - this.viewportW / 2, event.pinchCenterY - this.viewportH / 2);
    this.setZoom(next.scale, next.offsetX, next.offsetY);
  }

  private judgeGesture(info: GestureInfo): GestureJudgeResult {
    if (info.type === GestureControl.GestureType.PAN_GESTURE) {
      const paging = info.tag === 'group-page';
      if (this.pinchStart || (paging ? !this.canPage() : this.zoom.scale <= MIN_SCALE)) return GestureJudgeResult.REJECT;
    }
    return GestureJudgeResult.CONTINUE;
  }

  private canPage(): boolean {
    return !this.pinchStart && this.zoom.scale === MIN_SCALE && (this.imageMessage?.images?.length ?? 0) > 1;
  }

  private beginSwipe(): void {
    this.swipeStart = this.canPage() ? this.preview : -1;
  }

  private async endSwipe(event: GestureEvent): Promise<void> {
    const start = this.swipeStart;
    this.swipeStart = -1;
    if (start !== this.preview || !this.canPage() || Math.abs(event.offsetX) < 36 ||
      Math.abs(event.offsetX) <= Math.abs(event.offsetY) || !this.currentImage(start, this.imagePath)) return;
    const next = this.imageIndex + (event.offsetX < 0 ? 1 : -1);
    const image = this.imageMessage?.images?.[next];
    if (!image) return;
    this.imageIndex = next;
    await this.previewImage(image);
  }

  private updatePan(event: GestureEvent): void {
    const start = this.panStart;
    if (!start || this.pinchStart || this.zoom.scale <= MIN_SCALE) return;
    this.setZoom(start.scale, start.offsetX + event.offsetX, start.offsetY + event.offsetY);
  }

  private answer(prompt: GroupPrompt, option?: string, answers?: QuestionAnswer[]): void {
    const feed = this.promptFeed;
    if (this.roomReady && feed) {
      this.perform(localized($r('app.string.bg_answer_unconfirmed')),
        async () => feed.respond(prompt, option, answers));
    }
  }

  private setThreadClosed(id: string, closed: boolean): void {
    if (!this.alive || !this.online || !this.ownsRoom() || this.busy || this.picking || !id ||
      !this.sheetOpen || this.sheet !== 'topics' || !this.group?.threads?.some(topic => topic.id === id)) return;
    const host = this.hostId;
    const group = this.group;
    const failed = (): void => {
      if (this.alive && this.hostId === host && this.group?.id === group.id) {
        this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.parity_bot_thread_error')) });
      }
    };
    try {
      if (!this.closedStore) {
        failed();
        return;
      }
      this.closedIds = this.closedStore.setClosed(host, group.id, id, closed, failed);
    } catch {
      failed();
      return;
    }
    if (closed && this.thread === id) this.pick(group);
    if (!closed) this.pick(group, id);
  }

  private newThread(): void {
    const groupId = this.group?.id ?? '';
    if (groupId && !this.picking) {
      const scope = this.roomScope();
      this.perform(localized($r('app.string.bg_new_topic_failed')), async () => {
        const created = await this.rpc().newThread(groupId);
        if (this.alive && scope === this.roomScope()) {
          this.onGroupChanged?.(this.hostId, groupId);
          this.pick(created.group, created.threadId);
        }
      });
    }
  }

  private stop(): void {
    if (this.workingCount === 0 || this.picking) return;
    const groupId = this.group?.id ?? '';
    if (groupId) {
      this.perform(localized($r('app.string.bg_stop_partial')), async () => this.rpc().stop(groupId, this.thread || undefined));
    }
  }

  private remove(): void {
    const group = this.group;
    if (group && this.online && this.roomReady && !this.busy) {
      const scope = this.roomScope();
      this.getUIContext().showAlertDialog({
        title: localized($r('app.string.bg_delete_all')), message: group.name,
        primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
        secondaryButton: { value: localized($r('app.string.action_delete')), fontColor: $r('app.color.orca_danger'), action: () => {
          if (!this.alive || scope !== this.roomScope()) {
            return;
          }
          this.perform(localized($r('app.string.bg_delete_failed')), async () => {
            await this.rpc().remove(group.id);
            if (this.alive && scope === this.roomScope()) {
              this.onGroupChanged?.(this.hostId, group.id);
              if (!this.routeInvalidated && (this.entryMode === 'room' || this.entryMode === 'create')) {
                this.onSelection('');
                this.exitPage();
              } else {
                this.groups = this.groups.filter(row => row.id !== group.id);
                this.pick();
              }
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
      this.saveDraft(this.hostId);
      this.mentionCaret = -1;
      const scope = this.roomScope();
      setTimeout(() => {
        if (this.alive && scope === this.roomScope() && this.draft === next) {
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
    return this.group ? groupContacts(this.group, this.bots,
      localized($r('app.string.bg_unnamed')), localized($r('app.string.bg_other_computer'))) : [];
  }

  private contactBot(contact: GroupContact): DesktopBot | undefined {
    return this.bots.find(bot => bot.name === contact.name);
  }

  private contactAvatar(contact: GroupContact): DesktopBot {
    return this.bots.find(bot => bot.name === contact.name) ?? { id: contact.key, name: contact.name };
  }

  private back(): void {
    if (this.exiting || this.busy || this.cancellingEdit) {
      return;
    }
    if (this.editorOpen) {
      this.cancelEdit();
    } else if (this.sheetOpen) {
      if (this.sheet === 'image') this.clearViewer();
      this.sheetOpen = false;
    } else if (this.group && (this.routeInvalidated || (this.entryMode !== 'room' && this.entryMode !== 'create'))) {
      this.pick();
    } else {
      this.exitPage();
    }
  }

  @Builder
  private editor() {
    BotGroupEditor({ hostId: this.hostId, hostName: this.hostName, service: this.service,
      group: this.editing, bots: this.bots, name: $editName, members: $members, busy: this.busy,
      online: this.online, ready: this.botsReady, problem: this.editProblem, review: this.review,
      createUnknown: this.createUnknown,
      cancel: () => this.cancelEdit(), submit: () => this.save(), retry: () => this.refreshEdit(),
      reviewed: () => this.review = false })
  }

  @Builder
  contactSheet() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.contact) {
          GroupedCard({ onSheet: true }) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 10 }) {
                UiIcon({ glyph: $r('app.media.ui_x'), iconSize: 18, tint: $r('app.color.orca_accent') })
                Text(localized($r('app.string.bg_clear_mentions'))).fontSize(15)
                  .fontColor($r('app.color.orca_accent')).layoutWeight(1)
              }.width('100%').alignItems(VerticalAlign.Center)
            }.width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
              .padding({ left: 14, right: 12, top: 6, bottom: 6 }).backgroundColor(Color.Transparent)
              .enabled(this.composerReady()).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                this.contact = undefined;
                this.saveDraft(this.hostId);
                this.sheetOpen = false;
              })
          }
        }
        if (this.contacts().length) {
          GroupedCard({ onSheet: true }) {
            ForEach(this.contacts(), (contact: GroupContact, index: number) => {
              if (index > 0) {
                GroupedDivider({ insetStart: 54 })
              }
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  if (this.contactBot(contact) !== undefined) {
                    BotAvatar({ bot: this.contactAvatar(contact), hostId: this.hostId, avatarSize: 32, service: this.service })
                  } else {
                    Stack({ alignContent: Alignment.Center }) {
                      UiIcon({ glyph: $r('app.media.nav_bots'), iconSize: 18, tint: $r('app.color.orca_muted') })
                    }.width(32).height(32).borderRadius(RADIUS.tile)
                      .backgroundColor($r('app.color.orca_raised')).flexShrink(0)
                  }
                  Column({ space: 2 }) {
                    Text(contact.name).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (contact.computer || !contact.mentionable) {
                      Text(contact.computer || this.hostName).fontSize(13)
                        .fontColor($r('app.color.orca_secondary')).maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Stack() {
                    if (this.contact?.key === contact.key) {
                      SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18)
                        .fontColor([$r('app.color.orca_accent')])
                    }
                  }.width(24).height(24)
                }.width('100%').alignItems(VerticalAlign.Center)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                .enabled(this.composerReady() && this.botsReady && contact.mentionable)
                .opacity(this.composerReady() && this.botsReady && contact.mentionable ? 1 : 0.5)
                .accessibilityText(contact.name + (contact.computer ? ' · ' + contact.computer : '') +
                  (this.contact?.key === contact.key ? ' · ' + localized($r('app.string.bg_selected')) : ''))
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .onClick(() => {
                  this.contact = contact;
                  this.saveDraft(this.hostId);
                  this.sheetOpen = false;
                })
            }, (contact: GroupContact) => contact.key + ':' + contact.name)
          }
        }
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
        if (this.prompts.length > 1) {
          GroupedCard({ onSheet: true }) {
            ForEach(this.prompts, (prompt: GroupPrompt, index: number) => {
              if (index > 0) {
                GroupedDivider({ insetStart: 14 })
              }
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(this.botName(prompt.botId)).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(prompt.item.body.kind === 'approval' ?
                      localized($r('app.string.bg_approval_suffix')) :
                      localized($r('app.string.bg_question_suffix')))
                      .fontSize(13).fontColor($r('app.color.orca_secondary')).maxLines(1)
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  if (prompt.key === this.promptKey) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18)
                      .fontColor([$r('app.color.orca_accent')])
                  }
                }.width('100%').alignItems(VerticalAlign.Center)
              }.width('100%').constraintSize({ minHeight: 44 })
                .border({ width: 1, color: Color.Transparent })
                .borderRadius(RADIUS.control).focusBox(actionFocus())
                .accessibilityDescription(prompt.key === this.promptKey ? localized($r('app.string.bg_selected')) :
                  localized($r('app.string.bg_not_selected')))
                .backgroundColor(prompt.key === this.promptKey ?
                  $r('app.color.orca_list_selected') : Color.Transparent)
                .fontColor($r('app.color.orca_ink')).enabled(!this.busy)
                .hoverEffect(HoverEffect.Highlight)
                .onClick(() => this.promptKey = prompt.key)
            }, (prompt: GroupPrompt) => prompt.key)
          }
        }
        ForEach(this.prompts.filter(prompt => prompt.key === this.promptKey).slice(0, 1), (prompt: GroupPrompt) => {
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
        // A duplicate path can yield an identical data URL. Give each page its own decode callbacks.
        ForEach([this.preview], (_generation: number) => {
          Stack() {
            Image(this.imageSource).objectFit(ImageFit.Contain).width('100%').height('100%')
              .draggable(false).hitTestBehavior(HitTestMode.None)
              .accessibilityText(this.imageTitle).onError(this.imageDecodeError(this.preview, this.imagePath))
              .onComplete(this.imageDecoded(this.preview, this.imagePath))
              .scale({ x: this.zoom.scale, y: this.zoom.scale })
              .translate({ x: this.zoom.offsetX, y: this.zoom.offsetY })
          }.width('100%').layoutWeight(1).clip(true)
          .onSizeChange((_, size) => this.resizeViewport(size))
          .priorityGesture(GestureGroup(GestureMode.Parallel,
            TapGesture({ count: 2 }).onAction((event: GestureEvent) => this.doubleTap(event)),
            PinchGesture({ fingers: 2, distance: 1 })
              .onActionStart((event: GestureEvent) => this.beginPinch(event))
              .onActionUpdate((event: GestureEvent) => this.updatePinch(event))
              .onActionEnd(() => {
                this.pinchStart = undefined;
                this.upgradeThumbnail();
              })
              .onActionCancel(() => this.pinchStart = undefined),
            PanGesture({ fingers: 1, direction: PanDirection.All, distance: 5 })
              .onActionStart((event: GestureEvent) => {
                this.panStart = this.zoom;
                this.updatePan(event);
              })
              .onActionUpdate((event: GestureEvent) => this.updatePan(event))
              .onActionEnd(() => this.panStart = undefined)
              .onActionCancel(() => this.panStart = undefined)
          ))
          .onGestureJudgeBegin((info: GestureInfo) => this.judgeGesture(info))
        }, (generation: number) => generation.toString())
      } else {
        Notice({ title: localized($r('app.string.bg_reading_image')) })
      }
    }.width('100%').height('100%').padding(16)
      .gesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 12 }).tag('group-page')
        .onActionStart(() => this.beginSwipe())
        .onActionEnd((event: GestureEvent) => this.endSwipe(event))
        .onActionCancel(() => this.swipeStart = -1))
      .onGestureJudgeBegin((info: GestureInfo) => this.judgeGesture(info))
  }

  @Builder
  attachmentSheet() {
    Column() {
      GroupedCard({ onSheet: true }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 10 }) {
            UiIcon({ glyph: $r('app.media.ui_layers'), iconSize: 19, tint: $r('app.color.orca_muted') })
            Text(localized($r('app.string.bg_choose_image'))).fontSize(15)
              .fontColor($r('app.color.orca_ink')).layoutWeight(1)
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 12, top: 6, bottom: 6 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .enabled(this.composerReady()).opacity(this.composerReady() ? 1 : 0.5)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.chooseAttachment(true))
        GroupedDivider({ insetStart: 44 })
        Button({ type: ButtonType.Normal }) {
          Row({ space: 10 }) {
            UiIcon({ glyph: $r('app.media.ui_file_text'), iconSize: 19, tint: $r('app.color.orca_muted') })
            Text(localized($r('app.string.bg_choose_file'))).fontSize(15)
              .fontColor($r('app.color.orca_ink')).layoutWeight(1)
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 12, top: 6, bottom: 6 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .enabled(this.composerReady()).opacity(this.composerReady() ? 1 : 0.5)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.chooseAttachment(false))
      }
    }.width('100%').padding(16)
  }

  private sheetTitle(): string {
    switch (this.sheet) {
      case 'topics': return localized($r('app.string.bg_topics'));
      case 'contacts': return localized($r('app.string.bg_contacts'));
      case 'prompts': return localized($r('app.string.bg_prompts'));
      case 'image': return this.imageTitle;
      case 'attachments': return localized($r('app.string.bg_attachments'));
      default: return '';
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet === 'topics') {
      this.topicSheet()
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

  private topics(): TopicChoice[] {
    return this.group ? topicChoices(this.group, localized($r('app.string.bg_main_topic')),
      localized($r('app.string.bg_new_topic'))) : [];
  }

  private visibleTopics(closed: boolean = false): TopicChoice[] {
    return this.topics().filter(topic => (topic.id !== '' && topic.id !== this.thread &&
      this.closedIds.includes(topic.id)) === closed);
  }

  private currentTopic(): string {
    const choice = this.topics().find(topic => topic.id === this.thread);
    return choice ? choice.name + (choice.suffix ? ' · ' + choice.suffix : '') : this.thread;
  }

  @Builder
  private topicSheet() {
    Scroll() {
      Column({ space: 6 }) {
        ForEach(this.visibleTopics(), (topic: TopicChoice) => {
          Row({ space: 4 }) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 8 }) {
                Text(topic.name).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor($r('app.color.orca_ink'))
                if (topic.suffix) {
                  Text(topic.suffix).fontSize(13).fontColor($r('app.color.orca_secondary'))
                }
                Stack() {
                  if (topic.id === this.thread) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.orca_accent')])
                  }
                }.width(24).height(24)
              }.width('100%')
            }.layoutWeight(1).constraintSize({ minHeight: 48 }).padding(10)
              .backgroundColor(topic.id === this.thread ? $r('app.color.orca_list_selected') : Color.Transparent)
              .borderRadius(RADIUS.control).accessibilityText(topic.name + ' ' + topic.suffix + ' · ' + (topic.id === this.thread ?
                localized($r('app.string.bg_selected')) : localized($r('app.string.bg_not_selected'))))
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).enabled(this.online && !this.busy && !this.picking)
              .onClick(() => {
                this.sheetOpen = false;
                if (topic.id !== this.thread) {
                  this.pick(this.group, topic.id);
                }
              })
            if (topic.id) {
              Button($r('app.string.parity_bot_close'), { type: ButtonType.Normal })
                .height(44).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
                .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_secondary'))
                .accessibilityText(localized($r('app.string.parity_bot_close')) + ' ' + topic.name + ' ' + topic.suffix)
                .enabled(this.online && !this.busy && !this.picking).focusBox(actionFocus())
                .hoverEffect(HoverEffect.Highlight)
                .onClick(() => this.setThreadClosed(topic.id, true))
            }
          }.width('100%')
        }, (topic: TopicChoice) => JSON.stringify([topic.id, topic.name, topic.suffix]))
        if (this.visibleTopics(true).length) {
          Text($r('app.string.parity_bot_closed')).width('100%').padding(10)
            .fontSize(14).fontColor($r('app.color.orca_secondary'))
        }
        ForEach(this.visibleTopics(true), (topic: TopicChoice) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 8 }) {
              Text(topic.name + ' ' + topic.suffix).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor($r('app.color.orca_secondary'))
              Text($r('app.string.parity_bot_reopen')).fontColor($r('app.color.orca_accent'))
            }.width('100%')
          }.width('100%').constraintSize({ minHeight: 48 }).padding(10).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).focusBox(actionFocus()).enabled(this.online && !this.busy && !this.picking)
            .onClick(() => this.setThreadClosed(topic.id, false))
        }, (topic: TopicChoice) => JSON.stringify([topic.id, topic.name, topic.suffix]))
      }.width('100%').padding(14)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  private groupMenu() {
    Menu() {
      MenuItemGroup() {
        MenuItem({ content: localized($r('app.string.parity_bot_new_thread')) })
          .enabled(this.online && this.roomReady && !this.busy && !this.picking).onClick(() => this.newThread())
        if (this.visibleTopics(true).length) {
          MenuItem({ content: localized($r('app.string.parity_bot_closed')) })
            .enabled(this.online && !this.busy && !this.picking).onClick(() => this.showSheet('topics'))
        }
        MenuItem({ content: localized($r('app.string.bg_manage')) })
          .enabled(this.online && this.roomReady && !this.busy && !this.picking)
          .onClick(() => this.beginEdit(this.group))
        MenuItem({ content: this.syncProblem ? localized($r('app.string.action_retry')) : localized($r('app.string.bg_refresh')) })
          .enabled(this.online && !this.busy && !this.loading && !this.picking)
          .onClick(() => this.refresh())
      }
      MenuItemGroup() {
        MenuItem({ content: localized($r('app.string.bg_delete_all')) }).contentFontColor($r('app.color.orca_danger'))
          .enabled(this.online && this.roomReady && !this.busy && !this.picking).onClick(() => this.remove())
      }
    }
  }

  private memberCount(group: BotGroup): string {
    return localizedArgs($r('app.string.bg_member_count'), group.members.length + (group.remoteMembers?.length ?? 0));
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')),
        action: () => this.back() })
      if (this.group) {
        BotGroupFaces({ hostId: this.hostId, members: groupPortrait(this.hostId, this.group, this.bots).members,
          faceSize: 24, service: this.service })
        Column({ space: 2 }) {
          Text(this.group.name).fontSize(17).fontWeight(FontWeight.Medium).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.orca_ink'))
          Text(this.workingCount ? localizedArgs($r('app.string.bot_working_count'), this.workingCount) :
            this.memberCount(this.group)).fontSize(12).fontColor($r('app.color.orca_secondary')).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 21, tint: $r('app.color.orca_ink') })
        }.width(44).height(44).borderRadius(RADIUS.floating).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(localized($r('app.string.chat_more_actions'))).bindMenu(this.groupMenu())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      } else {
        Text($r('app.string.bg_title')).fontSize(18).fontWeight(FontWeight.Medium).layoutWeight(1).maxLines(1)
          .fontColor($r('app.color.orca_ink')).textOverflow({ overflow: TextOverflow.Ellipsis })
        IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.bg_refresh')),
          available: this.online && !this.busy && !this.loading, action: () => this.refresh() })
        if (!this.directId) {
          IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bot_create_group')), solid: true,
            available: this.online && !this.busy, action: () => this.beginEdit() })
        }
      }
    }.width('100%').padding({ left: 4, right: 8, top: 4, bottom: 4 })
  }

  @Builder
  private topicBar() {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          UiIcon({ glyph: this.thread ? $r('app.media.ui_message_square') : $r('app.media.ui_users_round'),
            iconSize: 18, tint: $r('app.color.orca_secondary') })
          Text(this.currentTopic()).layoutWeight(1).fontSize(15).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          UiIcon({ glyph: $r('app.media.ui_chevron_down'), iconSize: 14, tint: $r('app.color.orca_secondary') })
        }.width('100%')
      }.layoutWeight(1).constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).padding(8)
        .accessibilityText(this.currentTopic())
        .enabled(this.online && !this.busy && !this.picking).onClick(() => this.showSheet('topics'))
        .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      Button(this.visibleTopics().length.toString(), { type: ButtonType.Normal })
        .height(44).constraintSize({ minWidth: 44 }).borderRadius(RADIUS.control).fontSize(14)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_secondary'))
        .accessibilityText(localizedArgs($r('app.string.bg_open_count'), this.visibleTopics().length))
        .enabled(this.online && !this.busy && !this.picking).onClick(() => this.showSheet('topics'))
        .focusBox(actionFocus())
      IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bg_new_thread')),
        available: this.online && this.roomReady && !this.busy && !this.picking, action: () => this.newThread() })
    }.width('100%').padding({ left: 8, right: 8 })
  }

  @Builder
  private extras() {
    if (this.prompts.length) {
      Button(localizedArgs($r('app.string.bg_prompts_count'), this.prompts.length), { type: ButtonType.Normal })
        .height(44).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
        .backgroundColor($r('app.color.orca_soft_accent')).fontColor($r('app.color.orca_accent')).fontSize(13)
        .enabled(this.online && this.roomReady && !this.busy).focusBox(actionFocus())
        .hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.showSheet('prompts'))
    }
    if (this.deferred.length) {
      GroupedCard({ onSheet: true }) {
        ForEach(this.deferred, (post: GroupPost, index: number) => {
          if (index > 0) {
            GroupedDivider({ insetStart: 12 })
          }
          Column({ space: 8 }) {
            Text(this.pendingSummary(post, index)).width('100%')
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).fontSize(13)
              .fontColor($r('app.color.orca_secondary')).copyOption(CopyOptions.LocalDevice)
            Row({ space: 6 }) {
              Button({ type: ButtonType.Normal }) {
                Text(localized($r('app.string.bg_check'))).fontSize(13).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_accent'))
              }.constraintSize({ minHeight: 40 }).layoutWeight(1).padding({ left: 8, right: 8 })
                .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_soft_accent'))
                .enabled(this.online && !this.loading && !this.busy)
                .opacity(this.online && !this.loading && !this.busy ? 1 : 0.5)
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .onClick(() => this.refresh())
              Button({ type: ButtonType.Normal }) {
                Text(localized($r('app.string.retry_with_original'))).fontSize(13).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_accent')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.constraintSize({ minHeight: 40 }).layoutWeight(1.4).padding({ left: 8, right: 8 })
                .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                .enabled(this.canRetryDeferred(post)).opacity(this.canRetryDeferred(post) ? 1 : 0.5)
                .accessibilityText(localized($r('app.string.retry_with_original')))
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .onClick(() => this.retryDeferred(post))
              Button({ type: ButtonType.Normal }) {
                UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 18, tint: $r('app.color.orca_muted') })
              }.width(40).height(40).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                .enabled(!this.busy).accessibilityText(localized($r('app.string.chat_more_actions')))
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .bindMenu([
                  { value: localized($r('app.string.queue_remove')), action: () => this.confirmDiscard(post, index) }
                ])
            }.width('100%').alignItems(VerticalAlign.Center)
          }.width('100%').padding({ left: 12, right: 8, top: 10, bottom: 10 }).alignItems(HorizontalAlign.Start)
        }, (post: GroupPost, index: number) => JSON.stringify([post.messageId, index]))
      }
    }
    if (this.held && !this.busy) {
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          UiIcon({ glyph: $r('app.media.ui_info'), iconSize: 15, tint: $r('app.color.orca_status_working') })
          Text($r('app.string.bg_send_unconfirmed')).fontSize(13).fontColor($r('app.color.orca_secondary'))
            .layoutWeight(1).maxLines(2)
        }.width('100%').alignItems(VerticalAlign.Center)
        Row({ space: 6 }) {
          Button({ type: ButtonType.Normal }) {
            Text(localized($r('app.string.bg_check'))).fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_accent'))
          }.constraintSize({ minHeight: 40 }).layoutWeight(1).padding({ left: 8, right: 8 })
            .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_soft_accent'))
            .enabled(this.online && !this.loading)
            .opacity(this.online && !this.loading ? 1 : 0.5)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .onClick(() => this.refresh())
          Button({ type: ButtonType.Normal }) {
            Text(localized($r('app.string.retry_with_original'))).fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_accent')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.constraintSize({ minHeight: 40 }).layoutWeight(1.4).padding({ left: 8, right: 8 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .enabled(this.canSend() && !this.loading)
            .opacity(this.canSend() && !this.loading ? 1 : 0.5)
            .accessibilityText(localized($r('app.string.retry_with_original')))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .onClick(() => this.send())
        }.width('100%').alignItems(VerticalAlign.Center)
        Button({ type: ButtonType.Normal }) {
          Text(localized($r('app.string.bg_keep_pending'))).fontSize(13)
            .fontColor($r('app.color.orca_accent')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').constraintSize({ minHeight: 40 }).padding({ left: 8, right: 8 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .enabled(!this.picking).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.deferHeld())
      }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 8 })
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
        .borderRadius(RADIUS.control).alignItems(HorizontalAlign.Start)
    }
    this.contactCompletions()
  }

  @Builder
  private composer() {
    if (this.attachments.length) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.attachments.map(item => item.uri), (uri: string) => {
            AttachmentChip({ item: this.attachments.find(item => item.uri === uri)!, showRetry: false,
              canRemove: this.removable(), onRemove: (key: string) => this.removeAttachment(key) })
          }, (uri: string) => uri)
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(40).align(Alignment.Start)
      if (this.group?.remoteMembers?.length) {
        Text($r('app.string.bg_attachment_hint')).fontSize(12).width('100%').fontColor($r('app.color.orca_secondary'))
      }
    }
    if (this.attachmentsChanged()) {
      Text(attachmentNotice('target')).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
    } else if (this.attachmentMessage || (this.problem && !this.held)) {
      Text(this.attachmentMessage || this.problem).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
    } else if (this.attachments.length && this.roomReady && !groupAcceptsAttachments(this.capabilities, this.group)) {
      Text(attachmentNotice('unavailable')).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
    }
    Scroll() {
      Column({ space: 4 }) {
        this.extras()
        Row({ space: 6 }) {
          if (groupAcceptsAttachments(this.capabilities, this.group)) {
            IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bg_add_attachment')),
              available: this.composerReady(), action: () => {
                if (this.attachments.length >= MAX_GROUP_DRAFT_ATTACHMENTS) this.attachmentFeedback('limit');
                else this.showSheet('attachments');
              } })
          }
          TextArea({ text: this.draft, placeholder: localized($r('app.string.bg_input_placeholder')), controller: this.groupInput })
            .barState(BarState.Off).id('group-input-' + this.roomKey()).maxLength(100000).borderRadius(RADIUS.control)
            .constraintSize({ minHeight: 46, maxHeight: 120 }).layoutWeight(1).enabled(this.composerReady())
            .onChange(text => {
              this.mentionCaret = editBotMentions(this.draft, text).caret;
              this.draft = text;
              this.saveDraft(this.hostId);
            })
          if (!this.held) {
            IconButton({ glyph: $r('app.media.ui_arrow_up'), label: localized($r('app.string.composer_send')), solid: true,
              available: this.canSend(), action: () => this.send() })
          }
        }.width('100%')
        Row({ space: 4 }) {
          Button(this.contact ? '@' + this.contact.name : localized($r('app.string.bg_mention')), { type: ButtonType.Normal })
            .constraintSize({ maxWidth: '46%', minHeight: 44 }).borderRadius(RADIUS.control).padding(6)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).fontSize(13)
            .enabled(this.composerReady() && this.botsReady).focusBox(actionFocus()).onClick(() => this.showSheet('contacts'))
          Blank()
          if (this.workingCount !== 0) {
            Button(localized($r('app.string.bg_stop_room')), { type: ButtonType.Normal })
              .constraintSize({ maxWidth: '52%', minHeight: 44 }).borderRadius(RADIUS.control).padding(6)
              .backgroundColor(Color.Transparent).fontColor(this.workingCount ?
                  $r('app.color.orca_danger') : $r('app.color.orca_secondary')).fontSize(13)
              .enabled(this.online && this.roomReady && !this.busy && !this.picking).focusBox(actionFocus()).onClick(() => this.stop())
          }
        }.width('100%')
      }.width('100%').padding({ left: 10, right: 10, top: 10, bottom: 4 })
    }.width('100%').constraintSize({ maxHeight: '50%' }).scrollBar(BarState.Off)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 1, color: $r('app.color.orca_composer_border') }).borderRadius(RADIUS.floating).clip(true)
      .margin({ top: 6, bottom: 8 + this.roomBottom() })
  }

  private roomBottom(): number {
    return this.group && !this.keyboardVisible && Number.isFinite(this.gestureBottom) ? Math.max(0, this.gestureBottom) : 0;
  }

  @Builder
  private groupChat() {
    if (this.visibleTopics().length > 1) {
      this.topicBar()
    }
    if (!this.roomLoaded && this.loading) {
      Column() {
        LoadingSkeleton({ chat: true, label: localized($r('app.string.bg_loading')) })
      }.layoutWeight(1).width('100%')
    } else if (this.group) {
      BotGroupTranscript({ service: this.service, hostId: this.hostId, hostName: this.hostName, group: this.group,
        threadTitle: this.thread ? this.currentTopic() : '',
        bots: this.bots, messages: this.messages, ready: this.roomReady, hasEarlier: this.hasEarlier,
        canRead: this.online && this.roomReady && !this.loading && !this.busy, earlier: () => this.load(true),
        cardScope: this.roomScope(), cardEpoch: this.cardEpoch, cardReads: this.groupReads(),
        previewEnabled: this.active && this.online && this.roomReady && this.capabilities.includes('agent-session.attachments.phone.v1'),
        preview: (image: GroupImageSelection) => this.openImages(image) }).layoutWeight(1).width('100%')
    }
    this.composer()
  }

  @Builder
  private groupRow(group: BotGroup) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        BotGroupFaces({ hostId: this.hostId, members: groupPortrait(this.hostId, group, this.bots).members,
          faceSize: 40, service: this.service })
        Column({ space: 3 }) {
          Text(group.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.hostName + ' · ' + this.memberCount(group)).fontSize(13).fontColor($r('app.color.orca_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_secondary') })
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 64 }).padding(12).borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).enabled(this.online && !this.busy).onClick(() => this.pick(group))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .bindContextMenu(homePinMenu(homePinKey(this.hostId, 'group', group.id),
        this.pins.keys.includes(homePinKey(this.hostId, 'group', group.id)), this.getUIContext()), ResponseType.LongPress)
  }

  @Builder
  private groupList() {
    Scroll() {
      Column() {
        if (this.groups.length) {
          GroupedCard() {
            ForEach(this.groups, (group: BotGroup, index: number) => {
              if (index > 0) {
                GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
              }
              this.groupRow(group)
            }, (group: BotGroup, index: number) => JSON.stringify([index === 0,
              groupPortrait(this.hostId, group, this.bots).version]))
          }
        } else if (!this.listed && (this.loading || this.createPending)) {
          LoadingSkeleton({ label: localized($r('app.string.bg_loading')) })
        } else if (this.listed && this.online && !this.syncProblem) {
          Notice({ title: localized($r('app.string.bg_empty')), action: localized($r('app.string.bot_create_group')),
            onAction: () => this.beginEdit() })
        }
      }.width('100%').padding(8)
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
  }

  build() {
    Column() {
      Column() {
        this.header()
        if (!this.online || this.syncProblem) {
          Notice({ title: this.online ? this.syncProblem : localized($r('app.string.bg_offline')),
            action: this.online && !this.loading && !this.busy ? localized($r('app.string.action_retry')) : '',
            onAction: () => this.refresh() })
        }
        if (this.group) {
          this.groupChat()
        } else {
          this.groupList()
        }
      }.width('100%').height('100%').constraintSize({ maxWidth: 760 }).padding({ left: 6, right: 6 })
        .onAppear(() => this.editorHostReady())
        .bindSheet($$this.editorOpen, this.editor(), { height: SheetSize.LARGE, showClose: false,
          backgroundColor: $r('app.color.orca_sheet_surface'),
          onWillDismiss: (action: DismissSheetAction) => this.cancelEdit(action),
          onDisappear: () => this.editorDismissed() })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Center)
      .backgroundColor(this.group ? $r('app.color.orca_chat_canvas') : $r('app.color.orca_grouped'))
      .onKeyEvent((event: KeyEvent) => {
        if (event.type === KeyType.Down && event.keyCode === KeyCode.KEYCODE_ESCAPE) {
          this.back();
          event.stopPropagation();
        }
      })
      .bindSheet($$this.sheetOpen, this.sheetContent(), this.sheetOptions(this.sheetBatch))
  }
}
