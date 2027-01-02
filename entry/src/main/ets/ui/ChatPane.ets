import { LengthMetrics } from '@kit.ArkUI';
import { ReadingAnchor, capturePosition } from './models/ReadingAnchor';
import { pairingScope, snapshots } from '../storage/EncryptedSnapshotCache';
import { attachmentTiming, AttachmentStage, RecoveryStage } from '../session/RecoveryMetrics';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { OrcaClientService } from '../app/OrcaClientService';
import {
  CHAT_ATTACHMENT_MAX_BYTES, ChatEvent, ChatHistory, ChatItem, ChatSendParams, DesktopBot, RuntimeRpc
} from '../rpc/RuntimeRpc';
import { BOTS_MOBILE } from '../rpc/BotRpc';
import { ChatMediaSheet, decodeChatThumbnail } from './ChatMediaSheet';
import {
  ChatImageDecoded, ChatImageIdentity, ChatImageReads, chatImageWorktreeId, immutableChatAttachment, LocalChatPreview,
  readScopedChatImage
} from './models/ChatImageReads';
import { attachmentRpc } from './models/AttachmentDelivery';
import { PendingRewindNotice, RewindConfirmation } from './ChatRewindPanel';
import { canReleaseRewind, restoreRewindDraft } from './models/ChatRewind';
import {
  AsyncChoice, AsyncQuestion, currentAsyncQuestion, questionReply, CHAT_MCP, CHAT_STATUS_FEED, ChatStatus, GoalChange, McpOperation, McpResult, McpServer,
  MODEL_CATALOG, MODEL_EFFORTS, MODEL_PROGRESS, MODEL_SAVED, ModelCatalogParams, ModelCatalogResult,
  PHONE_REWIND, PHONE_THREAD_GOAL, REWIND_FILES, SKIP_ASYNC_QUESTIONS, ThreadGoal, currentThreadGoal,
  mergeCatalogModels, rewindFloor, rewindTargets
} from '../rpc/AgentSessionExtras';
import { AgentActivityRow } from '../rpc/AgentActivity';
import {
  ChatSubmissionState, ChatWorkState, CONVERSATION_STOP, CURRENT_REQUESTS, CurrentRequestsMarker,
  legacyQuestionAnswer, PHONE_CONTINUE, QUESTION_ANSWERS, QuestionAnswer
} from '../rpc/AgentControl';
import { RpcError } from '../rpc/RpcConnection';
import {
  CHAT_ACCOUNT_USAGE, commandInput, composerToken, ConversationCommand, QUEUED_COMMANDS, SlashCommand
} from '../rpc/ChatCommands';
import {
  CHAT_QUEUE, editableQueueText, QUEUE_EDIT, QUEUE_REORDER, QueueEdit, QueuePublication, QueuedMessage, queuedText,
  SEND_RECORDED
} from '../rpc/ChatDelivery';
import {
  ChatContextUsage, ChatModelChoice, ChatOptionChoice, ChatOptions, ChatPermissionChoice, chatContextLabel,
  chatPermissionLabel,
  chatPermissions, mergeChatContext, modelEfforts, modelSections, ModelSection
} from '../rpc/ChatComposerOptions';
import { workspaceReference } from '../rpc/WorkspaceRpc';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import {
  packClipboardImage, pickChatAttachments, readClipboardImages, uploadPickedChatAttachment
} from './ChatAttachmentPicker';
import { ChatAttachmentBar, ChatComposer } from './ChatComposer';
import {
  ChatContextDetails,
  chatContextDetails,
  emptyContextDetails,
  formatContextClock,
  formatExactTokens
} from './models/ChatComposerDisplay';
import { AccountUsageSheet } from './AccountUsageSheet';
import { ChatDictation } from './ChatDictation';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { ChatMessage } from './ChatMessage';
import { WorkflowRun, workflowSummary } from './models/WorkflowSummary';
import { WorkflowSummaryCard } from './WorkflowSummaryCard';
import { ChatPromptCard } from './ChatPromptCard';
import { ChatTurnScrubber } from './ChatTurnScrubber';
import {
  ChatTurnAnchor,
  MAX_HISTORY_BACKFILL_PAGES,
  extractChatTurnAnchors,
  needsHistoryBackfill,
  scrubberActiveTurnFromRow,
  shouldShowTurnScrubber
} from './models/ChatTurnScrubber';
import type { OpenChatItem } from './BotItemChatCard';
import { activeTurnStartedAt, formatElapsedClock, formatQuoteDraft, interruptedTurnToContinue, latestChatTurn,
  legacyPendingPrompts, runningSubtasksForChat, streamingAssistantKey } from './models/ChatActions';
import { sameTranscriptMessage, TranscriptItem, TranscriptMessage, transcriptRows } from './models/ChatTranscript';
import { firstUserMessageTitle } from './models/SessionHeader';
import { ActionIcon, LoadingSkeleton, Notice, actionFocus } from './Chrome';
import { IconButton, UiIcon } from './IconControls';
import { HarnessIcon } from './primitives/HarnessIcon';
import { WorkingSpinnerRing } from './primitives/StatusIndicator';
import {
  COMPACT_STATUS_ICON_SIZE, COMPACT_STATUS_MIN_INTERACTIVE_HEIGHT, CompactStatusRow
} from './primitives/CompactStatusRow';
import { PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { RADIUS, SCREEN_INSET, SPACING } from './theme/Theme';
import { META, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';
import { ChatDraft, detailKey, DisclosureState } from './models/DetailState';
import { AttachmentIssue, attachmentNotice, ChatDraftAttachment } from './models/AttachmentTransfer';
import { chatTailIndex, FollowTail, isUserScroll } from './models/FollowTail';
import { ANCHOR_PAGE_LIMIT, CHAT_NETWORK_PAGE_SIZE } from '../storage/CachePolicy';
import { ChatCacheLocation } from '../storage/ChatTailCache';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { ChatMediaRef, chatSections } from './models/ChatMarkdown';
import type { PhotoGallery } from './models/PhotoLayout';
import { ChatTimeline } from './models/ChatTimeline';
import {
  botMentionRank, botMentionToken, ChatMention, chatMentionAt, editBotMentions, fileMentionLabel,
  replaceChatMention, visibleBotMentions
} from './models/ChatMentions';
import { chatRefusalMessage, friendlyError, sendError } from './models/Presentation';
import { SettingsKeys } from './models/SettingsPrefs';
import { acceptPromptSuggestion, canShowPromptSuggestion, PROMPT_SUGGESTION, PromptCandidate, PromptSuggestions } from './models/OfficialParity';
import {
  resolveSurfaceMaterialForPreference, surfaceBlurOptions, surfaceBlurStyle, surfaceBorder, surfaceShadow,
  surfaceSheetBackground, surfaceSheetBlurStyle
} from './theme/SurfaceMaterial';

const MAX_DRAFT_ATTACHMENTS = 20;
const COMPOSER_MIN_HEIGHT: number = 56;
type ComposerPage = 'add' | 'files' | 'commands' | 'skills' | 'settings' | 'model' | 'effort' | 'mcp' | 'goal';

export interface ChatVisibleTailInfo {
  hostId?: string;
  sessionId: string;
  connectionEpoch: number;
  contentVersion: number;
  atTail: boolean;
  verifiedCompletedAt?: number;
}

@Component
export struct ChatPane {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('onChatTargetChanged') hostId: string = '';
  @Prop @Watch('onChatTargetChanged') sessionId: string = '';
  @Prop agent: string = '';
  @Prop @Watch('checkMediaTarget') worktreeId: string = '';
  @Prop botId: string = '';
  onBotSent?: (host: string, bot: string) => void;
  @Prop botHome: boolean = false;
  @Prop @Watch('checkMediaTarget') botFolderWorkspaceId: string = '';
  @Prop cacheTabId: string = '';
  @Prop canOpenBotItem: boolean = false;
  @Prop caps: string[] = [];
  onItemsChanged: () => void = () => {};
  onSourceChat: (chatId: string) => void = () => {};
  @Prop @Watch('readingVisibility') active: boolean = true;
  @Prop @Watch('syncElapsedTimer') activeTasks: AgentActivityRow[] = [];
  @Prop canOpenTask: boolean = false;
  onDiff: (path: string) => void = () => {};
  onOpenFile: (url: string) => boolean = () => false;
  onReplace: (id: string) => void = () => {};
  onOpenItem: OpenChatItem = () => {};
  onOpenTask: (row: AgentActivityRow) => void = () => {};
  @Prop @Watch('syncConnection') online: boolean = false;
  @Prop @Watch('syncConnection') connectionEpoch: number = 0;
  @ObjectLink @Watch('checkMediaTarget') draft: ChatDraft;
  @Prop @Watch('openCommandMenu') commandMenuRequest: number = 0;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop readOnly: boolean = false;
  @Prop gestureInset: number = 0;
  @Prop hostWorking: boolean = false;
  @Prop hostInterrupted: boolean = false;
  @Prop @Watch('onOpenUnreadChanged') openUnread: boolean = false;
  onReady: () => void = () => {};
  onVisibleTail?: (info: ChatVisibleTailInfo) => void;
  onFirstUserMessage?: (sessionId: string, title: string) => void;
  private reportedTitleKey: string = '';
  @State private messageCount: number = 0;
  private messages = new Map<string, TranscriptItem>();
  private readonly rows = new KeyedDataSource<TranscriptMessage>(message => message.key, sameTranscriptMessage);
  @State private loading: boolean = false;
  @State private loadingOlder: boolean = false;
  @State private hasOlder: boolean = false;
  @State @Watch('resumeQueuedPhotos') private canWrite: boolean = false;
  @State private problem: string = '';
  @State private sendProblem: string = '';
  @State private historyProblem: string = '';
  @State private historyExpired: boolean = false;
  @State @Watch('resumeQueuedPhotos') private chatOptions?: ChatOptions = undefined;
  @State private catalog?: ModelCatalogResult = undefined;
  @State private catalogLoading: boolean = false;
  private catalogRequest = 0;
  @State private rewindOpen: boolean = false;
  @State private rewindChecking: boolean = false;
  @State private rewindFiles?: boolean = undefined;
  @State private rewindBusy: boolean = false;
  @State private rewindBlocked: boolean = false;
  @State private optionsBinding: string = '';
  private optionsRequest = 0;
  private optionsAttempt = '';
  private optionsPending?: Promise<ChatOptions | undefined>;
  @State private optionsLoading: boolean = false;
  @State private optionsFailed: boolean = false;
  private modelRevision = 0;
  private rewindItemId = '';
  private rewindVersion = '';
  private rewindScope = 0;
  @State private rewindStatusChecking: boolean = false;
  @State private rewindStatusFailed: boolean = false;
  @State private rewindCheckedEpoch: string = '';
  @State private rewindCheckedConnection: number = 0;
  @State private asyncQuestion?: AsyncQuestion = undefined;
  @State private skippedQuestion: string = '';
  @State private skippingQuestion: boolean = false;
  @State private questionChoice: number = -1;
  private lastStatus?: ChatStatus;
  private questionVersion = 0;
  private questionStream = 0;
  private stopChatStatus?: () => void;
  @State private goalText: string = '';
  @State private liveGoal: ThreadGoal | null = null;
  @State private goalBusy: boolean = false;
  @State private mcp?: McpResult = undefined;
  @State private mcpBusy: boolean = false;
  @State private mcpCallback: string = '';
  private attachmentTicket: number = 0;
  @State private statusFailed: boolean = false;
  @State private statusLoading: boolean = false;
  private statusRead = 0;
  @State @Watch('resumeQueuedPhotos') private phoneAttachments: boolean = false;
  @State private permissionModes: boolean = false;
  @State private permissionOwn: boolean = false;
  @State private contextText: string = '';
  @State private contextDetails: ChatContextDetails = emptyContextDetails();
  @State private contextOpen: boolean = false;
  private openUsageAfterContext = false;
  @State @Watch('resumeQueuedPhotos') private changingOption: boolean = false;
  @State private picking: boolean = false;
  @State private dictating: boolean = false;
  private readonly predictions = new PromptSuggestions();
  private refreshPredictions?: () => void;
  // Host state can change before ArkUI delivers the corresponding property update.
  private chatCurrent?: (releasing?: boolean) => boolean;
  @StorageProp(SettingsKeys.chatSuggestions) @Watch('predictionPreference') private predictionsEnabled: boolean = true;
  @State private candidate?: PromptCandidate = undefined;
  @State private queuedCount: number = 0;
  @State private suggestionCleared: boolean = true;
  @State private prompts: ChatItem[] = [];
  @State private promptOpen: boolean = false;
  @State private promptReady: boolean = false;
  @State private promptBusy: boolean = false;
  @State private promptProblem: string = '';
  @State private workBusy: boolean = false;
  @State private working: boolean = false;
  @State private interrupted: boolean = false;
  @State private streamingKey: string = '';
  @State private turnStartedAt: number = 0;
  @State private turnDetailsOpen: boolean = false;
  @State private workflows: WorkflowRun[] = [];
  @State private workflowOpen: boolean = false;
  @State private nowTick: number = 0;
  private elapsedTimer = -1;
  private lastDisplayRows: TranscriptMessage[] = [];
  @State private stopTurnId: string = '';
  @State private continueTurnId: string = '';
  @State private continueRequested: string = '';
  @State private capabilities?: string[] = undefined;
  @State private queued: QueuedMessage[] = [];
  @State private queuePaused: boolean = false;
  @State private queueExpanded: boolean = true;
  @State private queueBusy: boolean = false;
  @State private queueProblem: string = '';
  @State private editing?: QueueEdit = undefined;
  @State private queueText: string = '';
  @State private slashOpen: boolean = false;
  @State private commands: SlashCommand[] = [];
  @State private commandsLoading: boolean = false;
  @State private fileMatches: string[] = [];
  @State private botMatches: DesktopBot[] = [];
  @State private mentionDraft: string = '';
  private mention?: ChatMention;
  private mentionCaret = -1;
  private mentionBots?: DesktopBot[];
  private mentionBotsRead?: Promise<DesktopBot[]>;
  @State private optionOpen: boolean = false;
  @State private optionKind: ComposerPage = 'settings';
  @State private optionQuery: string = '';
  @State private sheetFiles: string[] = [];
  @State private sheetStatus: string = '';
  @State private sheetLoading: boolean = false;
  private sheetTimer = -1;
  private sheetRequest = 0;
  private afterOptionClose?: () => void;
  private pickerTarget?: () => boolean;
  @State private usageOpen: boolean = false;
  @State @Watch('checkMediaTarget') private mediaOpen: boolean = false;
  @State private media?: ChatMediaRef = undefined;
  private gallery?: PhotoGallery;
  private mediaRpc?: RuntimeRpc;
  private mediaImageCurrent: () => boolean = () => false;
  private imageReads?: ChatImageReads<image.PixelMap> = undefined;
  private commandTimer = -1;
  private fileTimer = -1;
  private commandRequest = 0;
  private fileRequest = 0;
  private work: ChatWorkState = {};
  private submissions: ChatSubmissionState[] = [];
  private requestMarker?: CurrentRequestsMarker;
  private requestItems?: ChatItem[];
  private requestTimer = -1;
  private speechRequest = 0;
  private queueLeaseTimer = -1;
  private queueOwner?: (release: boolean) => boolean;
  private journalEpoch: string = '';
  private readonly settledPrompts = new Map<string, number>();
  private readonly timeline = new ChatTimeline();
  private readonly dictation = new ChatDictation();
  private liveContext?: ChatContextUsage;
  private readonly scroller = new ListScroller();
  private readonly reader = new ReadingAnchor();
  private firstVisible = 0;
  private lastVisible = -1;
  private photoHistoryTimer = -1;
  private photoHistoryPages = 0;
  private photoCursor = -1;
  private backfillTimer = -1;
  private backfillPages = 0;
  private backfillCursor = -1;
  @State private unreadBelow: boolean = false;
  @State private turnAnchors: ChatTurnAnchor[] = [];
  @State private currentTurnIndex: number = 0;
  private readonly modelScroller = new ListScroller();
  private readonly dockScroller = new Scroller();
  @State private dockHeight: number = COMPOSER_MIN_HEIGHT + SPACING.sm;
  @State private dockContentHeight: number = 0;
  @State private feedbackHeight: number = 0;
  @State private compactDock: boolean = false;
  private stream?: SessionSubscription;
  private generation = 0;
  private windowVersion = 0;
  private readonly tail = new FollowTail();
  private tailEpoch = 0;
  private contentVersion = 0;
  private verifiedCompletedAt?: number;
  private atTail = false;
  private visible = false;
  private activeEpoch = 0;
  private cacheCurrent?: () => boolean;
  private previewIdentity = '';
  private warmPreviewEpoch = 0;
  private stopWarmPreview?: () => void;
  private previewPending = false;
  private publishAfterPreview?: () => void;
  @State private follow: boolean = true;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.draft.mounted++;
    this.draft.observePreview();
    this.service!.chatTails.pin(this.hostId, this.sessionId);
    if (!this.imageReads) {
      this.imageReads = this.createImageReads();
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    this.previewIdentity = host?.state === ConnectionState.Failed || host?.fault?.action === 'pair' ?
      '' : pairingScope(host?.profile);
    this.cacheCurrent = this.service!.chatTails.lease(this.hostId, this.sessionId);
    if (this.openUnread) {
      this.forceUnreadToTail();
    }
    this.showPreview();
    const hostId = this.hostId;
    const session = this.sessionId;
    const pairing = this.previewIdentity;
    const draft = this.draft;
    const lease = this.cacheCurrent;
    const version = this.windowVersion;
    this.previewPending = true;
    this.service!.chatTails.hydrate(hostId, pairing, session).catch(() => undefined).then(() => {
      this.previewPending = false;
      const publish = this.publishAfterPreview;
      this.publishAfterPreview = undefined;
      if (!this.visible || !lease() || hostId !== this.hostId || session !== this.sessionId ||
        draft !== this.draft || draft.retired || !pairing || pairing !== this.previewIdentity) return;
      const live = this.service!.getHostSnapshot(hostId);
      if (live?.fault?.action === 'pair' || pairingScope(live?.profile) !== pairing) return;
      if (version === this.windowVersion || this.timeline.journalEpoch) this.showPreview();
      publish?.();
    });
    this.syncConnection();
  }

  private showPreview(): void {
    let cached = this.service!.chatTails.localPreview(this.hostId, this.previewIdentity, this.sessionId,
      this.cacheTabId ? this.worktreeId : '', this.cacheTabId, this.botHome ? this.botId : '');
    if (!cached && this.botId && !this.cacheTabId && this.active && this.visible && this.online &&
      !this.timeline.journalEpoch && !this.canWrite && this.cacheCurrent?.() && !this.draft.retired) {
      const warm = this.service!.readWarmTail(this.hostId, this.previewIdentity, this.connectionEpoch,
        this.botId, this.sessionId);
      if (warm && warm.hostId === this.hostId && warm.sessionId === this.sessionId &&
        warm.pairing === this.previewIdentity && (!this.botHome || warm.homeBotId === this.botId)) {
        cached = warm;
        this.warmPreviewEpoch = this.connectionEpoch;
        this.stopWarmPreview?.();
        this.stopWarmPreview = this.service!.observeWarmTailReset(this.hostId, () => this.discardWarmTail());
      }
    }
    if (!cached) return;
    // A remote page owns all rows, cursors and the write fence. Late disk data
    // can only supply an untouched reading position in the same journal.
    if (this.timeline.journalEpoch) {
      if (!this.openUnread && this.follow && !this.reader.point && !this.reader.dragging && cached.position &&
        !cached.position.follow && cached.epoch === this.timeline.journalEpoch &&
        cached.position.epoch === cached.epoch && this.chatCurrent?.()) {
        this.reader.restore(cached.position);
        if (this.reader.point) {
          this.tail.pause();
          this.follow = false;
          this.alignReading();
        }
      }
    } else {
      if (!this.openUnread) {
        this.reader.restore(cached.position);
        if (this.reader.point && !this.reader.point.follow) {
          this.tail.pause();
          this.follow = false;
        }
      }
      if (cached.hasOlder !== undefined) {
        this.hasOlder = cached.hasOlder;
      }
      this.timeline.restorePreview(cached.epoch, cached.items);
      this.renderTimeline(false, true);
      if (this.messageCount) this.service!.diagnosticsFor(this.hostId).markRecovery(RecoveryStage.OldContentVisible);
    }
  }

  aboutToDisappear(): void {
    this.stopWarmPreview?.();
    this.stopWarmPreview = undefined;
    if (this.reader.dragging || this.follow) this.rememberReading();
    this.publishAfterPreview?.();
    this.publishAfterPreview = undefined;
    this.reader.cancel();
    this.service!.drafts.storage?.flush();
    this.service!.chatTails.flush().catch(() => {});
    this.visible = false;
    clearTimeout(this.photoHistoryTimer);
    this.photoHistoryTimer = -1;
    clearTimeout(this.backfillTimer);
    this.backfillTimer = -1;
    this.draft.mounted = Math.max(0, this.draft.mounted - 1);
    this.draft.releasePreview();
    this.service!.chatTails.unpin(this.hostId, this.sessionId);
    this.imageReads?.clear();
    this.stopStream();
    this.stopElapsedTimer();
    this.dictation.cancel();
    this.tail.cancel();
  }

  private stopElapsedTimer(): void {
    if (this.elapsedTimer !== -1) {
      clearInterval(this.elapsedTimer);
      this.elapsedTimer = -1;
    }
  }

  private runningSubtasks(): AgentActivityRow[] {
    return runningSubtasksForChat(this.activeTasks, this.hostId, this.sessionId,
      this.worktreeId, this.botFolderWorkspaceId);
  }

  private syncElapsedTimer(): void {
    const needsTick = this.active && this.visible && (this.working || this.runningSubtasks().length > 0);
    if (needsTick) {
      this.nowTick = Date.now();
      if (this.elapsedTimer === -1) {
        this.elapsedTimer = setInterval(() => {
          if (this.visible && (this.working || this.runningSubtasks().length > 0)) {
            this.nowTick = Date.now();
          } else {
            this.stopElapsedTimer();
          }
        }, 1000);
      }
    } else {
      this.stopElapsedTimer();
    }
  }

  private formatElapsedLabel(startedAt: number): string {
    const elapsedMs = Math.max(0, (this.nowTick || Date.now()) - startedAt);
    const clock = formatElapsedClock(elapsedMs);
    return clock || localizedArgs($r('app.string.chat_elapsed_seconds'), Math.max(0, Math.floor(elapsedMs / 1000)));
  }

  private stopStream(): void {
    if (this.media?.kind === 'image') this.mediaOpen = false;
    this.resetWorkflow();
    this.invalidateTail();
    this.draft.interruptUploads?.();
    this.questionStream++;
    this.stopChatStatus?.();
    this.stopChatStatus = undefined;
    this.asyncQuestion = undefined;
    this.questionChoice = -1;
    this.lastStatus = undefined;
    this.streamingKey = '';
    this.turnStartedAt = 0;
    this.turnDetailsOpen = false;
    this.stopElapsedTimer();
    this.rewindBlocked = false;
    this.rewindOpen = false;
    this.openUsageAfterContext = false;
    this.contextOpen = false;
    this.contextDetails = emptyContextDetails();
    this.statusLoading = false;
    this.optionsRequest++;
    this.optionsAttempt = '';
    this.optionsPending = undefined;
    this.optionsLoading = false;
    this.optionsBinding = '';
    this.chatOptions = undefined;
    this.optionsFailed = false;
    this.catalogRequest++;
    this.catalogLoading = false;
    if (this.dictating) {
      this.speechRequest++;
      this.dictating = false;
      this.dictation.cancel();
    }
    this.closeQueueEdit();
    this.cancelSheetSearch();
    clearTimeout(this.commandTimer);
    this.commandRequest++;
    this.commandsLoading = false;
    this.clearMentions();
    this.mentionCaret = -1;
    this.mentionBots = undefined;
    this.mentionBotsRead = undefined;
    this.generation++;
    // Old completions must never unlock controls already acquired by the next load.
    this.promptBusy = false;
    this.workBusy = false;
    this.goalBusy = false;
    this.changingOption = false;
    this.mcpBusy = false;
    this.queueBusy = false;
    this.skippingQuestion = false;
    this.rewindBusy = false;
    this.rewindStatusChecking = false;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
    this.refreshPredictions = undefined;
    this.chatCurrent = () => false;
    this.candidate = undefined;
    clearTimeout(this.requestTimer);
    this.requestMarker = undefined;
    this.requestItems = undefined;
    this.promptReady = false;
    clearTimeout(this.backfillTimer);
    this.backfillTimer = -1;
    this.backfillPages = 0;
    this.backfillCursor = -1;
  }

  private openMedia(media: ChatMediaRef, gallery?: PhotoGallery): void {
    if (this.online && this.visible) {
      const identity: ChatImageIdentity = { hostId: this.hostId, sessionId: this.sessionId,
        connectionEpoch: this.connectionEpoch, worktreeId: this.imageWorktreeId(), source: media.source,
        allowOutsideWorktree: media.allowOutsideWorktree };
      const rpc = this.imageRpc(identity);
      if (!rpc) return;
      this.mediaRpc = rpc;
      const generation = this.generation;
      this.mediaImageCurrent = (): boolean => this.mediaOpen && generation === this.generation &&
        this.active !== false && this.mediaRpc === rpc && this.gallery === gallery &&
        this.media?.source === identity.source && this.media?.allowOutsideWorktree === identity.allowOutsideWorktree &&
        this.imageRpc(identity) === rpc;
      this.gallery = gallery;
      this.media = media;
      this.mediaOpen = true;
    }
  }

  private checkMediaTarget(): void {
    if (this.media?.kind === 'image' && !this.mediaImageCurrent()) {
      if (this.mediaOpen) this.mediaOpen = false;
      this.imageReads?.invalidateStale();
    }
  }

  private onChatTargetChanged(): void {
    this.reportedTitleKey = '';
    if (this.warmPreviewEpoch) this.discardWarmTail();
    this.checkMediaTarget();
    this.resetWorkflow();
  }

  private mediaSheetTitle(): string {
    if (this.gallery && this.gallery.images.length > 1) return localized($r('app.string.agent22_media_image'));
    return this.media?.title.trim() || localized($r('app.string.agent22_media_title'));
  }

  private imageWorktreeId(): string {
    return chatImageWorktreeId(this.worktreeId, this.botFolderWorkspaceId);
  }

  private imageRpc(identity: ChatImageIdentity): RuntimeRpc | undefined {
    const host = this.service!.getHostSnapshot(identity.hostId);
    if ((this.chatCurrent && !this.chatCurrent()) || this.draft.retired ||
      !this.visible || !this.online || this.hostId !== identity.hostId || this.sessionId !== identity.sessionId ||
      this.connectionEpoch !== identity.connectionEpoch || this.imageWorktreeId() !== identity.worktreeId ||
      host?.fault?.action === 'pair' || !this.previewIdentity || this.previewIdentity !== pairingScope(host?.profile)) {
      return undefined;
    }
    return attachmentRpc(this.service!, identity.hostId, identity.connectionEpoch);
  }

  private createImageReads(): ChatImageReads<image.PixelMap> {
    return new ChatImageReads<image.PixelMap>({
      current: (identity: ChatImageIdentity): boolean => !!this.imageRpc(identity),
      read: (identity: ChatImageIdentity, active: () => boolean): Promise<string | LocalChatPreview> =>
        this.readChatImageSource(identity, active),
      decode: (data: string, active: () => boolean): Promise<ChatImageDecoded<image.PixelMap> | undefined> =>
        this.decodeChatThumbnailSource(data, active),
      release: (picture: image.PixelMap): void => {
        picture.release().catch(() => {});
      }
    });
  }

  private async readChatImageSource(identity: ChatImageIdentity, active: () => boolean): Promise<string | LocalChatPreview> {
    const rpc = this.imageRpc(identity);
    if (!rpc) return '';
    const current = (): boolean => active() && this.imageRpc(identity) === rpc;
    const remote = (): Promise<string> =>
      readScopedChatImage(rpc, identity.worktreeId, identity.source, current, identity.allowOutsideWorktree);
    if (immutableChatAttachment(identity.source)) {
      const local = await this.service!.sentImages.read(identity.hostId, this.previewIdentity, identity.sessionId,
        identity.source, current).catch(() => '');
      if (!current()) return '';
      if (local) return { preview: local, fallback: remote };
    }
    return remote();
  }

  private async decodeChatThumbnailSource(data: string,
    active: () => boolean): Promise<ChatImageDecoded<image.PixelMap> | undefined> {
    const decoded = await decodeChatThumbnail(data, active);
    if (!decoded) {
      return undefined;
    }
    return { pixel: decoded.picture, bytes: decoded.bytes, width: decoded.width, height: decoded.height };
  }

  private timelineReady(): boolean {
    return !!this.journalEpoch && this.journalEpoch === this.timeline.journalEpoch && !this.loading &&
      (!this.chatCurrent || this.chatCurrent());
  }

  private canAnswerItems(): boolean {
    return this.timelineReady() && this.online && !this.readOnly && this.canWrite && this.canOpenBotItem;
  }

  private syncConnection(): void {
    if (this.warmPreviewEpoch && (!this.online || this.connectionEpoch !== this.warmPreviewEpoch ||
      this.draft.retired || pairingScope(this.service?.getHostSnapshot(this.hostId)?.profile) !== this.previewIdentity)) {
      this.discardWarmTail();
    }
    if (this.activeEpoch !== this.connectionEpoch) {
      this.resetWorkflow();
    }
    if (this.tailEpoch && this.tailEpoch !== this.connectionEpoch) {
      this.invalidateTail();
    }
    if (this.visible && this.online && !this.draft.retired && this.previewIdentity &&
      pairingScope(this.service?.getHostSnapshot(this.hostId)?.profile) === this.previewIdentity) {
      if (this.connectionEpoch !== 0 && this.activeEpoch !== this.connectionEpoch) {
        this.activeEpoch = this.connectionEpoch;
        this.imageReads?.clear();
        this.load();
      }
    } else {
      this.activeEpoch = 0;
      this.imageReads?.clear();
      this.stopStream();
      this.loading = false;
      this.loadingOlder = false;
      this.canWrite = false;
      this.suggestionCleared = true;
    }
  }

  private discardWarmTail(): void {
    this.stopWarmPreview?.();
    this.stopWarmPreview = undefined;
    this.warmPreviewEpoch = 0;
    if (this.journalEpoch || this.timeline.fence) return;
    this.timeline.restorePreview('', []);
    this.reader.restore(undefined);
    this.renderTimeline(false, true);
  }

  private async load(): Promise<void> {
    this.stopStream();
    this.suggestionCleared = true;
    const generation = this.generation;
    const host = this.hostId;
    const session = this.sessionId;
    const connection = this.connectionEpoch;
    if (this.cacheCurrent) this.cacheCurrent = this.service!.chatTails.lease(host, session);
    const identity = this.previewIdentity;
    const draft = this.draft;
    let bound: RuntimeRpc | undefined;
    const current = (releasing: boolean = false): boolean => {
      if (!identity || draft.retired) return false;
      // A release belongs to the captured transport, even after a view closes.
      if (!releasing && (!this.visible || !this.online || connection !== this.connectionEpoch || host !== this.hostId ||
        session !== this.sessionId || generation !== this.generation || draft !== this.draft ||
        identity !== this.previewIdentity)) return false;
      const live = this.service!.getHostSnapshot(host);
      if (live?.state !== ConnectionState.Connected || live.connectionEpoch !== connection ||
        live.fault?.action === 'pair' || pairingScope(live.profile) !== identity) return false;
      try {
        return !bound || (this.service!.rpcFor(host) === bound &&
          (bound.connectionEpoch === undefined || bound.connectionEpoch === connection));
      } catch {
        return false;
      }
    };
    this.chatCurrent = current;
    this.photoHistoryPages = 0;
    this.photoCursor = -1;
    clearTimeout(this.backfillTimer);
    this.backfillTimer = -1;
    this.backfillPages = 0;
    this.backfillCursor = -1;
    this.loading = !this.timeline.journalEpoch;
    this.loadingOlder = false;
    this.canWrite = false;
    this.problem = '';
    this.historyProblem = '';
    this.historyExpired = false;
    this.promptProblem = '';
    this.work = {};
    this.submissions = [];
    this.capabilities = undefined;
    this.liveContext = undefined;
    this.phoneAttachments = false;
    this.permissionModes = false;
    this.permissionOwn = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      bound = rpc;
      if (!current()) return;
      const tailRequest = rpc.readChat({ sessionId: this.sessionId, direction: 'tail', limit: CHAT_NETWORK_PAGE_SIZE });
      this.service!.chatRequested(host);
      if (!this.readOnly) this.loadCapabilities(generation).catch(() => {});
      const result = await tailRequest;
      if (!current()) {
        return;
      }
      if (!result.ok || !result.page?.epoch || (result.page.sessionId && result.page.sessionId !== this.sessionId)) {
        throw new RpcError('protocol', 'Invalid chat history window');
      }
      this.windowVersion++;
      this.stopWarmPreview?.();
      this.stopWarmPreview = undefined;
      this.warmPreviewEpoch = 0;
      this.rememberPromptEpoch(result.page.epoch);
      this.replaceWorkState(result.page);
      this.submissions = result.page.submissions ?? [];
      this.updateQueue(result.page, true);
      const preserveSameEpoch = this.timeline.journalEpoch === result.page.epoch && this.timeline.hasItems;
      if (this.follow && !this.timeline.hasPreviews && !preserveSameEpoch) {
        this.timeline.reset(result.page, result.fence);
      } else {
        this.timeline.refreshTail(result.page, result.fence);
      }
      this.replaceWorkflow(result.page.backgroundTasks);
      this.renderTimeline(true);
      this.remoteTailChanged(result.page);
      this.onReady();
      if (!this.readOnly) {
        this.loadChatOptions(generation).catch(() => {});
      }
      // Start the ordinary stream without waiting for a slow status reply. Upgrade once,
      // from the latest cursor, if that same connection later confirms support.
      let subscription = 0;
      let requested = false;
      let ended = false;
      const connect = (): void => {
        if (!current() || ended) return;
        const ask = !this.readOnly && this.agent === 'codex' && this.predictionsEnabled &&
          this.capabilities?.includes(PROMPT_SUGGESTION) === true;
        if (subscription && ask === requested) return;
        const ticket = ++subscription;
        requested = ask;
        this.stream?.unsubscribe().catch(() => {});
        this.suggestionCleared = true;
        this.candidate = undefined;
        this.predictions?.reset();
        this.stream = rpc.subscribeChat(session, (event, error, negotiated) => {
          if (ticket === subscription && current() && !ended) {
            ended = !!error || event?.type === 'end';
            this.receive(event, error, requested && negotiated === true);
          }
        }, this.timeline.liveCursor, ask);
      };
      this.refreshPredictions = connect;
      connect();
    } catch (error) {
      if (current()) {
        this.receive(undefined, error as Error);
      }
    } finally {
      if (generation === this.generation) {
        this.loading = false;
      }
    }
  }

  private resetWorkflow(): void {
    this.workflowOpen = false;
    if (this.workflows.length) this.workflows = [];
  }

  private replaceWorkflow(raw?: Object | null): void {
    const next = workflowSummary(raw);
    if (!next.length) {
      this.resetWorkflow();
    } else if (JSON.stringify(this.workflows) !== JSON.stringify(next)) {
      this.workflows = next;
    }
  }

  private replaceWorkState(source: ChatWorkState): void {
    // Keep only turn fields, not the full page or a possibly large, untrusted roster.
    this.work = { working: source.working, latestTurn: source.latestTurn, actionablePromptIds: source.actionablePromptIds };
  }

  private receive(event?: ChatEvent, error?: Error, negotiated: boolean = false): void {
    if ((event?.sessionId && event.sessionId !== this.sessionId) ||
      (event?.page?.sessionId && event.page.sessionId !== this.sessionId)) {
      return;
    }
    if (error || event?.type === 'end') {
      this.resetWorkflow();
      this.invalidateTail();
      this.problem = error ? friendlyError(error, localized($r('app.string.chat_sync_failed'))) : localized($r('app.string.chat_sync_ended'));
      this.canWrite = false;
      this.rewindOpen = false;
      this.optionsRequest++;
      this.optionsPending = undefined;
      this.optionsLoading = false;
      this.optionsBinding = '';
      this.promptReady = false;
      this.suggestionCleared = true;
      this.closeQueueEdit();
      return;
    }
    if (event?.type === 'snapshot' || event?.type === 'reset') {
      this.resetWorkflow();
      if (event.type === 'reset') this.rememberPromptEpoch(event.page?.epoch || this.journalEpoch, true);
      if (!event.page?.epoch || !Array.isArray(event.page.items)) {
        this.invalidateTail();
        return;
      }
    }
    if (event?.batch) {
      if (event.page || !Array.isArray(event.batch.items) || !Array.isArray(event.batch.removedItemIds) ||
        !Number.isSafeInteger(event.batch.cursor?.sequence) || event.batch.cursor.sequence < 0 ||
        (event.fence !== undefined && (!Number.isSafeInteger(event.fence) || event.fence < 0)) ||
        !this.timeline.apply(event.batch, event.fence)) {
        return;
      }
      // The journal may remove the pending item while the status feed is unavailable.
      const pending = this.asyncQuestion?.itemId || this.draft.pendingQuestion;
      if (pending && event.batch.removedItemIds.includes(pending)) this.showQuestion(undefined);
    }
    if (event?.type === 'reset' || (event?.page?.epoch && event.page.epoch !== this.timeline.journalEpoch) ||
      event?.working || event?.page?.working || event?.batch?.items.some(item => item.body?.role === 'user')) {
      this.suggestionCleared = true;
    }
    if (negotiated && this.predictionsEnabled && event?.type === 'batch' && event.batch &&
      event.sessionId === this.sessionId && event.promptSuggestion !== undefined) {
      const next = this.predictions.receive(event.promptSuggestion, this.capabilities, this.draft.version, this.candidate);
      if (!next || next !== this.candidate) {
        this.candidate = next;
        this.suggestionCleared = !next || this.draft.text.length > 0 || this.draft.attachments.length > 0 ||
          this.draft.composing || this.picking || this.dictating || !!event.working;
      }
    }
    let rosterOnly = false;
    if (event?.commands !== undefined) {
      this.commands = event.commands ?? [];
    }
    if (event?.contextUsage !== undefined) {
      this.liveContext = event.contextUsage ?? undefined;
    }
    if (event?.page) {
      this.windowVersion++;
      // A snapshot supersedes an in-flight older page, even when it keeps the same cursor.
      if (this.loadingOlder) this.photoCursor = -1;
      clearTimeout(this.backfillTimer);
      this.backfillTimer = -1;
      this.backfillPages = 0;
      this.backfillCursor = -1;
      this.rememberPromptEpoch(event.page.epoch);
      this.loadingOlder = false;
      this.replaceWorkState(event.page);
      this.submissions = event.page.submissions ?? [];
      this.updateQueue(event.queuedMessages === undefined ? event.page : event, true);
      if (!event.currentRequests) {
        this.requestMarker = undefined;
        this.requestItems = undefined;
      }
      const preserveSameEpoch = event.type !== 'reset' && this.timeline.journalEpoch === event.page.epoch &&
        this.timeline.hasItems;
      if (this.follow && !this.timeline.hasPreviews && !preserveSameEpoch) {
        this.timeline.reset(event.page, event.fence);
      } else {
        this.timeline.refreshTail(event.page, event.fence);
      }
      if (event.type === 'snapshot' || event.type === 'reset') {
        this.replaceWorkflow(event.backgroundTasks === undefined ? event.page.backgroundTasks : event.backgroundTasks);
      } else {
        this.resetWorkflow();
      }
    } else if (event?.batch) {
      if (event.backgroundTasks !== undefined && this.journalEpoch && this.journalEpoch === this.timeline.journalEpoch) {
        this.replaceWorkflow(event.backgroundTasks);
        rosterOnly = !event.batch.items.length && !event.batch.removedItemIds.length;
      }
      if (event.batch.items.length || event.batch.removedItemIds.length || event.batch.submissions?.length) {
        this.replaceWorkState(event);
      } else {
        this.work = { working: event.working ?? this.work.working,
          latestTurn: event.latestTurn === undefined ? this.work.latestTurn : event.latestTurn,
          actionablePromptIds: event.actionablePromptIds ?? this.work.actionablePromptIds };
      }
      this.submissions = event.batch.submissions ?? this.submissions;
      this.updateQueue(event, false);
    } else {
      this.timeline.trackFence(event?.fence);
    }
    if (!this.readOnly && event?.currentRequests) {
      this.observeRequests(event.currentRequests);
    }
    // A roster publication is independent of the transcript, including on an empty cursor revision.
    if (rosterOnly) {
      this.canWrite = !this.readOnly && this.timeline.fence > 0;
      if (this.optionsAttempt) this.syncChatOptions();
      if (event?.working !== undefined || event?.latestTurn !== undefined || event?.actionablePromptIds !== undefined ||
        event?.contextUsage !== undefined || event?.batch?.submissions?.length || this.rewindOpen ||
        (this.optionsBinding && this.optionsBinding !== this.rewindBinding())) {
        this.renderTimeline(false);
      }
      if (this.verifiedCompletedAt !== undefined) {
        this.remoteTailChanged(undefined, event);
      }
      return;
    }
    this.renderTimeline(true);
    if (event?.page || event?.batch || (this.verifiedCompletedAt !== undefined &&
      (event?.working || event?.latestTurn !== undefined))) {
      this.remoteTailChanged(event.page, event);
    }
  }

  private observeRequests(marker: CurrentRequestsMarker): void {
    const prior = this.requestMarker;
    if (marker.sessionId !== this.sessionId || marker.contract !== CURRENT_REQUESTS ||
      prior?.version === marker.version || (prior?.publisher === marker.publisher && marker.revision <= prior.revision)) {
      return;
    }
    this.requestMarker = marker;
    this.requestItems = undefined;
    this.promptReady = false;
    clearTimeout(this.requestTimer);
    this.loadRequests(marker, true);
  }

  private async loadRequests(marker: CurrentRequestsMarker, retry: boolean): Promise<void> {
    const generation = this.generation;
    const active = (): boolean => this.visible && this.online && generation === this.generation &&
      (!this.chatCurrent || this.chatCurrent()) && this.requestMarker?.version === marker.version;
    if (!active()) return;
    try {
      const pending = await this.service!.rpcFor(this.hostId).readCurrentRequests(marker, active);
      if (pending && active()) {
        this.requestMarker = pending.marker;
        this.requestItems = pending.items;
        this.setPrompts(this.requestItems);
      }
    } catch {
      if (active() && retry) {
        this.requestTimer = setTimeout(() => {
          if (active()) {
            this.loadRequests(marker, false);
          }
        }, 1600);
      } else if (active()) {
        this.promptProblem = localized($r('app.string.prompt_check_failed'));
      }
    }
  }

  private setPrompts(items: ChatItem[]): void {
    this.prompts = items.filter(item =>
      item.revision > (this.settledPrompts.get(item.itemId) ?? 0) &&
      (this.work.actionablePromptIds?.includes(item.itemId) ?? true));
    this.promptReady = true;
    if (!this.prompts.length) {
      this.promptOpen = false;
    }
  }

  private rememberPromptEpoch(epoch: string, reset: boolean = false): void {
    const previous = this.draft.questionEpoch || this.journalEpoch;
    if (reset || (previous && previous !== epoch)) {
      const pending = this.draft.pendingQuestion || this.asyncQuestion?.itemId;
      if (pending) this.draft.retiredQuestions.add(pending);
      this.draft.pendingQuestion = '';
      this.asyncQuestion = undefined;
      this.questionChoice = -1;
      this.lastStatus = undefined;
      this.questionVersion++;
      this.questionStream++;
      this.promptReady = false;
      this.requestMarker = undefined;
      this.requestItems = undefined;
      if (this.stopChatStatus) {
        this.stopChatStatus();
        this.stopChatStatus = undefined;
        this.loadCapabilities(this.generation).catch(() => {});
      }
    }
    this.draft.questionEpoch = epoch;
    if (this.draft.unconfirmedRewindEpoch && this.draft.unconfirmedRewindEpoch !== epoch) {
      this.draft.unconfirmedRewindEpoch = '';
    }
    if (this.journalEpoch !== epoch) {
      this.journalEpoch = epoch;
      this.settledPrompts.clear();
      this.skippedQuestion = '';
    }
  }

  private updateWork(items: ChatItem[]): string {
    const latest = latestChatTurn(items, this.work);
    const wasWorking = this.working;
    this.working = this.work.working ?? (latest ? latest.turn.state === 'running' : this.hostWorking);
    if (this.working) {
      const fallback = wasWorking && this.turnStartedAt > 0 ? this.turnStartedAt : Date.now();
      this.turnStartedAt = activeTurnStartedAt(items, latest, fallback);
    } else {
      this.turnStartedAt = 0;
      this.turnDetailsOpen = false;
    }
    this.syncElapsedTimer();
    this.interrupted = latest?.turn.state === 'interrupted';
    this.stopTurnId = latest?.turn.state === 'running' ? latest.turn.turnId : '';
    this.continueTurnId = interruptedTurnToContinue(items, latest, this.submissions);
    if (this.continueTurnId && this.continueRequested && this.continueRequested !== this.continueTurnId) {
      this.continueRequested = '';
    }
    if (!this.requestMarker) {
      this.setPrompts(legacyPendingPrompts(items, this.work));
    } else if (this.requestItems) {
      this.setPrompts(this.requestItems);
    }
    return this.working && latest?.turn.state === 'running' ? latest.itemId : '';
  }

  private async respond(item: ChatItem, option?: string, answers?: QuestionAnswer[]): Promise<void> {
    const kind = item.body.kind;
    if ((this.chatCurrent && !this.chatCurrent()) ||
      this.readOnly || !this.online || !this.canWrite || !this.promptReady || this.promptBusy ||
      !this.prompts.some(prompt => prompt.itemId === item.itemId && prompt.revision === item.revision) ||
      (kind === 'approval' && !item.body.options?.some(choice => choice.id === option))) {
      return;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    this.promptProblem = '';
    if (!valid()) return;
    this.promptBusy = true;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const structured = answers && this.capabilities?.includes(QUESTION_ANSWERS);
      const selected = answers && !structured ? legacyQuestionAnswer(item.body, answers) : option;
      if (!structured && (!selected || selected.length > 1024)) {
        this.promptProblem = localized($r('app.string.prompt_unsupported'));
        return;
      }
      const result = await rpc.respondToPrompt(this.sessionId, this.timeline.fence, kind, item.itemId, item.revision,
        selected, structured ? answers : undefined);
      if (!valid()) {
        return;
      }
      this.timeline.trackFence(result?.fence);
      if (this.optionsAttempt) this.syncChatOptions();
      if (result?.ok && result.value?.itemId === item.itemId && result.value.revision >= item.revision &&
        result.value.resolution?.state === 'resolved') {
        this.settledPrompts.set(item.itemId, item.revision);
        this.setPrompts(this.prompts.filter(prompt => prompt.itemId !== item.itemId || prompt.revision > item.revision));
      } else {
        await this.load();
        if (generation + 1 !== this.generation || (this.chatCurrent && !this.chatCurrent())) return;
        this.promptProblem = localized($r('app.string.prompt_not_accepted'));
      }
    } catch (error) {
      if (valid()) {
        await this.load();
        if (generation + 1 !== this.generation || (this.chatCurrent && !this.chatCurrent())) return;
        this.promptProblem = error instanceof RpcError && ['timeout', 'disconnected'].includes(error.code) ?
          localized($r('app.string.prompt_no_confirm')) : friendlyError(error as Error, localized($r('app.string.prompt_process_failed')));
      }
    } finally {
      if (generation === this.generation) this.promptBusy = false;
    }
  }

  private canStopWork(): boolean {
    return (!this.chatCurrent || this.chatCurrent()) && this.online && this.canWrite && !this.workBusy &&
      (!!this.stopTurnId || this.capabilities?.includes(CONVERSATION_STOP) === true);
  }

  private async stopWork(): Promise<void> {
    if (!this.canStopWork() || !(this.working || this.hostWorking || this.draft.submitting)) {
      return;
    }
    this.suggestionCleared = true;
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    if (!valid()) return;
    this.workBusy = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).cancelChat(this.sessionId, this.timeline.fence,
        this.stopTurnId || undefined);
      if (valid()) {
        this.timeline.trackFence(result?.fence);
        if (this.optionsAttempt) this.syncChatOptions();
        if (result?.ok !== true) {
          this.sendProblem = localized($r('app.string.send_stop_failed'));
        }
      }
    } catch (error) {
      if (valid()) {
        this.sendProblem = friendlyError(error as Error, localized($r('app.string.send_stop_unknown')));
      }
    } finally {
      if (generation === this.generation) this.workBusy = false;
    }
  }

  private async continueWork(): Promise<void> {
    const turn = this.continueTurnId;
    if ((this.chatCurrent && !this.chatCurrent()) ||
      !turn || this.continueRequested === turn || !this.canWrite || this.workBusy ||
      this.working || this.hostWorking || !this.capabilities?.includes(PHONE_CONTINUE)) {
      return;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    if (!valid()) return;
    this.workBusy = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).continueChat(this.sessionId, turn);
      if (valid()) {
        if (result?.outcome === 'continued' || result?.outcome === 'pending') {
          this.continueRequested = turn;
        } else if (result?.outcome === 'unknown') {
          this.continueRequested = turn;
          this.sendProblem = localized($r('app.string.send_continue_checking'));
        } else {
          this.sendProblem = localized($r('app.string.send_continue_unavailable'));
        }
      }
    } catch (error) {
      if (valid()) {
        this.sendProblem = friendlyError(error as Error, localized($r('app.string.send_continue_unknown')));
      }
    } finally {
      if (generation === this.generation) this.workBusy = false;
    }
  }

  private renderTimeline(scroll: boolean, preview: boolean = false): void {
    const ordered = this.timeline.ordered();
    const next = new Map<string, TranscriptItem>();
    for (const item of ordered) {
      const cached = this.messages.get(item.itemId);
      next.set(item.itemId, { item, sections: cached?.item === item ? cached.sections : chatSections(item.body),
        preview: this.timeline.isPreview(item.itemId), pageStart: this.timeline.startsPage(item.itemId) });
    }
    const questionId = this.asyncQuestion?.itemId;
    if (!preview && questionId && this.messages.has(questionId) && !next.has(questionId)) this.showQuestion(undefined);
    this.messages = next;
    if (!preview && this.lastStatus?.awaitsQuestion) this.showQuestion(this.lastStatus);
    const liveTurn = !preview && !this.readOnly ? this.updateWork(ordered) : '';
    const display = transcriptRows(Array.from(next.values()), !!this.botId, !preview && this.working, liveTurn);
    if (!preview && this.optionsAttempt) this.syncChatOptions();
    const eligible = this.rewindableIds(ordered);
    for (const row of display) {
      // A mixed input may project into more than one row. Offer just one action per journal ID.
      if (row.role === 'user' && !row.automation && row.itemId && eligible.delete(row.itemId)) {
        row.rewindItemId = row.itemId;
      }
    }
    if (this.rewindOpen && !this.currentRewindItem(this.rewindItemId, this.rewindVersion)) {
      this.rewindOpen = false;
    }
    const prevRows = this.lastDisplayRows;
    const prevHeader = this.historyHeader();
    if (!preview && !this.follow && scroll && display.length && prevRows?.length &&
      prevRows[prevRows.length - 1].key !== display[display.length - 1].key) {
      this.unreadBelow = true;
    }
    this.lastDisplayRows = display;
    this.rows.replace(display);
    this.messageCount = display.length;
    if (!preview) {
      this.hasOlder = this.timeline.olderCursor !== undefined;
    }
    const nextAnchors = extractChatTurnAnchors(display, {
      image: localized($r('app.string.chat_scrubber_image_title')),
      attachment: localized($r('app.string.chat_scrubber_attachment_title')),
      fallback: localized($r('app.string.chat_scrubber_fallback_title'))
    });
    if (nextAnchors.length !== this.turnAnchors.length ||
      nextAnchors.some((anchor, idx) => anchor.key !== this.turnAnchors[idx]?.key ||
        anchor.index !== this.turnAnchors[idx]?.index || anchor.title !== this.turnAnchors[idx]?.title)) {
      this.turnAnchors = nextAnchors;
    }
    if (this.follow) {
      this.currentTurnIndex = Math.max(0, nextAnchors.length - 1);
    } else {
      const prevRowIndex = Math.max(0, this.firstVisible - prevHeader);
      const prevKey = prevRows?.[prevRowIndex]?.key ?? '';
      const shifted = prevKey ? display.findIndex(row => row.key === prevKey) : -1;
      const rowIndex = shifted >= 0 ? shifted : Math.max(0, this.firstVisible - this.historyHeader());
      this.currentTurnIndex = scrubberActiveTurnFromRow(nextAnchors, rowIndex);
    }
    if (this.onFirstUserMessage && !preview) {
      const derivedTitle = firstUserMessageTitle(display, !this.hasOlder);
      const titleKey = this.sessionId + '\0' + derivedTitle;
      if (titleKey !== this.reportedTitleKey) {
        this.reportedTitleKey = titleKey;
        this.onFirstUserMessage(this.sessionId, derivedTitle);
      }
    }
    if (this.reader?.point && !this.follow) this.alignReading();
    if (preview) {
      this.streamingKey = '';
      return;
    }
    this.updateContext(ordered);
    if (!this.readOnly) {
      this.updateGoal(ordered);
    }
    this.streamingKey = streamingAssistantKey(display, this.working);
    if (this.lastVisible >= 0 && this.timeline.hasPreviews) this.schedulePhotoHistory();
    this.scheduleHistoryBackfill?.();
    this.canWrite = !this.readOnly && this.timeline.fence > 0;
    if (this.visible && this.online && this.previewIdentity && this.activeEpoch === this.connectionEpoch) {
      const diagnostics = this.service!.diagnosticsFor(this.hostId);
      diagnostics.markRecovery(RecoveryStage.FreshData);
      if (this.canChangeOption()) diagnostics.markRecovery(RecoveryStage.SafeToSend);
    }
    this.settlePublishedSend();
    const location: ChatCacheLocation | undefined = this.cacheTabId && this.worktreeId ?
      { tabId: this.cacheTabId, worktreeId: this.worktreeId } : undefined;
    if (!this.draft.retired && (!this.cacheCurrent || this.cacheCurrent())) {
      // write() cancels a disk read for this key. Defer only cache publication,
      // coalescing stream updates while the reading position is still loading.
      const publish = (): void => {
        // Check the verified Bot home at publication time, including after hydration.
        const home = this.botHome && !this.readOnly && this.botId ?
          snapshots.homeTarget(this.hostId, this.previewIdentity, this.botId) : undefined;
        const publishHome = this.botHome && !this.readOnly && !!this.botId && home === this.sessionId;
        this.service!.chatTails.write(this.hostId, this.sessionId, this.timeline.journalEpoch,
          ordered, location, publishHome ? this.botId : undefined, this.previewIdentity, this.hasOlder);
      };
      if (this.previewPending) {
        const current = this.chatCurrent;
        this.publishAfterPreview = () => {
          if (!current?.() || !this.cacheCurrent?.() || this.draft.retired) return;
          publish();
          if (this.reader.point) {
            this.service!.chatTails.savePosition(this.hostId, this.previewIdentity, this.sessionId, this.reader.point);
          }
        };
      } else {
        publish();
      }
    }
    if (scroll) {
      this.scheduleBottom();
    }
  }

  private updateContext(items: ChatItem[] = this.timeline.ordered()): void {
    let usage = this.chatOptions?.contextUsage?.current;
    for (const item of items) {
      if (item.body.kind === 'status' && item.body.contextClear) {
        usage = undefined;
      }
      const next = item.body.kind === 'turn' ? item.body.contextUsage : item.body.turnLifecycle?.contextUsage;
      if (next) {
        usage = mergeChatContext(usage, next);
      }
    }
    if (this.liveContext) {
      usage = mergeChatContext(usage, this.liveContext);
    }
    this.contextText = chatContextLabel(usage);
    this.contextDetails = chatContextDetails(usage);
  }

  private currentEffortLabel(): string {
    const effort = this.chatOptions?.current.effort?.trim() ?? '';
    if (!effort) {
      return '';
    }
    const matched = this.effortChoices().find(choice => choice.value === effort);
    return (matched?.label || effort).trim();
  }

  private contextSheetTrackColor(): ResourceColor {
    return this.theme === 'dark' ? '#3F3F46' : '#D4D4D8';
  }

  private contextSheetArcColor(): ResourceColor {
    switch (this.contextDetails.tone) {
      case 'danger':
        return $r('app.color.orca_status_failed');
      case 'warning':
        return $r('app.color.orca_status_working');
      default:
        return this.theme === 'dark' ? '#D4D4D8' : '#52525B';
    }
  }

  private canQueueCompact(): boolean {
    return this.queueWhileBusy() && this.capabilities?.includes(QUEUED_COMMANDS) === true;
  }

  private showCompactAction(): boolean {
    return !this.readOnly && this.chatOptions?.conversationCommands?.includes('compact') === true;
  }

  private canCompactNow(): boolean {
    return this.showCompactAction() && this.online && this.canWrite && this.active !== false &&
      !this.draft.retired && !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand &&
      !this.rewindBusy && !this.goalBusy && this.service !== undefined &&
      (!this.chatCurrent || this.chatCurrent()) &&
      (this.canQueueCompact() || (!this.working && !this.hostWorking && !this.prompts.length));
  }

  private triggerCompactFromContext(): void {
    if (!this.canCompactNow()) {
      return;
    }
    const queue = this.canQueueCompact() && (this.working || this.hostWorking || this.prompts.length > 0);
    const rpc = this.service!.rpcFor(this.hostId);
    const command = rpc.prepareConversationCommand(this.sessionId, this.timeline.fence, 'compact', undefined, queue);
    this.sendProblem = '';
    this.contextOpen = false;
    try {
      this.getUIContext().getPromptAction().showToast({
        message: localized(queue ? $r('app.string.context_detail_compact_queued') : $r('app.string.context_detail_compact_started'))
      });
    } catch {}
    this.submitCommand(command, false);
  }

  private async loadCapabilities(generation: number): Promise<void> {
    if (generation !== this.generation || (this.chatCurrent && !this.chatCurrent())) return;
    const request = ++this.statusRead;
    const rpc = this.service!.rpcFor(this.hostId);
    const session = this.sessionId;
    this.statusFailed = false;
    this.statusLoading = true;
    const status = await rpc.status().catch(() => undefined);
    if (request === this.statusRead && generation === this.generation) this.statusLoading = false;
    if ((this.chatCurrent && !this.chatCurrent()) ||
      request !== this.statusRead || generation !== this.generation || !this.visible || !this.online ||
      this.problem || this.sessionId !== session || this.service!.rpcFor(this.hostId) !== rpc) return;
    this.statusFailed = !status;
    if (!status) return;
    const capabilities = status.capabilities ?? [];
    this.capabilities = capabilities;
    this.refreshPredictions?.();
    this.phoneAttachments = capabilities.includes('agent-session.attachments.phone.v1');
    this.permissionModes = capabilities.includes('agent-session.permission-modes.v1');
    this.permissionOwn = capabilities.includes('agent-session.permission-own.v1');
    if (!this.stopChatStatus && capabilities.includes(CHAT_STATUS_FEED)) {
      const stream = this.questionStream;
      const connection = this.connectionEpoch;
      const host = this.hostId;
      this.stopChatStatus = rpc.observeChatStatus(this.sessionId, (status?: ChatStatus, confirmed: boolean = true) => {
        if (stream === this.questionStream && generation === this.generation && connection === this.connectionEpoch &&
          host === this.hostId && session === this.sessionId && this.visible && this.online &&
          !this.draft.retired && (!this.chatCurrent || this.chatCurrent()) && this.service!.rpcFor(this.hostId) === rpc) {
          this.showQuestion(status, confirmed);
          this.rewindBlocked = !!status?.rewindBlockedReason;
          if (this.rewindBlocked) this.rewindOpen = false;
        }
      });
    }
    if (this.timelineReady()) {
      if (this.draft.pendingSend && !this.draft.busy) this.checkSend();
      if (this.chatOptions) this.renderTimeline(false);
    }
  }

  // A failed binding waits for an explicit retry. Repainting the timeline must never retry it.
  private syncChatOptions(retry: boolean = false): void {
    if (this.changingOption || this.readOnly || this.problem || !this.online || !this.visible) return;
    const binding = this.rewindBinding();
    if (this.optionsBinding === binding || (!retry && this.optionsAttempt === binding)) return;
    this.loadChatOptions(this.generation).catch(() => {});
  }

  private async loadChatOptions(generation: number): Promise<void> {
    if (generation !== this.generation || !this.visible || !this.online || this.readOnly || this.problem ||
      (this.chatCurrent && !this.chatCurrent())) return;
    let binding = this.rewindBinding();
    if (this.optionsAttempt === binding && this.optionsPending) {
      await this.optionsPending;
      return;
    }
    const request = ++this.optionsRequest;
    const host = this.hostId;
    const session = this.sessionId;
    const epoch = this.connectionEpoch;
    let options: ChatOptions | undefined = undefined;
    // A fence can move before its repaint. Catch up once, never follow a different session.
    for (let attempt = 0; attempt < 2; attempt++) {
      binding = this.rewindBinding();
      this.optionsAttempt = binding;
      this.optionsLoading = true;
      this.optionsFailed = false;
      this.optionsBinding = '';
      try {
        const rpc = this.service!.rpcFor(host);
        this.optionsPending = rpc.readChatOptions(session).catch(() => undefined);
        options = await this.optionsPending;
      } catch {
        options = undefined;
      } finally {
        if (request === this.optionsRequest) {
          this.optionsPending = undefined;
          this.optionsLoading = false;
        }
      }
      if (generation !== this.generation || request !== this.optionsRequest || !this.visible || !this.online ||
        this.problem || this.readOnly || this.hostId !== host || this.sessionId !== session ||
        this.connectionEpoch !== epoch || (this.chatCurrent && !this.chatCurrent())) return;
      if (binding === this.rewindBinding()) break;
      if (attempt === 1 || !options) {
        this.optionsFailed = true;
        return;
      }
    }
    if (!options?.current || typeof options.current !== 'object' ||
      Array.isArray(options.current) || (options.acceptsImages !== undefined && typeof options.acceptsImages !== 'boolean')) {
      options = undefined;
    } else if (!Array.isArray(options.models)) {
      options.models = [];
    }
    this.optionsBinding = options ? binding : '';
    this.optionsFailed = !options;
    this.chatOptions = options;
    if (this.capabilities) {
      this.updateMention(this.draft.text, this.mentionCaret, true);
      if (this.draft.pendingSend && !this.draft.busy) this.checkSend();
    } else if (this.statusFailed) {
      this.loadCapabilities(generation).catch(() => {});
    }
    if (this.wantsCommands()) {
      this.loadCommands();
    }
    this.renderTimeline(false);
    if (this.optionOpen && ['model', 'effort'].includes(this.optionKind)) {
      this.loadModelCatalog();
    }
  }

  private models(): ChatModelChoice[] {
    return mergeCatalogModels(this.chatOptions?.models ?? [], this.catalog);
  }

  private async loadModelCatalog(): Promise<void> {
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    if (!this.online || !this.agent || !this.capabilities?.some(value =>
      [MODEL_CATALOG, MODEL_SAVED, MODEL_PROGRESS, MODEL_EFFORTS].includes(value))) {
      return;
    }
    const request = ++this.catalogRequest;
    const params: ModelCatalogParams = { agent: this.agent, sessionId: this.sessionId,
      selectedModel: this.capabilities.includes(MODEL_EFFORTS) ? this.chatOptions?.current.model || undefined : undefined };
    const rpc = this.service!.rpcFor(this.hostId);
    this.catalogLoading = true;
    try {
      let result = await rpc.modelCatalog(params);
      for (let attempt = 0; request === this.catalogRequest && valid(); attempt++) {
        if (result.origin !== 'unknown') {
          this.catalog = result;
        }
        if (!result.listingInProgress || !this.capabilities.includes(MODEL_PROGRESS) || attempt >= 2 ||
          !this.optionOpen || !['model', 'effort'].includes(this.optionKind)) {
          break;
        }
        params.waitForListing = true;
        result = await rpc.modelCatalog(params);
      }
    } catch {
      // The per-chat options remain available when the host cannot provide a separate catalog.
    } finally {
      if (request === this.catalogRequest) {
        this.catalogLoading = false;
      }
    }
  }

  private rewindBinding(): string {
    return JSON.stringify([this.hostId, this.sessionId, this.connectionEpoch, this.timeline.journalEpoch,
      this.timeline.fence, this.generation]);
  }

  private rewindableIds(items: ChatItem[]): Set<string> {
    const options = this.chatOptions;
    if (this.readOnly || !options?.rewind?.supported || this.optionsBinding !== this.rewindBinding()) {
      return new Set<string>();
    }
    const epoch = this.timeline.journalEpoch;
    const confirmed = items.filter(item => !this.timeline.isPreview(item.itemId));
    const boundary = [options.contextUsage?.contextFloor, options.threadGoal?.contextFloor,
      options.reportedThreadGoal?.contextFloor].find(position => position?.epoch === epoch);
    return rewindTargets(confirmed, rewindFloor(confirmed, epoch, boundary), this.timeline.submissionHistory(),
      options.rewind.portable === true);
  }

  private canRewind(): boolean {
    const cursor = this.timeline.liveCursor;
    return this.visible && !this.readOnly && this.timelineReady() && this.promptReady &&
      this.optionsBinding === this.rewindBinding() &&
      !!cursor && cursor.epoch === this.journalEpoch && Number.isSafeInteger(cursor.sequence) && cursor.sequence >= 0 &&
      this.timeline.fence > 0 && this.canChangeOption() && this.capabilities?.includes(PHONE_REWIND) === true &&
      this.chatOptions?.rewind?.supported === true && !this.rewindBlocked && !this.working && !this.hostWorking &&
      !this.workBusy && !this.queueBusy && !this.prompts.length && !this.queued.length && !this.editing &&
      !this.picking && !this.dictating && !this.draft.unconfirmedRewindEpoch;
  }

  private async offerRewind(id: string): Promise<void> {
    const item = this.currentRewindItem(id);
    if (!item) {
      if (this.canRewind()) {
        this.sendProblem = localized($r('app.string.agent22_rewind_unavailable'));
      }
      return;
    }
    this.rewindItemId = id;
    this.rewindVersion = this.rewindStamp(item);
    const scope = ++this.rewindScope;
    const generation = this.generation;
    this.rewindFiles = undefined;
    this.rewindOpen = true;
    this.rewindChecking = this.capabilities?.includes(REWIND_FILES) === true;
    if (!this.rewindChecking) {
      return;
    }
    try {
      const result = await this.service!.rpcFor(this.hostId).rewindCheckpoint(this.sessionId, id);
      if (scope === this.rewindScope && generation === this.generation && this.rewindOpen &&
        (!this.chatCurrent || this.chatCurrent()) && this.canWrite) {
        this.rewindFiles = result.canRestoreFiles;
      }
    } catch {
      // Chat rewind is offered independently from the file snapshot read.
    } finally {
      if (scope === this.rewindScope && generation === this.generation) {
        this.rewindChecking = false;
      }
    }
  }

  private rewindStamp(item: ChatItem): string {
    return JSON.stringify([this.rewindBinding(), this.timeline.liveCursor?.sequence, item.itemId, item.sequence,
      item.revision]);
  }

  private currentRewindItem(id: string, expected?: string): ChatItem | undefined {
    const item = this.messages.get(id)?.item;
    if (!item || !this.canRewind() || this.timeline.isPreview(id) ||
      (expected !== undefined && expected !== this.rewindStamp(item))) return undefined;
    return this.rewindableIds(Array.from(this.messages.values()).map(entry => entry.item)).has(id) ? item : undefined;
  }

  private async rewind(): Promise<void> {
    const item = this.currentRewindItem(this.rewindItemId, this.rewindVersion);
    const expectedEpoch = this.timeline.journalEpoch;
    if (!this.rewindOpen || this.rewindChecking || !item) {
      this.rewindOpen = false;
      return;
    }
    const generation = this.generation;
    this.rewindOpen = false;
    const draft = this.draft;
    const version = draft.version;
    const owner = this.chatCurrent;
    const valid = (): boolean => this.draft === draft && !draft.retired && this.visible && this.online &&
      this.active !== false && this.canWrite && !this.readOnly && (!owner || owner());
    if (!valid()) return;
    this.rewindBusy = true;
    this.draft.busy = true;
    this.rewindCheckedEpoch = '';
    this.rewindStatusFailed = false;
    this.draft.unconfirmedRewindEpoch = expectedEpoch;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).rewindChat(this.sessionId, this.timeline.fence, {
        itemId: item.itemId, expectedEpoch
      });
      if (!valid()) return;
      if (result?.ok === false && result.refusal?.code &&
        !['agent_session_operation_unknown', 'agent_session_operation_expired'].includes(result.refusal.code)) {
        this.draft.unconfirmedRewindEpoch = '';
        if (valid()) {
          this.sendProblem = chatRefusalMessage(result.refusal.code);
        }
      } else if (result?.ok === true && result.value?.itemId === item.itemId && result.value.epoch &&
        result.value.epoch !== expectedEpoch) {
        this.draft.unconfirmedRewindEpoch = '';
        this.service!.chatTails.remove(this.hostId, this.sessionId);
        if (draft.version === version) restoreRewindDraft(draft, item, MAX_DRAFT_ATTACHMENTS, localized($r('app.string.agent22_media_image')));
      } else if (valid()) {
        this.sendProblem = localized($r('app.string.agent22_rewind_unknown'));
      }
    } catch {
      if (valid()) {
        this.sendProblem = localized($r('app.string.agent22_rewind_unknown'));
      }
    } finally {
      draft.busy = false;
      if (generation === this.generation) this.rewindBusy = false;
      if (valid() && generation === this.generation) await this.load();
    }
  }

  private canReleasePendingRewind(): boolean {
    return this.online && !this.rewindStatusChecking && canReleaseRewind(this.draft.unconfirmedRewindEpoch,
      this.rewindCheckedEpoch, this.rewindCheckedConnection, this.connectionEpoch);
  }

  private async checkPendingRewind(): Promise<void> {
    const pending = this.draft.unconfirmedRewindEpoch;
    if (!pending || !this.online || this.rewindBusy || this.rewindStatusChecking) {
      return;
    }
    const draft = this.draft;
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => this.draft === draft && !draft.retired && this.visible && this.online &&
      this.active !== false && this.canWrite && !this.readOnly && (!owner || owner());
    if (!valid()) return;
    const connection = this.connectionEpoch;
    this.rewindCheckedEpoch = '';
    this.rewindStatusChecking = true;
    this.rewindStatusFailed = false;
    try {
      const result = await this.service!.rpcFor(this.hostId)
        .readChat({ sessionId: this.sessionId, direction: 'tail', limit: 1 });
      if (!valid() || !this.visible || !this.online || connection !== this.connectionEpoch ||
        pending !== this.draft.unconfirmedRewindEpoch) {
        return;
      }
      const page = result?.page;
      if (!result?.ok || !page?.epoch || (page.sessionId && page.sessionId !== this.sessionId)) {
        this.rewindStatusFailed = true;
        return;
      }
      if (this.sendProblem === localized($r('app.string.agent22_rewind_unknown'))) {
        this.sendProblem = '';
      }
      if (page.epoch === pending) {
        this.rewindCheckedEpoch = page.epoch;
        this.rewindCheckedConnection = connection;
      } else {
        await this.load();
        if (valid()) this.rewindStatusFailed = !!this.draft.unconfirmedRewindEpoch;
      }
    } catch {
      if (valid()) this.rewindStatusFailed = true;
    } finally {
      if (generation === this.generation) this.rewindStatusChecking = false;
    }
  }

  private confirmPendingRewindRelease(): void {
    if (!this.canReleasePendingRewind()) {
      return;
    }
    const draft = this.draft;
    const owner = this.chatCurrent;
    const valid = (): boolean => this.draft === draft && !draft.retired && this.visible && this.online &&
      this.active !== false && this.canWrite && !this.readOnly && (!owner || owner());
    const connection = this.connectionEpoch;
    const pending = this.draft.unconfirmedRewindEpoch;
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.agent22_rewind_release')),
      message: localized($r('app.string.agent22_rewind_release_confirm')),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.agent22_rewind_release')), action: () => {
        if (valid() && connection === this.connectionEpoch &&
          pending === this.draft.unconfirmedRewindEpoch && this.canReleasePendingRewind()) {
          this.draft.unconfirmedRewindEpoch = '';
          this.rewindCheckedEpoch = '';
          if (this.sendProblem === localized($r('app.string.agent22_rewind_unknown'))) {
            this.sendProblem = '';
          }
        }
      } }
    });
  }

  private showQuestion(status?: ChatStatus, confirmed: boolean = true): void {
    if (this.draft.retired) return;
    // A skip receipt can revoke a question before the first snapshot, never authorize it.
    if (status?.sessionId === this.sessionId && status.asyncQuestionsSkippedThrough) {
      this.draft.retiredQuestions.add(status.asyncQuestionsSkippedThrough);
    }
    if (!confirmed) {
      // Keep just the pending ID for journal invalidation. Neither the selection nor its callbacks survive a gap.
      this.lastStatus = undefined;
      this.asyncQuestion = undefined;
      this.questionChoice = -1;
      this.questionVersion++;
      return;
    }
    const blockedChanged = !!this.lastStatus?.awaitsBlockingQuestion !== !!status?.awaitsBlockingQuestion;
    const previous = this.asyncQuestion?.itemId || this.draft.pendingQuestion;
    if (previous && previous !== status?.awaitsQuestion?.itemId) this.draft.retiredQuestions.add(previous);
    this.lastStatus = status;
    const row = this.messages.get(status?.awaitsQuestion?.itemId ?? '');
    const candidate = currentAsyncQuestion(status, this.sessionId, row?.preview ? undefined : row?.item);
    if (candidate && this.timeline.wasRemoved(candidate.itemId)) this.draft.retiredQuestions.add(candidate.itemId);
    const question = candidate && !this.draft.retiredQuestions.has(candidate.itemId) ? candidate : undefined;
    if (this.journalEpoch) this.draft.pendingQuestion = question?.itemId ?? '';
    if (blockedChanged || JSON.stringify(this.asyncQuestion) !== JSON.stringify(question)) {
      this.questionChoice = -1;
      this.questionVersion++;
      this.asyncQuestion = question;
    }
  }

  private questionKey(question: AsyncQuestion): string {
    return JSON.stringify([this.previewIdentity, this.sessionId, question.itemId]);
  }

  private questionReady(question: AsyncQuestion): boolean {
    return !!question && !this.draft.retired && !this.lastStatus?.awaitsBlockingQuestion &&
      !this.draft.retiredQuestions.has(question.itemId) && this.visible && this.active && !this.readOnly && this.timelineReady() && this.promptReady &&
      !this.prompts.length && !this.promptBusy && this.canChangeOption() && !this.skippingQuestion &&
      !this.problem && !!this.previewIdentity && this.activeEpoch === this.connectionEpoch &&
      this.timeline.fence > 0 && this.asyncQuestion === question && question.itemId !== this.skippedQuestion &&
      this.draft.handledQuestion !== this.questionKey(question);
  }

  private async answerQuestion(question: AsyncQuestion, skip: boolean): Promise<void> {
    if (!this.questionReady(question) || (skip && !this.capabilities?.includes(SKIP_ASYNC_QUESTIONS))) return;
    const text = questionReply(question, this.questionChoice);
    if (!skip && !text) return;
    const host = this.service!.getHostSnapshot(this.hostId);
    if (host?.state !== ConnectionState.Connected || host.fault?.action === 'pair' ||
      host.connectionEpoch !== this.connectionEpoch || pairingScope(host.profile) !== this.previewIdentity) return;
    const generation = this.generation;
    const draft = this.draft;
    const key = this.questionKey(question);
    const revision = this.questionVersion;
    const journal = this.journalEpoch;
    const current = (): boolean => this.visible && this.active && this.online && generation === this.generation &&
      (!this.chatCurrent || this.chatCurrent()) && !draft.retired && revision === this.questionVersion && journal === this.journalEpoch &&
      this.asyncQuestion === question && this.questionKey(question) === key;
    const handled = (): void => {
      if (draft.retired) return;
      draft.handledQuestion = key;
      draft.retiredQuestions.add(question.itemId);
    };
    this.skippingQuestion = true;
    draft.busy = true;
    this.sendProblem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (skip) {
        const result = await rpc.skipAsyncQuestions(this.sessionId, question.itemId);
        if (result.ok) {
          handled();
          if (current()) this.skippedQuestion = question.itemId;
        } else if (current()) {
          this.sendProblem = localized($r('app.string.agent22_question_unknown'));
        }
      } else {
        // Use an independent operation with a bounded deadline. Never replace, send or settle the composer's draft.
        const message = rpc.prepareChatMessage(this.sessionId, this.timeline.fence, text, [], [], this.queueWhileBusy());
        const result = await rpc.sendChat(message, false);
        const code = result.refusal?.code;
        if (result.ok || !code || code === 'agent_session_operation_unknown' ||
          code === 'agent_session_operation_in_progress') handled();
        if (current()) {
          this.timeline.trackFence(result.fence);
          if (this.optionsAttempt) this.syncChatOptions();
          if (!result.ok) this.sendProblem = chatRefusalMessage(code);
        }
      }
    } catch (error) {
      if (this.deliveryUncertain(error as Error)) handled();
      if (current()) this.sendProblem = localized(skip ? $r('app.string.agent22_question_unknown') :
        $r('app.string.send_recorded_unknown'));
    } finally {
      draft.busy = false;
      if (generation === this.generation) this.skippingQuestion = false;
    }
  }

  private goal(): ThreadGoal | null {
    return this.liveGoal;
  }

  private updateGoal(items: ChatItem[] = this.timeline.ordered()): void {
    this.liveGoal = currentThreadGoal(items, this.timeline.journalEpoch,
      this.chatOptions?.threadGoal ?? this.chatOptions?.reportedThreadGoal);
  }

  private goalStatusChange(): string {
    const status = this.goal()?.status ?? '';
    return status === 'active' ? 'paused' : ['paused', 'blocked', 'usageLimited'].includes(status) ? 'active' : '';
  }

  private goalStatusLabel(status: string): string {
    switch (status) {
      case 'active': return localized($r('app.string.agent22_goal_active'));
      case 'paused': return localized($r('app.string.agent22_goal_paused'));
      case 'blocked': return localized($r('app.string.agent22_goal_blocked'));
      case 'usageLimited': return localized($r('app.string.agent22_goal_limit'));
      case 'budgetLimited': return localized($r('app.string.agent22_goal_budget'));
      case 'complete': return localized($r('app.string.agent22_goal_complete'));
      default: return localized($r('app.string.agent22_goal_status_unknown'));
    }
  }

  private async changeGoal(change: GoalChange): Promise<void> {
    if (!this.canChangeOption() || this.goalBusy || !this.chatOptions?.threadGoal ||
      !this.capabilities?.includes(PHONE_THREAD_GOAL) || (change.kind === 'set' && !change.objective)) {
      return;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    if (!valid()) return;
    this.goalBusy = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).changeThreadGoal(this.sessionId, this.timeline.fence, change);
      if (valid()) {
        this.timeline.trackFence(result.fence);
        if (!result.ok) {
          this.sendProblem = chatRefusalMessage(result.refusal?.code);
        }
        await this.loadChatOptions(generation);
      }
    } catch {
      if (valid()) {
        this.sendProblem = localized($r('app.string.agent22_goal_unknown'));
        await this.loadChatOptions(generation);
      }
    } finally {
      if (generation === this.generation) this.goalBusy = false;
    }
  }

  private async requestMcp(operation: McpOperation): Promise<void> {
    if ((this.chatCurrent && !this.chatCurrent()) ||
      this.readOnly || !this.canWrite || !this.online || this.mcpBusy || !this.capabilities?.includes(CHAT_MCP)) {
      return;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    if (!valid()) return;
    this.mcpBusy = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).chatMcp(this.sessionId, operation);
      if (valid()) {
        if (result.status === 'failed') {
          this.sendProblem = result.message || localized($r('app.string.agent22_mcp_failed'));
        } else {
          this.mcp = result;
          this.mcpCallback = '';
        }
      }
    } catch {
      if (valid()) {
        this.sendProblem = localized($r('app.string.agent22_mcp_unknown'));
      }
    } finally {
      if (generation === this.generation) this.mcpBusy = false;
    }
  }

  private async setChatOption(key: string, value: string): Promise<boolean> {
    if ((this.chatCurrent && !this.chatCurrent()) ||
      !this.online || !this.canWrite || this.draft.busy || this.changingOption ||
      this.draft.pendingSend || this.draft.pendingCommand) {
      return false;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    const version = this.windowVersion;
    if (!valid()) return false;
    this.changingOption = true;
    if (key === 'model') {
      this.modelRevision++;
      this.optionsRequest++;
      this.optionsPending = undefined;
      this.optionsLoading = false;
      this.optionsFailed = false;
      this.optionsBinding = '';
    }
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).setChatOption(this.sessionId, this.timeline.fence, key, value);
      if (!valid()) {
        return false;
      }
      if (version === this.windowVersion) {
        this.timeline.trackFence(result.fence);
      }
      if (result.ok) {
        await this.loadChatOptions(generation);
        return valid();
      } else {
        this.sendProblem = chatRefusalMessage(result.refusal?.code);
        if (result.refusal?.code === 'agent_session_checkpoint_stale') {
          await this.load();
        }
      }
    } catch (error) {
      if (valid()) {
        this.sendProblem = friendlyError(error as Error, localized($r('app.string.switch_failed')));
      }
    } finally {
      if (generation === this.generation) this.changingOption = false;
      if (key === 'model' && valid() && !this.optionsBinding && !this.optionsFailed) {
        this.loadChatOptions(generation).catch(() => {});
      } else if (valid() && this.optionsAttempt) {
        this.syncChatOptions();
      }
    }
    return false;
  }

  private canReadUsage(): boolean {
    return this.chatOptions?.accountUsage === true && this.capabilities?.includes(CHAT_ACCOUNT_USAGE) === true;
  }

  private effortChoices(): ChatOptionChoice[] {
    const model = this.models().find(row => row.id === this.chatOptions?.current.model);
    return modelEfforts(model);
  }

  private filteredSlashChoices(query: string = composerToken(this.draft.text)?.query ?? '', kind: string = ''): SlashCommand[] {
    const choices: SlashCommand[] = [];
    if (this.chatOptions?.models.length) {
      choices.push({ name: 'model', kind: 'command', description: localized($r('app.string.cmd_model')) });
    }
    if (this.effortChoices().length) {
      choices.push({ name: 'effort', kind: 'command', description: localized($r('app.string.cmd_effort')) });
    }
    if (this.chatOptions?.current.interactionMode) {
      choices.push({ name: 'plan', kind: 'command', description: localized($r('app.string.cmd_plan')) });
      choices.push({ name: 'default', kind: 'command', description: localized($r('app.string.cmd_default')) });
    }
    if (this.canReadUsage()) {
      choices.push({ name: 'usage', kind: 'command', description: localized($r('app.string.cmd_usage')) });
    }
    if (this.chatOptions?.conversationCommands?.includes('compact')) {
      choices.push({ name: 'compact', kind: 'command', description: localized($r('app.string.cmd_compact')),
        argumentHint: this.chatOptions.compactInstructions ? localized($r('app.string.cmd_compact_hint')) : undefined });
    }
    if (this.chatOptions?.conversationCommands?.includes('clear')) {
      choices.push({ name: 'clear', kind: 'command', description: localized($r('app.string.cmd_clear')) });
      if (this.agent === 'codex' || this.agent === 'antigravity') {
        choices.push({ name: 'new', kind: 'command', description: localized($r('app.string.cmd_new')) });
      }
    }
    const owned = ['model', 'effort', 'usage', 'clear', 'compact', 'new', 'plan', 'default', 'mcp'];
    for (const command of this.commands) {
      const name = command.name.replace(/^\//, '');
      if (!/^[a-zA-Z0-9_-]+$/.test(name) || owned.includes(name) || choices.some(entry => entry.name === name)) {
        continue;
      }
      choices.push({ name, kind: command.kind, description: command.description, argumentHint: command.argumentHint });
    }
    return choices.filter(choice => (!kind || choice.kind === kind) &&
      (choice.name.toLowerCase().includes(query) || (choice.description ?? '').toLowerCase().includes(query)));
  }

  private slashChoices(query: string = composerToken(this.draft.text)?.query ?? '', kind: string = '',
    limit: number = 8): SlashCommand[] {
    return this.filteredSlashChoices(query, kind).slice(0, limit);
  }

  private skillCount(): number {
    if (this.commandsLoading || !this.commands.length) {
      return 0;
    }
    return this.filteredSlashChoices('', 'skill').length;
  }

  private skillCountLabel(): string {
    const count = this.skillCount();
    return count > 0 ? count.toString() : '';
  }

  private wantsCommands(): boolean {
    return this.slashOpen || (this.optionOpen && ['commands', 'skills'].includes(this.optionKind));
  }

  private async loadCommands(attempt: number = 0): Promise<void> {
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    const request = ++this.commandRequest;
    if (this.readOnly || !this.online || !this.visible || !this.wantsCommands()) {
      return;
    }
    this.commandsLoading = true;
    try {
      const reply = await this.service!.rpcFor(this.hostId).chatCommands(this.sessionId);
      if (!valid() || request !== this.commandRequest || !this.wantsCommands()) {
        return;
      }
      if (reply.commands) {
        this.commands = reply.commands;
      }
      if (reply.commandsPending && attempt < 3) {
        this.commandTimer = setTimeout(() => {
          if (valid() && request === this.commandRequest && this.wantsCommands()) {
            this.loadCommands(attempt + 1);
          }
        }, 700);
      }
    } catch (_) {
      // Older hosts can still publish a catalog in the chat stream or provide session options.
    } finally {
      if (request === this.commandRequest) {
        this.commandsLoading = false;
      }
    }
  }

  private openCommandMenu(): void {
    if (this.readOnly || !this.online || this.slashOpen) {
      return;
    }
    this.slashOpen = true;
    this.loadCommands();
  }

  private closeCommandMenu(): void {
    this.slashOpen = false;
    this.commandRequest++;
    clearTimeout(this.commandTimer);
    this.commandsLoading = false;
  }

  private canInsertSlash(): boolean {
    return !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand &&
      (!this.draft.text.trim() || composerToken(this.draft.text)?.kind === 'slash');
  }

  private predictionPreference(): void {
    this.suggestionCleared = true;
    this.candidate = undefined;
    this.refreshPredictions?.();
  }

  private suggestionValue(): string {
    const candidate = this.candidate;
    if (!this.predictionsEnabled || !candidate || this.suggestionCleared || this.agent !== 'codex' ||
      !this.capabilities?.includes(PROMPT_SUGGESTION) || candidate.edit !== this.draft.version ||
      !this.active || !this.visible || !this.canWrite || !this.timelineReady() || !this.promptReady ||
      this.activeEpoch !== this.connectionEpoch || this.problem || this.working || this.hostWorking ||
      this.queued.length || this.queuedCount > 0 || this.queueBusy || this.editing || this.queuePaused ||
      this.prompts.length || this.asyncQuestion || this.draft.pendingQuestion || this.lastStatus?.awaitsBlockingQuestion ||
      this.lastStatus?.awaitsQuestion || this.promptBusy || this.draft.retired || this.draft.composing ||
      this.optionOpen || this.slashOpen || this.changingOption || this.rewindBusy || this.draft.unconfirmedRewindEpoch) return '';
    return canShowPromptSuggestion(candidate.text, this.online, this.readOnly, this.draft.text, this.draft.attachments.length,
      this.draft.busy || this.picking || this.dictating, !!this.draft.pendingSend, !!this.draft.pendingCommand,
      this.draft.sending) ? candidate.text : '';
  }

  private acceptSuggestion(token: string): void {
    const value = this.suggestionValue();
    if (!value || !token || token !== this.candidate?.token) return;
    const host = this.service!.getHostSnapshot(this.hostId);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== this.connectionEpoch ||
      host.fault?.action === 'pair' || !this.previewIdentity || pairingScope(host.profile) !== this.previewIdentity) return;
    if (acceptPromptSuggestion(this.draft, value)) this.suggestionCleared = true;
  }

  private composerChanged(text: string, caret: number): void {
    if (text.length > 0) {
      this.suggestionCleared = true;
    }
    const token = caret === text.length ? composerToken(text) : undefined;
    if (token?.kind === 'slash') {
      if (!this.slashOpen) {
        this.openCommandMenu();
      }
    } else if (this.slashOpen) {
      this.closeCommandMenu();
    }
    this.updateMention(text, caret);
  }

  private clearMentions(): void {
    clearTimeout(this.fileTimer);
    this.fileRequest++;
    this.mention = undefined;
    this.mentionDraft = '';
    this.fileMatches = [];
    this.botMatches = [];
  }

  private updateMention(text: string, caret: number, refresh: boolean = false): void {
    if (!refresh && caret === this.mentionCaret && text === this.mentionDraft) {
      return;
    }
    this.mentionCaret = caret;
    this.clearMentions();
    if ((this.chatCurrent && !this.chatCurrent()) || !this.canWrite ||
      !this.visible || !this.online || this.readOnly || this.draft.busy ||
      this.draft.pendingSend || this.draft.pendingCommand) {
      return;
    }
    const mention = chatMentionAt(text, caret, (this.mentionBots ?? []).map(bot => bot.name));
    if (!mention) {
      return;
    }
    this.mention = mention;
    this.mentionDraft = text;
    const request = this.fileRequest;
    if (this.capabilities?.includes(BOTS_MOBILE)) {
      this.matchBots(mention, request);
    }
    if (this.worktreeId && !/\s/.test(mention.query)) {
      const owner = this.chatCurrent;
      const valid = (): boolean => request === this.fileRequest && (!owner || owner()) &&
        this.active !== false && this.visible && this.online && this.canWrite && !this.readOnly;
      this.fileTimer = setTimeout(() => {
        if (!valid()) return;
        this.service!.rpcFor(this.hostId).workspace.searchFiles('id:' + this.worktreeId, mention.query).then(paths => {
          if (valid()) {
            this.fileMatches = paths;
          }
        }).catch(() => {});
      }, 220);
    }
  }

  private showMatchingBots(bots: DesktopBot[], query: string): void {
    this.botMatches = bots.filter(bot => bot.id !== this.botId && botMentionRank(bot.name, query) >= 0)
      .sort((left, right) => botMentionRank(left.name, query) - botMentionRank(right.name, query))
      .slice(0, 8);
  }

  private async matchBots(mention: ChatMention, request: number): Promise<void> {
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    if (this.mentionBots) {
      this.showMatchingBots(this.mentionBots, mention.query);
      return;
    }
    const generation = this.generation;
    const reading = this.mentionBotsRead ?? this.service!.rpcFor(this.hostId).listBots()
      .then(list => list.botsEnabled === false ? [] : list.bots.filter(bot => botMentionToken(bot.id, bot.name) !== undefined));
    this.mentionBotsRead = reading;
    try {
      const bots = await reading;
      if (valid() && generation === this.generation) {
        this.mentionBots = bots;
        if (request === this.fileRequest) {
          this.showMatchingBots(bots, mention.query);
        }
      }
    } catch (_) {
      // A host without a reachable Bot catalog can still suggest workspace files.
    } finally {
      if (this.mentionBotsRead === reading) {
        this.mentionBotsRead = undefined;
      }
    }
  }

  private applyMention(mention: ChatMention, token: string): void {
    const change = replaceChatMention(this.draft.text, mention, token);
    this.draft.replaceText(change.raw, change.caret);
    this.clearMentions();
  }

  private canApplyMention(): boolean {
    return this.online && this.mention !== undefined && this.mentionDraft === this.draft.text &&
      !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand;
  }

  private insertBotReference(bot: DesktopBot): void {
    const token = botMentionToken(bot.id, bot.name);
    if (this.canApplyMention() && !bot.paused && token) {
      this.applyMention(this.mention!, token);
    }
  }

  private useSlash(command: SlashCommand): void {
    if (this.canInsertSlash()) {
      this.draft.replaceText('/' + command.name + (command.argumentHint ? ' ' : ''));
      this.closeCommandMenu();
    }
  }

  private async insertFileReference(path: string): Promise<void> {
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    const version = this.draft.version;
    const text = this.draft.text;
    const mention = this.mention;
    const request = this.fileRequest;
    if (!mention || !this.worktreeId || !this.canApplyMention()) {
      return;
    }
    try {
      const exists = await this.service!.rpcFor(this.hostId).workspace.fileExists('id:' + this.worktreeId, path);
      if (!valid() || !this.canApplyMention() || version !== this.draft.version || request !== this.fileRequest || text !== this.draft.text) {
        return;
      }
      if (exists) {
        this.rememberFileReference(path);
        this.applyMention(mention, workspaceReference(path));
      } else {
        this.sendProblem = localized($r('app.string.file_not_found'));
      }
    } catch (error) {
      if (valid() && request === this.fileRequest) {
        this.sendProblem = friendlyError(error as Error, localized($r('app.string.file_ref_failed')));
      }
    }
  }

  private rememberFileReference(path: string): void {
    const reference = workspaceReference(path);
    if (!this.draft.fileReferences.includes(reference)) {
      this.draft.fileReferences = [...this.draft.fileReferences, reference];
    }
  }

  private canChangeOption(): boolean {
    return (!this.chatCurrent || this.chatCurrent()) &&
      this.online && this.canWrite && !this.draft.busy && !this.changingOption && !this.rewindBusy && !this.goalBusy &&
      !this.draft.pendingSend && !this.draft.pendingCommand;
  }

  private permissionChoices(): ChatPermissionChoice[] {
    if (!this.permissionModes || !this.chatOptions?.current.permissionMode) {
      return [];
    }
    const model = this.chatOptions.models.find(row => row.id === this.chatOptions?.current.model);
    return chatPermissions(this.agent, model, this.permissionOwn);
  }

  private optionTitle(): string {
    switch (this.optionKind) {
      case 'add': return localized($r('app.string.option_add'));
      case 'files': return localized($r('app.string.option_files'));
      case 'commands': return localized($r('app.string.option_commands'));
      case 'skills': return localized($r('app.string.option_skills'));
      case 'model': return localized($r('app.string.option_model'));
      case 'effort': return localized($r('app.string.option_effort'));
      case 'mcp': return localized($r('app.string.agent22_mcp_title'));
      case 'goal': return localized($r('app.string.agent22_goal_title'));
      default: return this.agent === 'codex' ? 'Codex' : this.agent === 'claude' ? 'Claude Code' : localized($r('app.string.option_session'));
    }
  }

  private openOptionPage(page: ComposerPage): void {
    if (page === 'add' && !this.optionOpen) this.attachmentTicket = attachmentTiming.begin();
    this.getUIContext().getFocusController().clearFocus();
    this.cancelSheetSearch();
    this.optionQuery = '';
    this.optionKind = page;
    this.optionOpen = true;
    this.sendProblem = '';
    if (page === 'add' && this.canWrite) this.syncChatOptions(true);
    if (page === 'add' && this.statusFailed) {
      this.loadCapabilities(this.generation).catch(() => {});
    } else if (page === 'files') {
      this.searchSheetFiles('');
    } else if (page === 'model' || page === 'effort') {
      this.loadModelCatalog();
    } else if (page === 'mcp') {
      this.requestMcp({ action: 'status' });
    } else if (page === 'goal') {
      this.goalText = this.goal()?.objective ?? '';
    }
    if (this.wantsCommands()) {
      this.loadCommands();
    }
  }

  private optionClosed(): void {
    this.cancelSheetSearch();
    const target = this.pickerTarget;
    this.pickerTarget = undefined;
    if (target && !target()) {
      this.afterOptionClose = undefined;
      return;
    }
    const action = this.afterOptionClose;
    this.afterOptionClose = undefined;
    if (this.visible) {
      action?.();
    }
  }

  private closeOptionFor(action: () => void): void {
    if (this.optionKind === 'add') {
      const host = this.hostId;
      const session = this.sessionId;
      const identity = this.previewIdentity;
      const draft = this.draft;
      const ui = this.getUIContext();
      draft.traceAttachment('tap');
      this.pickerTarget = (): boolean => {
        draft.traceAttachment('sheet-closed');
        const live = this.service!.getHostSnapshot(host);
        if (this.visible && this.hostId === host && this.sessionId === session && this.draft === draft &&
          !draft.retired && identity && identity === this.previewIdentity &&
          live?.fault?.action !== 'pair' && pairingScope(live?.profile) === identity) return true;
        const message = draft.attachmentProblem('target');
        if (this.visible) this.sendProblem = message;
        try { ui.getPromptAction().showToast({ message }); } catch {}
        return false;
      };
    }
    this.afterOptionClose = action;
    this.optionOpen = false;
  }

  private cancelSheetSearch(): void {
    clearTimeout(this.sheetTimer);
    this.sheetRequest++;
    this.sheetLoading = false;
    this.sheetStatus = '';
    this.sheetFiles = [];
  }

  private searchSheetFiles(query: string): void {
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    this.cancelSheetSearch();
    this.sheetLoading = true;
    const request = this.sheetRequest;
    const rpc = this.service!.rpcFor(this.hostId).workspace;
    const selector = 'id:' + this.worktreeId;
    this.sheetTimer = setTimeout(async () => {
      try {
        if (!valid() || request !== this.sheetRequest || !this.optionOpen) return;
        const paths = await rpc.searchFiles(selector, query.trim());
        if (valid() && request === this.sheetRequest && this.optionOpen && this.online) {
          this.sheetFiles = paths;
        }
      } catch (error) {
        if (valid() && request === this.sheetRequest) {
          this.sheetStatus = friendlyError(error as Error, localized($r('app.string.file_read_failed')));
        }
      } finally {
        if (request === this.sheetRequest) {
          this.sheetLoading = false;
        }
      }
    }, 220);
  }

  private async addSheetFile(path: string): Promise<void> {
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    const request = this.sheetRequest;
    const version = this.draft.version;
    const text = this.draft.text;
    if (!this.online || !this.worktreeId || this.draft.busy || this.draft.pendingSend || this.draft.pendingCommand) {
      return;
    }
    try {
      const exists = await this.service!.rpcFor(this.hostId).workspace.fileExists('id:' + this.worktreeId, path);
      if (!valid() || version !== this.draft.version || request !== this.sheetRequest || !this.optionOpen || !this.online || text !== this.draft.text ||
        this.draft.busy || this.draft.pendingSend || this.draft.pendingCommand) {
        return;
      }
      if (exists) {
        const separator = text && !/\s$/.test(text) ? ' ' : '';
        this.rememberFileReference(path);
        this.draft.replaceText(text + separator + workspaceReference(path) + ' ');
        this.optionOpen = false;
      } else {
        this.sheetStatus = localized($r('app.string.file_not_found'));
      }
    } catch (error) {
      if (valid() && request === this.sheetRequest && this.optionOpen) {
        this.sheetStatus = friendlyError(error as Error, localized($r('app.string.file_ref_failed')));
      }
    }
  }

  private modelGroups(): ModelSection[] {
    return modelSections(this.models(), this.optionQuery, localized($r('app.string.model_group_other')));
  }

  @Builder
  modelHeading(title: string) {
    Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_secondary'))
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 }).backgroundColor($r('app.color.orca_raised'))
  }

  @Builder
  modelPicker() {
    if (this.effortChoices().length > 0) {
      Column({ space: 6 }) {
        Text($r('app.string.model_effort_title')).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_secondary'))
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.effortChoices(), (choice: ChatOptionChoice) => {
              Button(choice.label || choice.value, { type: ButtonType.Normal })
                .fontSize(14).height(38).borderRadius(10).padding({ left: 12, right: 12 })
                .backgroundColor(choice.value === this.chatOptions?.current.effort ?
                  $r('app.color.orca_accent') : $r('app.color.orca_raised'))
                .fontColor(choice.value === this.chatOptions?.current.effort ?
                  $r('app.color.orca_on_primary') : $r('app.color.orca_ink'))
                .enabled(this.canChangeOption()).accessibilitySelected(choice.value === this.chatOptions?.current.effort)
                .onClick(() => this.chooseOption('effort', choice.value, false))
            }, (choice: ChatOptionChoice) => JSON.stringify([choice.value, choice.label]))
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(12)
        .backgroundColor($r('app.color.orca_panel'))
    }
    if (this.catalogLoading) {
      this.optionNote(localized($r('app.string.agent22_model_loading')))
    } else if (!this.modelGroups().length) {
      this.optionNote(localized($r('app.string.no_matching_models')))
    }
    Row({ space: 6 }) {
      List({ scroller: this.modelScroller }) {
        ForEach(this.modelGroups(), (group: ModelSection) => {
          ListItemGroup({ header: this.modelHeading(group.title) }) {
            ForEach(group.items, (model: ChatModelChoice) => {
              ListItem() {
                this.optionRow(model.label || model.id, model.label !== model.id ? model.id : '', this.canChangeOption(),
                  () => this.chooseOption('model', model.id, false), model.id === this.chatOptions?.current.model)
              }
            }, (model: ChatModelChoice) => model.id)
          }.divider({ strokeWidth: 0.5, color: $r('app.color.orca_outline'), startMargin: 12 })
        }, (group: ModelSection) => JSON.stringify(group) + (this.chatOptions?.current.model ?? ''))
      }.sticky(StickyStyle.Header).layoutWeight(1).height('100%').borderRadius(12).clip(true)
        .scrollBar(BarState.Off).backgroundColor($r('app.color.orca_panel'))
      if (this.modelGroups().length > 1) {
        Scroll() {
          Column({ space: 4 }) {
            ForEach(this.modelGroups(), (group: ModelSection, index: number) => {
              Button(group.title, { type: ButtonType.Normal }).width(68).height(40).fontSize(12)
                .padding({ left: 3, right: 3 }).borderRadius(10).backgroundColor($r('app.color.orca_raised'))
                .fontColor($r('app.color.orca_accent')).accessibilityText(group.title)
                .onClick(() => this.modelScroller.scrollToIndex(index, false, ScrollAlign.START))
            }, (group: ModelSection, index: number) => index.toString() + ':' + group.title)
          }
        }.height('100%').width(68).scrollBar(BarState.Off).align(Alignment.Top)
      }
    }.layoutWeight(1).width('100%')
  }

  private chooseComposerCommand(command: SlashCommand): void {
    if (this.canInsertSlash()) {
      this.useSlash(command);
      this.optionOpen = false;
    }
  }

  private async chooseOption(key: string, value: string, close: boolean = true): Promise<void> {
    const draft = this.draft;
    const version = draft.version;
    const owner = this.chatCurrent;
    const text = draft.text;
    if (await this.setChatOption(key, value) && (!owner || owner()) && draft === this.draft) {
      if (key === 'model' && !close && this.optionOpen && this.optionKind === 'model') {
        this.loadModelCatalog();
      }
      if (close) {
        this.optionOpen = false;
      }
      if (version === draft.version && text === this.draft.text && commandInput(text)?.name === key) {
        this.draft.replaceText('');
      }
    }
  }

  private async handleCommand(text: string): Promise<boolean> {
    const input = commandInput(text);
    if (!input) {
      return false;
    }
    const name = input.name === 'new' && (this.agent === 'codex' || this.agent === 'antigravity') ? 'clear' : input.name;
    if (name === 'mcp' && !input.argument && this.capabilities?.includes(CHAT_MCP)) {
      this.draft.replaceText('');
      this.slashOpen = false;
      this.openOptionPage('mcp');
      return true;
    }
    if (!['model', 'effort', 'plan', 'default', 'usage', 'clear', 'compact'].includes(name)) {
      return false;
    }
    this.slashOpen = false;
    this.sendProblem = '';
    if (this.draft.attachments.length) {
      this.sendProblem = localized($r('app.string.cmd_remove_attachments'));
      return true;
    }
    if (name === 'usage') {
      if (this.canReadUsage() && !input.argument) {
        this.draft.replaceText('');
        this.usageOpen = true;
      } else {
        this.sendProblem = localized($r('app.string.cmd_usage_unavailable'));
      }
    } else if (name === 'model' || name === 'effort') {
      const choices: ChatOptionChoice[] = name === 'model' ?
        this.models().map((model): ChatOptionChoice => ({ value: model.id, label: model.label })) :
        this.effortChoices();
      if (!input.argument) {
        this.openOptionPage(name);
      } else if (!choices.length) {
        this.sendProblem = localized($r('app.string.cmd_no_options'));
      } else if (input.argument) {
        const argument = input.argument.toLowerCase();
        const choice = choices.find(row => row.value.toLowerCase() === argument || row.label.toLowerCase() === argument);
        if (!choice) {
          this.sendProblem = localized($r('app.string.cmd_value_missing'));
        } else {
          await this.chooseOption(name, choice.value);
        }
      }
    } else if (name === 'plan' || name === 'default') {
      if (this.chatOptions?.current.interactionMode && !input.argument) {
        const draft = this.draft;
        const version = draft.version;
        const owner = this.chatCurrent;
        if (await this.setChatOption('interactionMode', name) && (!owner || owner()) && this.draft === draft &&
          version === draft.version && this.draft.text === text) {
          this.draft.replaceText('');
        }
      } else {
        this.sendProblem = localized($r('app.string.cmd_mode_unavailable'));
      }
    } else {
      if (!this.chatOptions?.conversationCommands?.includes(name)) {
        this.sendProblem = localized($r('app.string.cmd_unavailable'));
      } else if (input.argument && (name !== 'compact' || !this.chatOptions.compactInstructions)) {
        this.sendProblem = localized($r('app.string.cmd_no_args'));
      } else {
        const queue = name === 'compact' && this.queueWhileBusy() && this.capabilities?.includes(QUEUED_COMMANDS);
        if ((this.working || this.hostWorking || this.prompts.length) && !queue) {
          this.sendProblem = localized($r('app.string.cmd_wait_current'));
        } else {
          const rpc = this.service!.rpcFor(this.hostId);
          const command = rpc.prepareConversationCommand(this.sessionId, this.timeline.fence, name,
            input.argument || undefined, queue === true);
          await this.submitCommand(command);
        }
      }
    }
    return true;
  }

  private async submitCommand(command: ConversationCommand, clearDraft: boolean = true): Promise<void> {
    const draft = this.draft;
    if (draft.retired || this.readOnly || (this.chatCurrent && !this.chatCurrent()) ||
      draft.busy || !this.online || !this.canWrite || command.envelope.sessionId !== this.sessionId) {
      return;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    const retry = draft.pendingCommand !== undefined;
    if (retry && draft.pendingCommand !== command) return;
    const epoch = this.connectionEpoch;
    if (!retry) draft.commandVersion = clearDraft ? draft.version : -1;
    if (!valid()) return;
    draft.pendingCommand = command;
    draft.busy = true;
    draft.sending = true;
    try {
      const result = await this.service!.rpcFor(this.hostId).conversationCommand(command);
      if (draft.retired || draft.pendingCommand !== command) return;
      const code = result.refusal?.code;
      if (result.value?.state === 'unknown' || code === 'agent_session_operation_unknown' ||
        code === 'agent_session_operation_in_progress' || (retry && code === 'agent_session_operation_expired')) {
        if (valid()) this.sendProblem = localized($r('app.string.cmd_unconfirmed'));
        return;
      }
      draft.pendingCommand = undefined;
      if (result.ok && result.value?.state === 'completed' && !result.value.error) {
        draft.acceptSent(draft.commandVersion);
        if (valid()) this.sendProblem = '';
        if (valid() && this.visible && epoch === this.connectionEpoch && result.value.replacementSessionId) {
          this.invalidateTail();
          this.onReplace(result.value.replacementSessionId);
        }
      } else {
        if (valid()) this.sendProblem = result.value?.error ? localized($r('app.string.cmd_agent_incomplete')) : chatRefusalMessage(code);
      }
    } catch (error) {
      if (draft.retired || draft.pendingCommand !== command) return;
      if (!this.deliveryUncertain(error as Error)) {
        draft.pendingCommand = undefined;
      }
      if (valid()) this.sendProblem = sendError(error as Error, localized($r('app.string.cmd_execute_failed')));
    } finally {
      draft.busy = false;
      draft.sending = false;
    }
  }

  // Only a completed options reply for this exact window may use the legacy missing-field default.
  private imagesAllowed(): boolean {
    if ((this.chatCurrent && !this.chatCurrent()) ||
      !this.visible || !this.active || !this.online || !this.phoneAttachments || this.changingOption ||
      this.draft.retired || !this.optionsBinding || this.optionsBinding !== this.rewindBinding() ||
      !this.chatOptions?.current || (this.chatOptions.acceptsImages !== undefined && this.chatOptions.acceptsImages !== true)) {
      return false;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    return !!this.previewIdentity && host?.state === ConnectionState.Connected && host.connectionEpoch === this.connectionEpoch &&
      host.fault?.action !== 'pair' && pairingScope(host.profile) === this.previewIdentity;
  }

  private async pickAttachments(images: boolean): Promise<void> {
    const draft = this.draft;
    const ui = this.getUIContext();
    const reject = (issue: AttachmentIssue): void => {
      const message = draft.attachmentProblem(issue);
      if (this.visible) this.sendProblem = message;
      if (!this.visible || !this.active || issue === 'target') {
        try { ui.getPromptAction().showToast({ message }); } catch {}
      }
    };
    if ((this.chatCurrent && !this.chatCurrent()) || !this.canWrite ||
      !this.visible || !this.active || !this.online || !this.phoneAttachments || draft.retired ||
      draft.busy || draft.pendingCommand || draft.pendingSend || this.picking || this.dictating || this.readOnly ||
      (images && !this.imagesAllowed())) {
      reject(images && this.chatOptions?.acceptsImages === false ? 'model' : 'unavailable');
      return;
    }
    const ticket = this.attachmentTicket;
    const owner = this.chatCurrent;
    const epoch = this.connectionEpoch;
    const generation = this.generation;
    const model = this.modelRevision;
    const session = this.sessionId;
    const host = this.hostId;
    const identity = this.previewIdentity;
    const destination = JSON.stringify([host, identity, session]);
    const sameTarget = (): boolean => {
      const live = this.service!.getHostSnapshot(host);
      return this.visible && this.sessionId === session && this.hostId === host && this.draft === draft &&
        !draft.retired && !!identity && identity === this.previewIdentity && live?.fault?.action !== 'pair' &&
        pairingScope(live?.profile) === identity;
    };
    if (!sameTarget()) {
      reject('target');
      return;
    }
    const limit = MAX_DRAFT_ATTACHMENTS - draft.attachments.length;
    if (limit <= 0) {
      reject('limit');
      return;
    }
    this.picking = true;
    this.suggestionCleared = true;
    this.sendProblem = '';
    try {
      const context = ui.getHostContext() as common.UIAbilityContext;
      const rpc = this.service!.rpcFor(host);
      draft.traceAttachment('picker-start');
      attachmentTiming.mark(ticket, AttachmentStage.Picker);
      const picked = await pickChatAttachments(context, images, limit, () =>
        attachmentTiming.mark(ticket, AttachmentStage.Returned));
      draft.traceAttachment('returned', picked.length);
      if (!picked.length) return;
      if (!sameTarget()) {
        reject('target');
        return;
      }
      const live = this.service!.getHostSnapshot(host);
      // An inactive page or a changing transport may retain local selections.
      // Neither the old RPC nor this exception can authorize a single byte.
      const recovering = !this.active || !this.online || generation !== this.generation ||
        (owner && (!owner() || epoch !== this.connectionEpoch)) ||
        live?.state !== ConnectionState.Connected || live.connectionEpoch !== epoch;
      const verified = this.active && this.online && this.canWrite && this.timeline.fence > 0 && this.phoneAttachments &&
        live?.state === ConnectionState.Connected && live.connectionEpoch === this.connectionEpoch &&
        (!this.chatCurrent || this.chatCurrent()) &&
        (generation === this.generation ? this.service!.rpcFor(host) === rpc : !!this.chatCurrent);
      const busy = draft.busy || !!draft.pendingSend || !!draft.pendingCommand || this.dictating;
      const unsupported = !!this.capabilities && !this.capabilities.includes('agent-session.attachments.phone.v1');
      if (busy || this.readOnly || (!verified && !recovering) || unsupported) {
        draft.traceAttachment(busy ? 'busy' : this.readOnly ? 'read-only' : unsupported ? 'capability' : 'write-gate');
        reject('unavailable');
        return;
      }
      const ready = verified && this.imagesAllowed();
      let imageIssue: AttachmentIssue | undefined;
      if (this.chatOptions?.acceptsImages === false) imageIssue = 'model';
      else if (model !== this.modelRevision || (!ready && !recovering)) {
        if (picked.some(item => item.image)) draft.traceAttachment(model !== this.modelRevision ? 'model-changed' : 'write-gate');
        imageIssue = 'unavailable';
      }
      const result = draft.addPicked(picked, MAX_DRAFT_ATTACHMENTS, destination, imageIssue, ticket);
      this.sendProblem = result.notice;
      const photos = result.added.filter(item => item.image);
      if (ready) photos.forEach(item => this.preupload(item));
      else if (photos.length) draft.traceAttachment('queued', photos.length);
    } catch {
      reject(sameTarget() ? 'picker-failed' : 'target');
    } finally {
      this.picking = false;
    }
  }

  private canPasteImages(): boolean {
    return !this.readOnly && this.online && this.phoneAttachments && !this.draft.busy && !this.picking &&
      !this.dictating && !this.draft.pendingSend && !this.draft.pendingCommand &&
      this.imagesAllowed();
  }

  private async pasteImages(source?: image.PixelMap | image.PixelMap[]): Promise<void> {
    if (!this.canPasteImages() || !this.canWrite) {
      this.sendProblem = localized($r('app.string.chat_no_image'));
      return;
    }
    const draft = this.draft;
    const pictures: image.PixelMap[] | undefined = source === undefined ? undefined :
      Array.isArray(source) ? source : [source];
    if (pictures && !pictures.length) {
      this.sendProblem = localized($r('app.string.clipboard_no_image'));
      return;
    }
    const limit = MAX_DRAFT_ATTACHMENTS - draft.attachments.length;
    if (pictures && (limit <= 0 || pictures.length > limit)) {
      this.sendProblem = localized($r('app.string.attach_limit'));
      return;
    }
    const host = this.hostId;
    const identity = this.previewIdentity;
    const session = this.sessionId;
    const epoch = this.connectionEpoch;
    const generation = this.generation;
    const model = this.modelRevision;
    const rpc = this.service!.rpcFor(host);
    const current = (): boolean => this.visible && this.active && !this.readOnly && this.online &&
      host === this.hostId && session === this.sessionId && identity === this.previewIdentity &&
      epoch === this.connectionEpoch && generation === this.generation && model === this.modelRevision &&
      draft === this.draft && !draft.retired && !draft.busy && !draft.pendingSend && !draft.pendingCommand &&
      !this.dictating && this.canWrite && this.imagesAllowed() && this.service!.rpcFor(host) === rpc;
    this.picking = true;
    this.suggestionCleared = true;
    this.sendProblem = '';
    let budget = CHAT_ATTACHMENT_MAX_BYTES - draft.attachments.reduce((total, item) =>
      total + (item.bytes?.byteLength ?? 0), 0);
    try {
      const attachments: ChatDraftAttachment[] = [];
      let omitted = 0;
      if (pictures) {
        for (const picture of pictures) {
          if (!current()) throw new Error('Attachment changed');
          const name = 'pasted-image-' + (attachments.length + 1).toString() + '.png';
          const item = await packClipboardImage(picture, name, budget);
          if (!current()) throw new Error('Attachment changed');
          budget -= item.bytes?.byteLength ?? 0;
          if (budget < 0) throw new Error('Clipboard image is too large');
          attachments.push(item);
        }
      } else {
        attachments.push(...await readClipboardImages(limit, budget, count => { omitted = count; }));
      }
      if (!current()) throw new Error('Attachment changed');
      const result = draft.addPicked(attachments, MAX_DRAFT_ATTACHMENTS, JSON.stringify([host, identity, session]));
      const selected = result.added;
      this.sendProblem = result.notice;
      if (omitted) {
        this.sendProblem = [result.notice, localizedArgs($r('app.string.clipboard_partial'), selected.length, omitted)]
          .filter(value => !!value).join(' ');
      }
      if (!selected.length) {
        if (!omitted && !result.notice) this.sendProblem = localized($r('app.string.clipboard_no_image'));
        return;
      }
      selected.forEach(item => this.preupload(item));
    } catch {
      if (current()) {
        this.sendProblem = localized($r('app.string.clipboard_failed'));
      } else {
        const message = draft.attachmentProblem('target');
        if (this.visible) this.sendProblem = message;
        try { this.getUIContext().getPromptAction().showToast({ message }); } catch {}
      }
    } finally {
      this.picking = false;
    }
  }

  private toggleDictation(): void {
    if (this.dictating) {
      this.dictation.finish();
      return;
    }
    const owner = this.chatCurrent;
    const valid = (): boolean => (!owner || owner()) && this.active !== false && this.visible && this.online &&
      !this.readOnly && this.canWrite;
    if (!valid()) return;
    const draft = this.draft;
    const request = this.speechRequest = (this.speechRequest ?? 0) + 1;
    const listening = (): boolean => request === this.speechRequest && draft === this.draft && !draft.retired;
    this.dictating = true;
    this.suggestionCleared = true;
    this.sendProblem = '';
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.dictation.start(context, (text: string) => {
      if (listening() && valid() && !draft.busy && !draft.composing) {
        const before = this.draft.text.trimEnd();
        this.draft.replaceText(before ? before + ' ' + text : text);
      }
    }, () => {
      if (listening()) this.dictating = false;
    }, (message: string) => {
      if (listening() && valid()) {
        this.dictating = false;
        this.sendProblem = message;
      }
    }).catch(() => {
      if (listening()) this.dictating = false;
    });
  }

  // Backfill earlier pages silently when a disjoint tail gap exists, when a long latest turn
  // cut off its user opener, or when fewer than two turns are loaded while older history exists.
  private scheduleHistoryBackfill(): void {
    if (this.backfillTimer !== -1 || !this.visible || !this.active || !this.online ||
      this.problem || this.historyProblem || this.loadingOlder ||
      !needsHistoryBackfill(this.timeline.olderCursor !== undefined, this.timeline.hasGap,
        this.turnAnchors.length, this.lastDisplayRows.length)) {
      return;
    }
    this.backfillTimer = setTimeout(() => {
      this.backfillTimer = -1;
      this.backfillHistory();
    }, 0);
  }

  private async backfillHistory(): Promise<void> {
    const cursor = this.timeline.olderCursor;
    const current = this.chatCurrent;
    if (!cursor || !this.visible || !this.active || !this.online || !this.timelineReady() ||
      this.problem || this.historyProblem || this.loadingOlder || (current && !current()) ||
      !needsHistoryBackfill(true, this.timeline.hasGap, this.turnAnchors.length, this.lastDisplayRows.length)) {
      return;
    }
    if (this.backfillPages >= MAX_HISTORY_BACKFILL_PAGES || cursor.sequence === this.backfillCursor) {
      if (this.timeline.hasGap && this.timeline.discardDisconnectedBeforeGap()) {
        this.renderTimeline(this.follow);
      }
      return;
    }
    const generation = this.generation;
    const version = this.windowVersion;
    this.backfillCursor = cursor.sequence;
    this.backfillPages++;
    this.loadingOlder = true;
    let advanced = false;
    try {
      const result = await this.service!.rpcFor(this.hostId).readChat(
        { sessionId: this.sessionId, direction: 'before', cursor, limit: CHAT_NETWORK_PAGE_SIZE });
      if (generation !== this.generation || version !== this.windowVersion || (current && !current())) {
        return;
      }
      if (result.ok && (!result.page.sessionId || result.page.sessionId === this.sessionId) &&
        this.timeline.prepend(result.page)) {
        advanced = true;
        this.renderTimeline(this.follow);
      }
    } catch {
      // Keep silent on background backfill errors; the user can still trigger manual load_earlier.
    } finally {
      if (generation === this.generation && version === this.windowVersion) {
        this.loadingOlder = false;
        if (advanced && needsHistoryBackfill(this.timeline.olderCursor !== undefined, this.timeline.hasGap,
          this.turnAnchors.length, this.lastDisplayRows.length)) {
          if (this.backfillPages < MAX_HISTORY_BACKFILL_PAGES &&
            this.timeline.olderCursor?.sequence !== this.backfillCursor) {
            this.scheduleHistoryBackfill();
          } else if (this.timeline.hasGap && this.timeline.discardDisconnectedBeforeGap()) {
            this.renderTimeline(this.follow);
          }
        }
      }
    }
  }

  // Sanitized history deliberately has no attachment paths. Only ask for previous
  // pages while a visible photo still belongs to the unverified local prefix.
  private schedulePhotoHistory(): void {
    if (this.photoHistoryTimer !== -1 || !this.timeline.hasPreviews || !this.active || !this.online) return;
    this.photoHistoryTimer = setTimeout(() => {
      this.photoHistoryTimer = -1;
      this.recoverPhotos();
    }, 120);
  }

  private recoverPhotos(): void {
    const cursor = this.timeline.olderCursor;
    if (!cursor || !this.visible || !this.active || !this.online || !this.chatCurrent?.() ||
      this.loadingOlder || this.problem || this.historyProblem || this.photoHistoryPages >= ANCHOR_PAGE_LIMIT ||
      cursor.sequence === this.photoCursor) return;
    const header = this.historyHeader();
    if (this.lastVisible < header) return;
    const rows = this.lastDisplayRows.slice(Math.max(0, this.firstVisible - header), this.lastVisible + 1 - header);
    if (!rows.some(row => row.role === 'user' && !!row.itemId && this.timeline.isPreview(row.itemId) &&
      row.sections.some(section => section.image && !section.media?.source))) return;
    this.photoCursor = cursor.sequence;
    this.photoHistoryPages++;
    this.older(false, true);
  }

  private async older(restoring: boolean = false, photos: boolean = false): Promise<void> {
    const cursor = this.timeline.olderCursor;
    const current = this.chatCurrent;
    if (!cursor || this.loadingOlder || !this.online || (current && !current())) {
      return;
    }
    const generation = this.generation;
    const version = this.windowVersion;
    this.historyProblem = '';
    this.loadingOlder = true;
    if (!photos) {
      this.tail.pause();
      this.follow = false;
      if (!restoring && this.reader) this.rememberReading();
      this.verifiedCompletedAt = undefined;
      this.reportTail(false);
    }
    try {
      const result = await this.service!.rpcFor(this.hostId).readChat(
        { sessionId: this.sessionId, direction: 'before', cursor, limit: CHAT_NETWORK_PAGE_SIZE });
      if (generation !== this.generation || version !== this.windowVersion || (current && !current())) {
        return;
      }
      if (!result.ok || (result.page.sessionId && result.page.sessionId !== this.sessionId) ||
        !this.timeline.prepend(result.page)) {
        this.historyExpired = true;
        this.historyProblem = localized($r('app.string.history_updated'));
      } else {
        this.renderTimeline(false);
      }
    } catch (error) {
      if (generation === this.generation && version === this.windowVersion) {
        this.historyProblem = friendlyError(error as Error, localized($r('app.string.history_load_failed')));
      }
    } finally {
      if (generation === this.generation && version === this.windowVersion) {
        this.loadingOlder = false;
        if (restoring && this.reader?.point) this.alignReading();
      }
    }
  }

  // Use the raw page: a cached or prepended turn in the merged timeline cannot corroborate latestTurn.
  private verifiedTailCompletion(page: ChatHistory, event?: ChatEvent): number | undefined {
    const latest = page.latestTurn;
    const turn = latest?.turn;
    const completedAt = turn?.completedAt;
    if (page.sessionId !== this.sessionId || typeof page.epoch !== 'string' || !page.epoch.trim() ||
      page.epoch !== this.timeline.journalEpoch || (page.liveCursor && page.liveCursor.epoch !== page.epoch) ||
      (page.window?.nextCursor && page.window.nextCursor.epoch !== page.epoch) ||
      page.hasNewer !== false || page.working || this.working || event?.working || turn?.state !== 'completed' ||
      typeof latest?.itemId !== 'string' || !latest.itemId.trim() || typeof turn.turnId !== 'string' ||
      !turn.turnId.trim() || typeof completedAt !== 'number' || !Number.isSafeInteger(completedAt) || completedAt <= 0) {
      return undefined;
    }
    const announced = event?.latestTurn;
    if (announced !== undefined && (announced?.itemId !== latest.itemId || announced.turn?.turnId !== turn.turnId ||
      announced.turn.state !== 'completed' || announced.turn.completedAt !== completedAt)) {
      return undefined;
    }
    const markers = page.items.filter(item => item.itemId === latest.itemId);
    const marker = markers[0];
    if (markers.length !== 1 || marker.body.kind !== 'turn' || marker.body.turnId !== turn.turnId ||
      marker.body.state !== 'completed' || marker.body.completedAt !== completedAt) {
      return undefined;
    }
    // Reject a stale latestTurn paired with a newer turn or context reset in the same window.
    const superseded = page.items.some(item => (item.body.kind === 'turn' || item.body.contextClear ||
      item.body.turnLifecycle) && (item.sequence > marker.sequence ||
        (item.sequence === marker.sequence && (item.sequenceIndex ?? 0) > (marker.sequenceIndex ?? 0))));
    return superseded ? undefined : completedAt;
  }

  // Only a remote tail window can start a version. Previews and older pages never qualify.
  private remoteTailChanged(page?: ChatHistory, event?: ChatEvent): void {
    if (!this.onVisibleTail || !this.visible || !this.online || this.activeEpoch !== this.connectionEpoch) {
      return;
    }
    if (page) {
      if (!page.epoch || page.hasNewer || (page.sessionId && page.sessionId !== this.sessionId)) {
        this.invalidateTail();
        return;
      }
      this.tailEpoch = this.activeEpoch;
    }
    if (!this.tailEpoch) {
      return;
    }
    // Even an empty batch can announce another turn. Only a new full page can restore this proof.
    this.verifiedCompletedAt = page ? this.verifiedTailCompletion(page, event) : undefined;
    // A status-only batch does not establish that a new reply was displayed.
    const batch = event?.batch;
    if (page || batch?.items.length || batch?.removedItemIds.length) {
      this.contentVersion++;
      this.reportTail(false, true);
    } else {
      this.reportTail(this.atTail, true);
    }
  }

  private reportTail(atEnd: boolean, force: boolean = false): void {
    if (!this.onVisibleTail || !this.tailEpoch) {
      return;
    }
    const confirmed = atEnd && this.follow && this.visible && this.online && !this.problem &&
      this.tailEpoch === this.connectionEpoch && this.timelineReady() && this.messageCount > 0;
    if (force || confirmed !== this.atTail) {
      this.atTail = confirmed;
      this.onVisibleTail({ hostId: this.hostId, sessionId: this.sessionId, connectionEpoch: this.tailEpoch,
        contentVersion: this.contentVersion, atTail: confirmed,
        verifiedCompletedAt: confirmed ? this.verifiedCompletedAt : undefined });
    }
  }

  private invalidateTail(): void {
    this.verifiedCompletedAt = undefined;
    this.reportTail(false, true);
    this.tailEpoch = 0;
  }

  private historyHeader(): number {
    return (this.hasOlder ? 1 : 0) + (this.historyProblem ? 1 : 0);
  }

  private rememberReading(): void {
    if (this.warmPreviewEpoch) return;
    if (!this.visible || !this.previewIdentity || this.draft.retired || (this.cacheCurrent && !this.cacheCurrent()) || !this.lastDisplayRows.length) return;
    const first = Math.max(this.firstVisible, this.historyHeader());
    let offset = 0;
    if (!this.follow) {
      try {
        offset = this.scroller.getItemRect(first).y;
      } catch {
        return;
      }
    }
    const point = capturePosition(this.lastDisplayRows, this.timeline.journalEpoch,
      first - this.historyHeader(), offset, this.follow);
    if (!point) return;
    this.reader.stop(point);
    this.service!.chatTails.savePosition(this.hostId, this.previewIdentity, this.sessionId, point);
    if (this.follow) this.unreadBelow = false;
  }

  private isAlignedAt(listIndex: number, targetOffset: number): boolean {
    if (listIndex < this.firstVisible || listIndex > this.lastVisible) {
      return false;
    }
    try {
      const rect = this.scroller.getItemRect(listIndex);
      return rect.height > 0 && Math.abs(rect.y - targetOffset) <= 2;
    } catch {
      return false;
    }
  }

  private alignReading(): void {
    const epoch = this.timeline.journalEpoch;
    if (this.reader.point && this.reader.point.epoch !== epoch) {
      this.reader.stop();
      this.tail.resume();
      this.follow = true;
      this.scheduleBottom();
      return;
    }
    this.reader.schedule(() => {
      if (!this.visible || !this.active || this.follow || epoch !== this.timeline.journalEpoch) return;
      const more = this.online && !!this.timeline.olderCursor && !this.historyProblem;
      const target = this.reader.locate(this.lastDisplayRows, epoch, more);
      if (target) {
        const listIndex = target.index + this.historyHeader();
        if (this.isAlignedAt(listIndex, target.offset)) {
          return;
        }
        this.scroller.scrollToIndex(listIndex, false, ScrollAlign.START,
          { extraOffset: LengthMetrics.vp(-target.offset) });
      } else if (more && !this.loadingOlder && this.reader.requestPage()) {
        this.older(true);
      }
    });
  }

  private readingVisibility(): void {
    if (!this.active && this.warmPreviewEpoch) this.discardWarmTail();
    if (this.lastVisible >= 0) this.schedulePhotoHistory();
    if (!this.active) {
      if (this.media?.kind === 'image') this.mediaOpen = false;
      if (this.reader.dragging || this.follow) this.rememberReading();
      this.reader.cancel();
      this.service!.chatTails.flush().catch(() => {});
    } else {
      this.alignReading();
      this.scheduleBottom();
      this.resumeQueuedPhotos();
      this.scheduleHistoryBackfill();
    }
    this.syncElapsedTimer();
  }

  private scheduleBottom(): void {
    this.tail.schedule(() => {
      if (this.visible && this.messageCount > 0) {
        this.scroller.scrollToIndex(this.tailIndex(), false, ScrollAlign.END);
        if (this.onVisibleTail && this.tailEpoch) {
          this.reportTail(this.scroller.isAtEnd());
        }
      }
    });
  }

  private resizeDock(size: SizeOptions, content: boolean): void {
    const height = Math.ceil(parseFloat(size.height?.toString() ?? ''));
    if (!Number.isFinite(height) || height < 0) {
      return;
    }
    if (content) {
      this.dockContentHeight = height;
    } else if (height !== this.dockHeight) {
      this.dockHeight = height;
      // FollowTail ignores resize events while the reader is in history.
      this.scheduleBottom();
    }
    if (this.dockHeight > 0 && this.dockContentHeight > this.dockHeight) {
      // On a short window or with the IME open, keep the editor in reach.
      this.dockScroller.scrollTo({ xOffset: 0, yOffset: this.dockContentHeight - this.dockHeight });
    }
  }

  private transcriptEndInset(): number {
    return (this.readOnly && !this.sendProblem ? 0 : this.dockHeight + (this.feedbackHeight ?? 0)) +
      SPACING.sm + (this.gestureInset ?? 0);
  }

  private tailIndex(): number {
    return chatTailIndex(this.messageCount, this.hasOlder, !!this.historyProblem);
  }

  private onOpenUnreadChanged(): void {
    if (this.openUnread && !this.reader.userInteracted && !this.reader.dragging) {
      this.forceUnreadToTail();
    }
  }

  private forceUnreadToTail(): void {
    this.reader.clear();
    this.tail.resume();
    this.follow = true;
    this.unreadBelow = false;
    this.currentTurnIndex = Math.max(0, (this.turnAnchors?.length ?? 0) - 1);
    this.scheduleBottom();
  }

  private bottom(): void {
    this.tail.resume();
    this.follow = true;
    this.currentTurnIndex = Math.max(0, (this.turnAnchors?.length ?? 0) - 1);
    this.rememberReading();
    this.scheduleBottom();
  }

  private jumpToTurn(anchor: ChatTurnAnchor): void {
    if (!this.visible || !this.lastDisplayRows.length || anchor.index < 0 || anchor.index >= this.lastDisplayRows.length) {
      return;
    }
    const header = this.historyHeader();
    const targetListIndex = anchor.index + header;
    this.tail.pause();
    this.follow = false;
    this.reader.begin();
    this.firstVisible = targetListIndex;
    const found = this.turnAnchors.findIndex(item => item.key === anchor.key);
    this.currentTurnIndex = found >= 0 ? found : scrubberActiveTurnFromRow(this.turnAnchors, anchor.index);
    const point = capturePosition(this.lastDisplayRows, this.timeline.journalEpoch, anchor.index, 12, false);
    if (point) {
      this.reader.stop(point);
      if (!this.warmPreviewEpoch && this.previewIdentity && !this.draft.retired) {
        this.service!.chatTails.savePosition(this.hostId, this.previewIdentity, this.sessionId, point);
      }
    } else {
      this.reader.stop();
    }
    this.reportTail(false);
    this.scroller.scrollToIndex(targetListIndex, false, ScrollAlign.START,
      { extraOffset: LengthMetrics.vp(-12) });
  }

  private scrubberBottomInset(): number {
    return this.transcriptEndInset() + (this.follow ? SPACING.sm : 56);
  }

  // Re-entry, the tail fence, status and model options may arrive in any order.
  // Only resume bound, pending photos. Failed transfers require a user retry.
  private resumeQueuedPhotos(): void {
    const draft = this.draft;
    if (!this.visible || !this.active || draft.retired || !draft.attachments.length ||
      this.readOnly || draft.busy || draft.pendingCommand || draft.pendingSend || !this.canWrite ||
      this.timeline.fence <= 0 || !this.phoneAttachments || !this.chatCurrent?.() || !this.imagesAllowed()) return;
    const destination = JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]);
    for (const item of draft.attachments) {
      if (item.image && item.transfer.phase === 'queued' && item.destination === destination) this.preupload(item);
    }
  }

  private preupload(item: ChatDraftAttachment): void {
    if (!item.image || this.readOnly || !this.imagesAllowed() || !this.canWrite || this.draft.busy ||
      this.draft.pendingSend || this.draft.pendingCommand) return;
    const host = this.hostId;
    const session = this.sessionId;
    const epoch = this.connectionEpoch;
    const generation = this.generation;
    const model = this.modelRevision;
    const draft = this.draft;
    const rpc = this.service!.rpcFor(host);
    const active = (): boolean => this.visible && this.active && this.online && host === this.hostId &&
      session === this.sessionId && epoch === this.connectionEpoch && this.draft === draft && !draft.retired &&
      generation === this.generation && model === this.modelRevision && this.canWrite && this.imagesAllowed() &&
      this.service!.rpcFor(host) === rpc;
    this.transferAttachment(rpc, item, active).catch((error: Error) => {
      if (active() && draft.attachments.some(row => row.uri === item.uri && row.attempt === item.attempt &&
        row.transfer.phase === 'failed')) {
        this.sendProblem = error.message === 'Chat attachment is too large' ? draft.attachmentProblem('too-large') :
          localized($r('app.string.attach_upload_failed'));
      }
    });
  }

  private async transferAttachment(rpc: RuntimeRpc, item: ChatDraftAttachment, active: () => boolean): Promise<void> {
    const draft = this.draft;
    const model = this.modelRevision;
    const current = this.chatCurrent;
    const destination = JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]);
    const allowed = (): boolean => (!current || current()) && this.draft === draft && !draft.retired &&
      this.visible && this.active && !this.readOnly && this.canWrite && this.online && this.phoneAttachments &&
      !draft.pendingCommand && !draft.pendingSend && destination === JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]) &&
      this.service!.rpcFor(this.hostId) === rpc && active();
    const selected = draft.attachments.find(row => row.uri === item.uri);
    if (!selected || selected.attempt !== item.attempt || selected.transfer.phase === 'uploading' ||
      (selected.destination && selected.destination !== destination) || !allowed() || (item.image && !this.imagesAllowed())) throw new Error('Attachment unavailable');
    if (selected.transfer.phase === 'ready') return;
    const attempt = ++draft.transferSerial;
    selected.attempt = attempt;
    selected.destination = destination;
    const present = (): boolean => this.draft === draft && !draft.retired &&
      draft.attachments.some(row => row.uri === item.uri && row.attempt === attempt && row.transfer.phase === 'uploading');
    const valid = (): boolean => allowed() && present() &&
      (!item.image || (model === this.modelRevision && this.imagesAllowed()));
    draft.transfer(item.uri, 'uploading');
    draft.traceAttachment('upload-start');
    try {
      const stored = await uploadPickedChatAttachment(rpc, this.sessionId, selected, valid, (received, total) => {
        if (valid()) draft.transfer(item.uri, 'uploading', total ? Math.floor(received * 100 / total) : 99);
      });
      if (!valid()) throw new Error('Attachment changed');
      draft.transfer(item.uri, 'ready', 100, stored, selected.thumbnail);
      draft.traceAttachment('upload-ready');
    } catch (error) {
      if (present()) {
        const failed = !item.image || allowed();
        draft.transfer(item.uri, failed ? 'failed' : 'queued');
        draft.traceAttachment(failed ? 'upload-failed' : 'queued');
      }
      throw error as Error;
    }
  }

  private async retryAttachment(chip: ChatDraftAttachment): Promise<void> {
    const current = this.chatCurrent;
    const item = this.draft.attachments.find(row => row.uri === chip.uri && row.attempt === chip.attempt);
    if (!item || (item.destination && item.destination !== JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]))) {
      this.sendProblem = this.draft.attachmentProblem('target');
      return;
    }
    if ((current && !current()) || !this.canWrite || !this.active || !this.visible || this.readOnly ||
      this.draft.retired || this.draft.pendingCommand || this.draft.pendingSend ||
      !this.online || !this.phoneAttachments || this.draft.busy || this.picking || this.dictating ||
      (item.transfer.phase !== 'failed' && !(item.image && item.transfer.phase === 'queued')) ||
      (item.image && !this.imagesAllowed())) {
      this.sendProblem = this.draft.attachmentProblem(item.image && this.chatOptions?.acceptsImages === false ?
        'model' : 'unavailable');
      return;
    }
    const epoch = this.connectionEpoch;
    const draft = this.draft;
    if (item.image) {
      this.sendProblem = '';
      this.preupload(item);
      return;
    }
    draft.busy = true;
    this.sendProblem = '';
    try {
      await this.transferAttachment(this.service!.rpcFor(this.hostId), item,
        () => this.visible && this.online && this.connectionEpoch === epoch && (!current || current()));
    } catch (error) {
      if (this.visible && this.draft === draft && (!current || current())) {
        this.sendProblem = (error as Error).message === 'Chat attachment is too large' ?
          draft.attachmentProblem('too-large') : friendlyError(error as Error, localized($r('app.string.attach_upload_failed')));
      }
    } finally {
      draft.busy = false;
    }
  }

  private queueAvailable(): boolean {
    return this.capabilities?.includes(CHAT_QUEUE) === true;
  }

  private queueWhileBusy(): boolean {
    return this.queueAvailable() && (this.working || this.hostWorking || this.queued.length > 0) &&
      this.prompts.length === 0;
  }

  private updateQueue(publication: QueuePublication, snapshot: boolean): void {
    if (publication.queuedMessageCount !== undefined || snapshot) {
      this.queuedCount = publication.queuedMessageCount ?? 0;
    }
    if (publication.queuedMessages !== undefined || snapshot) {
      this.queued = (publication.queuedMessages ?? []).slice().sort((a, b) => a.position - b.position);
      this.queuePaused = !!publication.queuePause;
    }
    const edit = this.editing;
    if (edit && !this.queued.some(message => message.messageId === edit.messageId)) {
      this.queueProblem = localized($r('app.string.queue_left'));
      this.closeQueueEdit(false);
    }
  }

  private async queueAction(method: string, messageId?: string, beforeMessageId?: string | null): Promise<boolean> {
    if ((this.chatCurrent && !this.chatCurrent()) || !this.online || !this.canWrite || this.queueBusy || !this.visible) {
      return false;
    }
    const generation = this.generation;
    const owner = this.chatCurrent;
    const valid = (): boolean => generation === this.generation && (!owner || owner()) &&
      this.canWrite && !this.readOnly && this.active !== false;
    const epoch = this.connectionEpoch;
    const editing = method === 'agentSession.queuedMessageUpdate' ? this.editing : undefined;
    if (!valid() || (editing && !this.queueOwner?.(false))) return false;
    this.queueBusy = true;
    this.queueProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).writeQueue(this.sessionId, this.timeline.fence,
        method, messageId, beforeMessageId, editing, editing ? this.queueText.trimEnd() : undefined);
      if (!valid() || !this.visible || !this.online || this.connectionEpoch !== epoch || (editing && (editing !== this.editing || !this.queueOwner?.(false)))) {
        return false;
      }
      this.timeline.trackFence(result.fence);
      if (this.optionsAttempt) this.syncChatOptions();
      if (!result.ok) {
        this.queueProblem = chatRefusalMessage(result.refusal?.code);
        return false;
      }
      if (result.value?.disposition === 'dispatched') {
        this.queueProblem = localized($r('app.string.queue_started'));
      } else if (result.value?.status === 'changed' || result.value?.status === 'stale' ||
        result.value?.status === 'gone' || result.value?.status === 'not-editable') {
        this.queueProblem = localized($r('app.string.queue_changed'));
        return false;
      }
      return true;
    } catch (error) {
      if (valid()) this.queueProblem = sendError(error as Error, localized($r('app.string.queue_op_failed')));
      return false;
    } finally {
      if (generation === this.generation) this.queueBusy = false;
    }
  }

  private async startQueueEdit(message: QueuedMessage): Promise<void> {
    if ((this.chatCurrent && !this.chatCurrent()) ||
      !this.visible || this.readOnly || !this.online || !this.canWrite || this.queueBusy || this.editing || !this.capabilities?.includes(QUEUE_EDIT)) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const editSession = this.sessionId;
    const edit = rpc.prepareQueueEdit(editSession, message);
    if (!edit) {
      return;
    }
    const generation = this.generation;
    const origin = this.chatCurrent;
    const owns = rpc.claimQueueEdit(editSession, edit);
    const owner = (release: boolean): boolean => {
      if (!owns(release) || (origin && !origin(release))) return false;
      if (release) rpc.holdQueueEdit(editSession, edit, 'release').catch(() => {});
      return true;
    };
    this.queueOwner = owner;
    const current = (): boolean => this.queueOwner === owner && owner(false) && generation === this.generation &&
      this.visible && this.active !== false && this.online && !this.readOnly && this.canWrite &&
      this.capabilities?.includes(QUEUE_EDIT) === true;
    this.queueBusy = true;
    try {
      const lease = await rpc.holdQueueEdit(editSession, edit, 'acquire');
      if (lease.status !== 'held') {
        if (current()) this.queueProblem = localized($r('app.string.queue_message_changed'));
      } else if (!current()) {
        owner(true);
      } else {
        this.editing = edit;
        this.queueText = edit.originalText;
        this.queueProblem = '';
        this.renewQueueEdit(rpc, edit, lease.remainingMs);
      }
    } catch (error) {
      if (current()) this.queueProblem = friendlyError(error as Error, localized($r('app.string.queue_edit_failed')));
    } finally {
      if (!this.editing || this.queueOwner !== owner) owns(true);
      if (this.queueOwner === owner) {
        this.queueBusy = false;
        if (!this.editing) this.queueOwner = undefined;
      }
    }
  }

  private renewQueueEdit(rpc: RuntimeRpc, edit: QueueEdit, remainingMs?: number): void {
    const owner = this.queueOwner;
    const current = (): boolean => !!owner && owner === this.queueOwner && owner(false) &&
      this.editing?.editId === edit.editId && this.canWrite && !this.readOnly && this.active !== false &&
      this.capabilities?.includes(QUEUE_EDIT) === true;
    this.queueLeaseTimer = setTimeout(async () => {
      if (!current()) {
        return;
      }
      const lease = await rpc.holdQueueEdit(this.sessionId, edit, 'renew').catch(() => undefined);
      if (!current()) {
        return;
      }
      if (lease?.status === 'held') {
        this.renewQueueEdit(rpc, edit, lease.remainingMs);
      } else {
        this.queueProblem = localized($r('app.string.queue_edit_expired'));
        this.closeQueueEdit(false);
      }
    }, Math.max(500, Math.floor((remainingMs ?? 8000) / 2)));
  }

  private closeQueueEdit(clearText: boolean = true): void {
    clearTimeout(this.queueLeaseTimer);
    const edit = this.editing;
    const owner = this.queueOwner;
    this.queueOwner = undefined;
    this.editing = undefined;
    if (clearText) {
      this.queueText = '';
    }
    if (owner && edit) owner(true);
    else if (owner) this.queueBusy = false;
  }

  private async saveQueueEdit(): Promise<void> {
    const editing = this.editing;
    if (editing && this.queueText.trim() &&
      await this.queueAction('agentSession.queuedMessageUpdate', editing.messageId) && this.editing === editing) {
      this.closeQueueEdit();
    }
  }

  private settleSend(message: ChatSendParams, draft: ChatDraft = this.draft, present: boolean = true): void {
    if (!draft.retired && draft.pendingSend?.envelope.clientOperationId === message.envelope.clientOperationId) {
      draft.pendingSend = undefined;
      if (present && (!this.cacheCurrent || this.cacheCurrent())) {
        this.service!.sentImages?.remember(this.hostId, this.previewIdentity, this.sessionId, draft.attachments, true);
      }
      draft.acceptSent(draft.pendingVersion);
      draft.attachments = [];
      if (present) this.scheduleBottom();
    }
  }

  private settlePublishedSend(): boolean {
    const message = this.draft.pendingSend;
    if (!message || this.draft.busy || message.envelope.sessionId !== this.sessionId) {
      return false;
    }
    const id = message.envelope.clientOperationId;
    const submission = this.submissions.find(state => state.clientMessageId === id || state.queuedMessageId === id);
    if (!submission && !this.queued.some(card => card.messageId === id)) {
      return false;
    }
    this.settleSend(message);
    this.sendProblem = submission?.dispatchState === 'rejected' ?
      localized($r('app.string.send_recorded_agent_rejected')) :
      submission?.dispatchState === 'unknown' ? localized($r('app.string.send_recorded_unknown')) : '';
    return true;
  }

  private async checkSend(retry: boolean = false): Promise<void> {
    const pending = this.draft.pendingSend;
    if ((this.chatCurrent && !this.chatCurrent()) ||
      !pending || this.draft.retired || this.draft.busy || !this.online || pending.envelope.sessionId !== this.sessionId ||
      this.settlePublishedSend()) {
      return;
    }
    const draft = this.draft;
    const owner = this.chatCurrent;
    const valid = (): boolean => this.draft === draft && !draft.retired && this.visible && this.online &&
      this.active !== false && this.canWrite && !this.readOnly && (!owner || owner());
    if (!valid()) return;
    const epoch = this.connectionEpoch;
    this.draft.busy = true;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (this.capabilities?.includes(SEND_RECORDED)) {
        const answer = await rpc.chatSendRecorded(this.sessionId, pending.envelope.clientOperationId);
        if (answer.recorded) {
          this.settleSend(pending, draft, valid());
          if (valid()) this.sendProblem = localized($r('app.string.send_recorded'));
          return;
        }
      }
      if (retry && valid() && this.visible && this.online && this.connectionEpoch === epoch && this.canWrite &&
        this.draft === draft && !draft.retired && draft.pendingSend === pending && this.service!.rpcFor(this.hostId) === rpc) {
        await this.submitChat(rpc, pending, true);
      } else {
        if (valid()) this.sendProblem = localized($r('app.string.send_result_unknown'));
      }
    } catch (error) {
      if (valid()) this.sendProblem = sendError(error as Error, localized($r('app.string.send_check_failed')));
    } finally {
      draft.busy = false;
      if (valid()) this.settlePublishedSend();
    }
  }

  private deliveryUncertain(error: Error): boolean {
    return !(error instanceof RpcError) || error.code === 'timeout' || error.code === 'disconnected' ||
      error.code === 'protocol' || error.code === 'internal' || error.code === 'internal_error' ||
      error.code === 'rpc_error';
  }

  private async submitChat(rpc: RuntimeRpc, message: ChatSendParams, replay: boolean): Promise<void> {
    const version = this.windowVersion;
    const epoch = this.connectionEpoch;
    const draft = this.draft;
    const owner = this.chatCurrent;
    const valid = (): boolean => this.draft === draft && !draft.retired && this.visible && this.online &&
      this.active !== false && this.canWrite && !this.readOnly && (!owner || owner());
    if (!valid()) return;
    if (draft.attachments.some(item => item.destination &&
      item.destination !== JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]))) {
      this.sendProblem = draft.attachmentProblem('target');
      return;
    }
    if (message.body.blocks.some(block => block.type === 'image-ref') && !this.imagesAllowed()) {
      if (valid()) this.sendProblem = localized($r('app.string.send_image_model'));
      return;
    }
    if (!replay) {
      this.draft.pendingVersion = this.draft.version;
      if (!this.cacheCurrent || this.cacheCurrent()) {
        this.service!.sentImages?.remember(this.hostId, this.previewIdentity, this.sessionId, this.draft.attachments, false);
      }
    }
    this.draft.pendingSend = message;
    this.draft.submitting = true;
    this.draft.sending = true;
    try {
      if (draft.attachments.length) draft.traceAttachment('submit', draft.attachments.length);
      const sentHost = this.hostId;
      const sentBot = this.botId;
      const result = await rpc.sendChat(message);
      if (draft.attachments.length) draft.traceAttachment(result.ok ? 'confirmed' : 'unconfirmed');
      if (draft.retired || draft.pendingSend !== message) return;
      if (valid() && version === this.windowVersion && this.visible && this.online && this.connectionEpoch === epoch) {
        this.timeline.trackFence(result.fence);
        if (this.optionsAttempt) this.syncChatOptions();
      }
      if (result.ok) {
        if (sentBot && valid()) this.onBotSent?.(sentHost, sentBot);
        this.settleSend(message, draft, valid());
        if (valid()) this.sendProblem = '';
      } else {
        const code = result.refusal?.code;
        const uncertain = !code || code === 'agent_session_operation_unknown' ||
          code === 'agent_session_operation_in_progress' || (replay && code === 'agent_session_operation_expired');
        if (!uncertain) {
          draft.pendingSend = undefined;
        }
        if (valid()) this.sendProblem = chatRefusalMessage(code);
        if (valid() && code === 'agent_session_checkpoint_stale' && this.visible && this.online) {
          await this.load();
        }
      }
    } catch (error) {
      if (draft.attachments.length) draft.traceAttachment('unconfirmed');
      if (draft.retired || draft.pendingSend !== message) return;
      if (!this.deliveryUncertain(error as Error)) {
        draft.pendingSend = undefined;
      }
      if (valid()) this.sendProblem = sendError(error as Error, localized($r('app.string.send_rejected_draft_kept')));
    } finally {
      draft.sending = false;
      draft.submitting = false;
    }
  }

  private async send(queue?: boolean): Promise<void> {
    const current = this.chatCurrent;
    if ((current && !current()) || this.draft.retired ||
      this.readOnly || !this.online || !this.canWrite || this.draft.busy || this.picking || this.dictating || this.rewindBusy ||
      this.changingOption || this.goalBusy || this.draft.pendingSend || this.draft.pendingCommand ||
      (!this.draft.text.trim() && this.draft.attachments.length === 0)) {
      return;
    }
    if (this.draft.attachments.some(item => item.image) && !this.imagesAllowed()) {
      this.sendProblem = localized($r('app.string.send_image_model'));
      return;
    }
    const destination = JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]);
    if (this.draft.attachments.some(item => item.destination && item.destination !== destination)) {
      this.sendProblem = this.draft.attachmentProblem('target');
      return;
    }
    if (this.draft.attachments.some(item => item.image &&
      (item.transfer.phase !== 'ready' || !item.transfer.uploaded?.path))) {
      this.sendProblem = localized($r('app.string.photo_not_ready'));
      return;
    }
    this.suggestionCleared = true;
    const draft = this.draft;
    const selection = draft.attachments.slice();
    const generation = this.generation;
    const text = this.draft.text;
    const revision = draft.version;
    const model = this.modelRevision;
    if (await this.handleCommand(text)) {
      return;
    }
    if ((current && !current()) || this.draft !== draft || draft.retired || generation !== this.generation ||
      this.draft.busy || selection.length !== draft.attachments.length || selection.some((item, index) => item !== draft.attachments[index]) ||
      this.draft.text !== text || revision !== draft.version || !this.online || !this.canWrite || !this.visible) {
      return;
    }
    const epoch = this.connectionEpoch;
    this.draft.busy = true;
    this.draft.sending = true;
    this.sendProblem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const active = (): boolean => (!current || current()) && this.visible && this.active && this.online &&
        this.connectionEpoch === epoch && destination === JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]) &&
        this.service!.rpcFor(this.hostId) === rpc &&
        this.draft === draft && !this.readOnly && !draft.retired && revision === draft.version && generation === this.generation && this.canWrite &&
        (!draft.attachments.some(item => item.image) || (model === this.modelRevision && this.imagesAllowed()));
      for (const item of this.draft.attachments) {
        if (!active()) {
          return;
        }
        if (!item.image) await this.transferAttachment(rpc, item, active);
      }
      if (!active() || selection.length !== draft.attachments.length ||
        selection.some((item, i) => item.uri !== draft.attachments[i].uri || !draft.attachments[i].transfer.uploaded?.path) ||
        (!text.trim() && this.draft.attachments.length === 0)) {
        return;
      }
      const images: string[] = [];
      const files: string[] = [];
      for (const item of this.draft.attachments) {
        const stored = item.transfer.uploaded;
        if (stored) {
          (item.image ? images : files).push(stored.path);
        }
      }
      const message = rpc.prepareChatMessage(this.sessionId, this.timeline.fence, text, images, files,
        queue !== false && this.queueWhileBusy());
      await this.submitChat(rpc, message, false);
    } catch (error) {
      if (this.visible && draft === this.draft && (!current || current())) {
        this.sendProblem = friendlyError(error as Error, localized($r('app.string.send_prepare_failed')));
      }
    } finally {
      draft.sending = false;
      draft.busy = false;
      if (draft === this.draft && !draft.retired && (!current || current())) this.settlePublishedSend();
    }
  }

  @Builder
  questionCard(question: AsyncQuestion) {
    Column({ space: 6 }) {
      Text(question.header || localized($r('app.string.agent22_question_title')))
        .fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
      // The composer dock already scrolls. Keep one scroll owner for the card and input.
      Text(question.text).fontSize(15).fontColor($r('app.color.orca_ink')).width('100%')
      ForEach(question.options ?? [], (choice: AsyncChoice, index: number) => {
        Button({ type: ButtonType.Normal }) {
          Text((this.questionChoice === index ? '◉ ' : '○ ') + choice.label +
            (choice.description ? '\n' + choice.description : '')).width('100%').fontSize(14)
            .fontColor($r('app.color.orca_ink'))
        }.width('100%').constraintSize({ minHeight: 40 }).padding(8).borderRadius(10)
          .backgroundColor(this.questionChoice === index ? $r('app.color.orca_soft_accent') : $r('app.color.orca_panel'))
          .enabled(this.questionReady(question)).onClick(() => {
            if (this.questionReady(question)) this.questionChoice = index;
          })
      }, (choice: AsyncChoice, index: number) => JSON.stringify([index, this.questionVersion, this.generation]))
      Row({ space: 8 }) {
        if (this.capabilities?.includes(SKIP_ASYNC_QUESTIONS)) {
          Button($r('app.string.agent22_question_skip')).enabled(this.questionReady(question))
            .onClick(() => this.answerQuestion(question, true))
        }
        Blank()
        if (question.options?.length) {
          Button($r('app.string.composer_send')).enabled(this.questionChoice >= 0 && this.questionReady(question))
            .onClick(() => this.answerQuestion(question, false))
        }
      }.width('100%')
    }.width('100%').constraintSize({ maxWidth: 780 }).padding(10)
  }

  @Builder
  promptSheet() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.promptProblem) {
          Text(this.promptProblem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        ForEach(this.prompts, (item: ChatItem) => {
          ChatPromptCard({ item, canRespond: this.online && this.canWrite && this.promptReady && !this.promptBusy,
            onDecision: (item: ChatItem, option: string) => this.respond(item, option),
            onAnswer: (item: ChatItem, answers: QuestionAnswer[]) => this.respond(item, undefined, answers) })
        }, (item: ChatItem) => item.itemId + ':' + item.revision.toString())
      }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
      .scrollBar(BarState.Off)
  }

  private canManageQueue(): boolean {
    return (!this.chatCurrent || this.chatCurrent()) && this.online && this.canWrite && !this.queueBusy && !this.editing;
  }

  private queueMenu(message: QueuedMessage, index: number): MenuElement[] {
    const actions: MenuElement[] = [];
    if (this.capabilities?.includes(QUEUE_EDIT) && editableQueueText(message) !== undefined && !message.steers) {
      actions.push({ value: localized($r('app.string.queue_edit')), icon: $r('app.media.ui_pencil'), action: () => this.startQueueEdit(message) });
    }
    if (this.capabilities?.includes(QUEUE_REORDER) && index > 0) {
      actions.push({ value: localized($r('app.string.queue_move_up')), icon: $r('app.media.ui_arrow_up_to_line'),
        action: () => this.queueAction('agentSession.queuedMessageMove', message.messageId,
          this.queued[index - 1]?.messageId) });
    }
    actions.push({ value: localized($r('app.string.queue_remove')), icon: $r('app.media.ui_trash_2'),
      action: () => this.queueAction('agentSession.queuedMessageDelete', message.messageId) });
    return actions;
  }

  @Builder
  queuedRow(message: QueuedMessage, index: number) {
    Column() {
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      if (this.editing?.messageId === message.messageId) {
        TextArea({ text: visibleBotMentions(this.editing?.originalText ?? ''), placeholder: localized($r('app.string.queue_edit_placeholder')) })
          .enabled(!this.queueBusy)
          .fontSize(14).constraintSize({ minHeight: 62, maxHeight: 120 })
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .barState(BarState.Off)
          .onChange((value, preview) => {
            if (!preview?.value) {
              this.queueText = editBotMentions(this.queueText, value).raw;
            }
          })
        Row({ space: 4 }) {
          Blank()
          IconButton({ glyph: $r('app.media.ui_x'), label: localized($r('app.string.queue_cancel_edit')), available: !this.queueBusy,
            action: () => this.closeQueueEdit() })
          IconButton({ glyph: $r('app.media.ui_check'), label: localized($r('app.string.queue_save')), solid: true,
            available: this.online && !this.queueBusy && !!this.queueText.trim(), action: () => this.saveQueueEdit() })
        }.width('100%').padding({ right: 6, bottom: 4 })
      } else {
        Row({ space: 4 }) {
          Column({ space: 3 }) {
            if (message.paused || message.state === 'returned') {
              Text($r('app.string.queue_wait_manual')).fontSize(12).fontColor($r('app.color.orca_muted'))
            }
            Text(visibleBotMentions(queuedText(message))).fontSize(14).fontColor($r('app.color.orca_ink')).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.LocalDevice)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start).padding({ left: 12 })
          IconButton({ glyph: $r('app.media.ui_send'), label: localized($r('app.string.queue_send_now')), available: this.canManageQueue(),
            action: () => this.queueAction('agentSession.queuedMessageSend', message.messageId) })
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_ellipsis'), tint: $r('app.color.orca_muted') })
          }.width(44).height(44).padding(0).borderRadius(22)
            .backgroundColor(Color.Transparent).enabled(this.canManageQueue())
            .accessibilityText(localized($r('app.string.queue_more'))).bindMenu(this.queueMenu(message, index)).focusBox(actionFocus())
        }.width('100%').constraintSize({ minHeight: 48 })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  queueCard() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 7 }) {
            UiIcon({ glyph: $r('app.media.ui_list_end'), iconSize: 16, tint: $r('app.color.orca_muted') })
            Text((this.queuePaused ? localized($r('app.string.queue_paused')) : localized($r('app.string.queue_title'))) + ' · ' + this.queued.length.toString())
              .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            if (!this.queueExpanded && this.queued.length) {
              Text(visibleBotMentions(queuedText(this.queued[0]))).fontSize(13).maxLines(1).layoutWeight(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.orca_muted'))
            } else {
              Blank()
            }
            SymbolGlyph(this.queueExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(15).fontColor([$r('app.color.orca_muted')]).accessibilityLevel('no')
          }.width('100%')
        }.height(44).layoutWeight(1).padding({ left: 12, right: 10 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .enabled(!this.editing).accessibilityText((this.queueExpanded ?
            localized($r('app.string.queue_collapse')) : localized($r('app.string.queue_expand'))) +
            localized($r('app.string.queue_title')) + '，' +
            localizedArgs($r('app.string.queue_messages'), this.queued.length) +
            (this.queuePaused ? '，' + localized($r('app.string.queue_paused')) : ''))
          .onClick(() => this.queueExpanded = !this.queueExpanded).focusBox(actionFocus())
        if (this.queuePaused && this.queued.length) {
          IconButton({ glyph: $r('app.media.ui_play'), label: localized($r('app.string.queue_resume')), available: this.canManageQueue(),
            action: () => this.queueAction('agentSession.queuedMessagesResume') })
        }
      }.width('100%')
      if (this.queueProblem) {
        Notice({ title: this.queueProblem, action: this.online ? localized($r('app.string.action_refresh')) : '', onAction: () => this.load() })
      }
      if (this.queueExpanded) {
        Scroll() {
          Column() {
            ForEach(this.queued, (message: QueuedMessage, index: number) => {
              this.queuedRow(message, index)
            }, (message: QueuedMessage, index: number) =>
              JSON.stringify([message.messageId, index, message.body, message.state, message.paused]))
          }.width('100%')
        }.width('100%').constraintSize({ maxHeight: 180 }).align(Alignment.Top)
          .scrollBar(BarState.Off)
      }
      if (!this.editing && this.queueText) {
        Text(visibleBotMentions(this.queueText)).fontSize(13).fontColor($r('app.color.orca_ink')).padding(10)
          .copyOption(CopyOptions.LocalDevice)
      }
    }.width('100%').constraintSize({ maxWidth: 780 })
      .backgroundColor($r('app.color.orca_panel')).border({ width: 0.5, color: $r('app.color.orca_outline') })
      .borderRadius(RADIUS.surface).clip(true)
  }

  @Builder
  completions() {
    if (this.slashOpen && this.online) {
      Scroll() {
        Column({ space: 3 }) {
          Row() {
            Text($r('app.string.quick_commands')).fontSize(13).fontColor($r('app.color.orca_ink')).layoutWeight(1)
            Button(localized($r('app.string.action_close')), { type: ButtonType.Normal }).height(36).fontSize(12)
              .borderRadius(RADIUS.control).backgroundColor(Color.Transparent).onClick(() => this.closeCommandMenu())
          }.width('100%').padding({ left: 8, right: 4 })
          if (!this.canInsertSlash() && this.draft.text.trim()) {
            Text($r('app.string.quick_commands_hint')).fontSize(12).fontColor($r('app.color.orca_muted')).padding(6)
          }
          if (this.commandsLoading) {
            Text($r('app.string.quick_commands_loading')).fontSize(12).fontColor($r('app.color.orca_muted')).padding(6)
          }
          ForEach(this.slashChoices(), (command: SlashCommand) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                Text('/' + command.name).fontSize(14).fontColor($r('app.color.orca_ink'))
                Text(command.description ?? command.argumentHint ?? '').fontSize(12).fontColor($r('app.color.orca_muted'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              }.width('100%')
            }.width('100%').constraintSize({ minHeight: 38 }).padding({ left: 8, right: 8 })
              .borderRadius(RADIUS.control)
              .backgroundColor(Color.Transparent).enabled(this.canInsertSlash()).onClick(() => this.useSlash(command))
          }, (command: SlashCommand) => command.name)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxWidth: 780, maxHeight: 132 })
        .scrollBar(BarState.Off)
        .backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.surface).clip(true)
    } else if ((this.botMatches.length || this.fileMatches.length) && this.mentionDraft === this.draft.text && this.online) {
      Scroll() {
        Column() {
          if (this.botMatches.length) {
            this.mentionHeading('Bots')
            ForEach(this.botMatches, (bot: DesktopBot) => {
              this.mentionRow(bot.name, bot.paused ? localized($r('app.string.queue_paused')) : '', true, !bot.paused,
                () => this.insertBotReference(bot))
            }, (bot: DesktopBot) => bot.id + ':' + bot.name + ':' + (bot.paused ? 'paused' : 'active'))
          }
          if (this.fileMatches.length) {
            this.mentionHeading(localized($r('app.string.workspace_files')))
            ForEach(this.fileMatches.slice(0, 12), (path: string) => {
              this.mentionRow(fileMentionLabel(path).name, fileMentionLabel(path).folder, false, true,
                () => this.insertFileReference(path))
            }, (path: string) => path)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxWidth: 780, maxHeight: 205 })
        .scrollBar(BarState.Off)
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: 1, color: $r('app.color.orca_outline') })
        .borderRadius(RADIUS.surface).clip(true)
    }
  }

  @Builder
  mentionHeading(label: string) {
    Text(label).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_muted'))
      .padding({ left: 12, top: 8, bottom: 3 })
  }

  @Builder
  mentionRow(label: string, detail: string, bot: boolean, available: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 9 }) {
        if (bot) {
          UiIcon({ glyph: $r('app.media.nav_bots'), tint: $r('app.color.orca_muted'), iconSize: 17 })
        } else {
          SymbolGlyph($r('sys.symbol.doc')).fontSize(17).fontColor([$r('app.color.orca_muted')])
        }
        Column({ space: 2 }) {
          Text(label).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (detail) {
            Text(detail).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 10, top: 4, bottom: 4 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).enabled(available).opacity(available ? 1 : 0.55)
      .accessibilityText(detail ? label + '，' + detail : label)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(action)
  }

  @Builder
  optionDivider(inset: number = 12) {
    Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: inset })
  }

  @Builder
  optionRow(label: string, detail: string, enabled: boolean, action: () => void, selected: boolean = false,
    glyph?: Resource, navigates: boolean = false, stage?: AttachmentStage) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        if (glyph) {
          SymbolGlyph(glyph).fontSize(17).fontColor([$r('app.color.orca_muted')]).width(22).accessibilityLevel('no')
        }
        Column({ space: 2 }) {
          Text(label).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(2)
          if (stage && this.attachmentHint(stage === AttachmentStage.Photo)) {
            Text(this.attachmentHint(stage === AttachmentStage.Photo)).fontSize(12)
              .fontColor($r('app.color.orca_muted')).maxLines(2)
          } else if (detail && !navigates) {
            Text(detail).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(2)
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (detail && navigates) {
          Text(detail).fontSize(13).fontColor($r('app.color.orca_muted')).constraintSize({ maxWidth: '45%' })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (selected || navigates) {
          SymbolGlyph(selected ? $r('sys.symbol.checkmark') : $r('sys.symbol.chevron_right')).fontSize(14)
            .fontColor([selected ? $r('app.color.orca_accent') : $r('app.color.orca_muted')])
        }
      }.width('100%').padding({ left: 12, right: 12, top: 6, bottom: 6 })
    }.width('100%').constraintSize({ minHeight: 44 }).padding(0).borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).enabled(stage ? this.attachmentEnabled(stage) : enabled)
      .accessibilityText([label, stage ? this.attachmentHint(stage === AttachmentStage.Photo) : detail,
        selected ? localized($r('app.string.option_current')) : ''].filter(value => value).join('，'))
      .onClick(action).focusBox(actionFocus())
      .onAppear(() => {
        if (stage) attachmentTiming.mark(this.attachmentTicket, stage);
      })
  }

  // Builder arguments are snapshots. Read the live gates from the row attributes and again on tap.
  private attachmentEnabled(stage: AttachmentStage): boolean {
    if (this.attachmentHint()) return false;
    return stage === AttachmentStage.File || this.imagesAllowed() ||
      (this.optionsFailed && !this.optionsLoading && !this.changingOption);
  }

  private attachmentHint(photo: boolean = false): string {
    if (this.canWrite === false || this.active === false || this.readOnly || this.picking || this.dictating ||
      this.draft?.busy || this.draft?.pendingSend || this.draft?.pendingCommand || this.draft?.retired ||
      (this.chatCurrent && !this.chatCurrent())) {
      return localized(this.loading ? $r('app.string.loading') : $r('app.string.state_unavailable'));
    }
    if (photo && this.online && this.phoneAttachments && !this.imagesAllowed()) {
      if (this.optionsLoading) return localized($r('app.string.loading'));
      return localized(this.optionsFailed && !this.changingOption ? $r('app.string.action_retry') : $r('app.string.state_unavailable'));
    }
    if (this.phoneAttachments && this.online) return '';
    return localized(this.online && this.statusLoading ? $r('app.string.loading') : $r('app.string.state_unavailable'));
  }

  @Builder
  optionNote(message: string) {
    Text(message).fontSize(14).fontColor($r('app.color.orca_muted')).padding(5)
  }

  @Builder
  composerAddOptions() {
    Column() {
      if (this.optionsBinding !== this.rewindBinding() || this.chatOptions?.acceptsImages !== false) {
        this.optionRow(localized($r('app.string.attach_photo')), '', true, () => {
          if (!this.attachmentEnabled(AttachmentStage.Photo)) return;
          if (this.optionsFailed) this.syncChatOptions(true);
          else this.closeOptionFor(() => this.pickAttachments(true));
        }, false, $r('sys.symbol.picture'), false, AttachmentStage.Photo)
        this.optionDivider(44)
      }
      this.optionRow(localized($r('app.string.attach_file')), '', true, () => {
        if (this.attachmentEnabled(AttachmentStage.File)) this.closeOptionFor(() => this.pickAttachments(false));
      }, false, $r('sys.symbol.paperclip'), false, AttachmentStage.File)
    }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    if (this.chatOptions || this.contextText) {
      Column() {
        this.optionRow(localized($r('app.string.composer_settings')),
          this.models().find(model => model.id === this.chatOptions?.current.model)?.label ||
            this.chatOptions?.current.model || this.contextText,
          true, () => this.openOptionPage('settings'), false, $r('sys.symbol.slider_horizontal_2'), true)
      }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    }
    Column() {
      if (this.worktreeId) {
        this.optionRow(localized($r('app.string.workspace_files')), '', this.online, () => this.openOptionPage('files'),
          false, $r('sys.symbol.doc'), true)
        this.optionDivider(44)
      }
      this.optionRow(localized($r('app.string.option_skills')), this.skillCountLabel(), this.online,
        () => this.openOptionPage('skills'), false, $r('sys.symbol.lightbulb'), true)
      this.optionDivider(44)
      this.optionRow(localized($r('app.string.option_command_list')), '', this.online, () => this.openOptionPage('commands'),
        false, $r('sys.symbol.code_square'), true)
    }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    if (this.chatOptions?.current.interactionMode ||
      this.slashChoices('goal', 'command', 100).some(command => command.name === 'goal')) {
      Column() {
        if (this.chatOptions?.current.interactionMode) {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.doc')).fontSize(17).fontColor([$r('app.color.orca_muted')]).width(22)
            Text($r('app.string.option_plan_first')).layoutWeight(1).fontSize(15).fontColor($r('app.color.orca_ink'))
            Toggle({ type: ToggleType.Switch, isOn: this.chatOptions.current.interactionMode === 'plan' })
              .accessibilityText($r('app.string.option_plan_first')).enabled(this.canChangeOption())
              .onChange((on: boolean) => this.chooseOption('interactionMode', on ? 'plan' : 'default', false))
          }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12 })
          if (this.slashChoices('goal', 'command', 100).some(command => command.name === 'goal')) {
            this.optionDivider(44)
          }
        }
        if (this.slashChoices('goal', 'command', 100).some(command => command.name === 'goal')) {
          this.optionRow(localized($r('app.string.option_set_goal')), '', this.canInsertSlash(),
            () => this.chooseComposerCommand({ name: 'goal', kind: 'command', argumentHint: localized($r('app.string.option_goal_hint')) }),
            false, $r('sys.symbol.checkmark'), true)
        }
      }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    }
  }

  @Builder
  composerSessionSettings() {
    Column() {
      if (this.models().length || this.capabilities?.includes(MODEL_CATALOG)) {
        this.optionRow(localized($r('app.string.option_model')), this.models().find(model =>
          model.id === this.chatOptions?.current.model)?.label || this.chatOptions?.current.model || '',
          true, () => this.openOptionPage('model'), false, undefined, true)
        if (this.effortChoices().length) {
          this.optionDivider(12)
        }
      }
      if (this.effortChoices().length) {
        this.optionRow(localized($r('app.string.option_effort')), this.effortChoices().find(choice =>
          choice.value === this.chatOptions?.current.effort)?.label || '',
          true, () => this.openOptionPage('effort'), false, undefined, true)
      }
    }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    if (this.permissionChoices().length) {
      Text($r('app.string.permission')).fontSize(13).fontColor($r('app.color.orca_muted')).padding({ left: 12, top: 6 })
      Column() {
        ForEach(this.permissionChoices(), (choice: ChatPermissionChoice, index: number) => {
          if (index > 0) {
            this.optionDivider(44)
          }
          this.optionRow(choice.label, '', this.canChangeOption(),
            () => this.chooseOption('permissionMode', choice.value, false),
            choice.value === this.chatOptions?.current.permissionMode, $r('sys.symbol.lock'))
        }, (choice: ChatPermissionChoice) => choice.value + ':' + this.chatOptions?.current.permissionMode)
      }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    } else if (this.chatOptions?.current.permissionMode) {
      this.optionNote(chatPermissionLabel(this.chatOptions.current.permissionMode))
    }
    if (this.contextText) {
      this.optionNote(this.contextText)
    }
    if (this.canReadUsage()) {
      this.optionRow(localized($r('app.string.session_usage')), '', this.online, () => this.closeOptionFor(() => this.usageOpen = true))
    }
    if (this.capabilities?.includes(CHAT_MCP)) {
      this.optionRow(localized($r('app.string.agent22_mcp_title')), '', this.online, () => this.openOptionPage('mcp'), false, undefined, true)
    }
    if (this.chatOptions?.threadGoal || this.chatOptions?.reportedThreadGoal) {
      this.optionRow(localized($r('app.string.agent22_goal_title')), this.goal()?.objective ?? '', this.online,
        () => this.openOptionPage('goal'), false, undefined, true)
    }
  }

  @Builder
  goalSettings() {
    if (this.goal()) {
      this.optionNote(this.goalStatusLabel(this.goal()!.status) + ' · ' + this.goal()!.objective)
    }
    if (this.chatOptions?.threadGoal && this.capabilities?.includes(PHONE_THREAD_GOAL)) {
      TextArea({ text: this.goalText, placeholder: localized($r('app.string.agent22_goal_placeholder')) }).maxLength(4000)
        .constraintSize({ minHeight: 80, maxHeight: 180 })
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .barState(BarState.Off)
        .onChange(value => this.goalText = value)
      this.optionRow(localized($r('app.string.agent22_goal_save')), '', !this.goalBusy && !!this.goalText.trim() && this.canChangeOption(),
        () => this.changeGoal({ kind: 'set', objective: this.goalText.trim() }))
      if (this.goalStatusChange()) {
        this.optionDivider(12)
        this.optionRow(this.goalStatusChange() === 'paused' ? localized($r('app.string.agent22_goal_pause')) : localized($r('app.string.agent22_goal_resume')), '',
          !this.goalBusy && this.canChangeOption(), () => this.changeGoal({ kind: 'status',
            status: this.goalStatusChange() }))
      }
      if (this.goal()) {
        this.optionDivider(12)
        this.optionRow(localized($r('app.string.agent22_goal_clear')), '', !this.goalBusy && this.canChangeOption(), () => this.changeGoal({ kind: 'clear' }))
      }
    }
  }

  @Builder
  mcpSettings() {
    this.optionRow(this.mcpBusy ? localized($r('app.string.agent22_mcp_busy')) : localized($r('app.string.agent22_mcp_refresh')), '', this.online && !this.mcpBusy,
      () => this.requestMcp({ action: 'status' }))
    if (this.mcp?.status === 'unsupported') {
      this.optionNote(localized($r('app.string.agent22_mcp_unsupported')))
    } else if (this.mcp?.status === 'not-running') {
      this.optionNote(localized($r('app.string.agent22_mcp_inactive')))
    } else if (this.mcp?.status === 'ok' && !this.mcp.servers?.length) {
      this.optionNote(localized($r('app.string.agent22_mcp_empty')))
    }
    ForEach(this.mcp?.servers ?? [], (server: McpServer) => {
      Text(server.name).fontSize(16).fontWeight(FontWeight.Medium).padding({ left: 12, top: 10 })
      this.optionNote(this.mcpStatusLabel(server.status) +
        (typeof server.toolCount === 'number' ? ' · ' + localizedArgs($r('app.string.agent22_mcp_tools'), server.toolCount) : '') +
        (server.error ? ' · ' + server.error : ''))
      if (server.canToggle) {
        this.optionRow(server.status === 'disabled' ? localized($r('app.string.agent22_mcp_enable')) : localized($r('app.string.agent22_mcp_disable')), '', this.online && !this.mcpBusy,
          () => this.requestMcp({ action: 'toggle', server: server.name, enabled: server.status === 'disabled' }))
      }
      if (server.canReconnect) {
        if (server.canToggle) {
          this.optionDivider(12)
        }
        this.optionRow(localized($r('app.string.agent22_mcp_reconnect')), '', this.online && !this.mcpBusy,
          () => this.requestMcp({ action: 'reconnect', server: server.name }))
      }
      if (server.canSignIn) {
        if (server.canToggle || server.canReconnect) {
          this.optionDivider(12)
        }
        this.optionRow(localized($r('app.string.agent22_mcp_signin')), '', this.online && !this.mcpBusy,
          () => this.requestMcp({ action: 'signIn', server: server.name }))
      }
    }, (server: McpServer) => JSON.stringify(server))
    if (this.mcp?.signIn && /^https?:\/\//i.test(this.mcp.signIn.url)) {
      Text(localized($r('app.string.agent22_mcp_copy_url'))).fontSize(14).padding(12)
      Text(this.mcp.signIn.url).copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_ALL).padding(12)
      if (this.mcp.signIn.finish === 'callback') {
        TextInput({ text: this.mcpCallback, placeholder: localized($r('app.string.agent22_mcp_callback')) })
          .maxLength(8192).onChange(value => this.mcpCallback = value)
        this.optionRow(localized($r('app.string.agent22_mcp_finish')), '', this.online && !this.mcpBusy && /^https?:\/\//i.test(this.mcpCallback.trim()),
          () => this.requestMcp({ action: 'finishSignIn', server: this.mcp?.signIn?.server,
            callbackUrl: this.mcpCallback.trim() }))
      } else {
        this.optionRow(localized($r('app.string.agent22_mcp_reconnect_signin')), '', this.online && !this.mcpBusy,
          () => this.requestMcp({ action: 'reconnect', server: this.mcp?.signIn?.server }))
      }
    }
  }

  private mcpStatusLabel(status: string): string {
    switch (status) {
      case 'connected': return localized($r('app.string.agent22_mcp_connected'));
      case 'pending': return localized($r('app.string.agent22_mcp_connecting'));
      case 'needs-auth': return localized($r('app.string.agent22_mcp_auth'));
      case 'failed': return localized($r('app.string.agent22_mcp_connect_failed'));
      case 'disabled': return localized($r('app.string.agent22_mcp_disabled'));
      case 'not-started': return localized($r('app.string.agent22_mcp_waiting'));
      default: return localized($r('app.string.agent22_goal_status_unknown'));
    }
  }

  @Builder
  optionSheet() {
    Column({ space: 10 }) {
      Row() {
        Column().width(36).height(4).borderRadius(2).backgroundColor($r('app.color.orca_outline'))
          .accessibilityLevel('no')
      }.width('100%').justifyContent(FlexAlign.Center).margin({ top: 8 })
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      Row({ space: 10 }) {
        if (this.optionKind !== 'add' && this.optionKind !== 'settings') {
          Button(localized($r('app.string.action_back')), { type: ButtonType.Normal }).height(38).borderRadius(8)
            .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
            .onClick(() => this.openOptionPage(['files', 'skills', 'commands'].includes(this.optionKind) ?
              'add' : 'settings')).focusBox(actionFocus())
        }
        Text(this.optionTitle()).fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .textAlign(this.optionKind === 'add' ? TextAlign.Center : TextAlign.Start)
          .onAppear(() => {
            if (this.optionKind === 'add') attachmentTiming.mark(this.attachmentTicket, AttachmentStage.Menu);
          })
          .layoutWeight(1)
        if (this.optionKind !== 'add') {
          Button(localized($r('app.string.action_done')), { type: ButtonType.Normal }).height(38).borderRadius(RADIUS.tile).padding({ left: 12, right: 4 })
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .onClick(() => this.optionOpen = false).focusBox(actionFocus())
        }
      }.width('100%').constraintSize({ minHeight: 44 })
      if (['model', 'files', 'commands', 'skills'].includes(this.optionKind)) {
        TextInput({ text: this.optionQuery, placeholder: localizedArgs($r('app.string.search_placeholder'), this.optionTitle()) })
          .height(44).width('100%').fontColor($r('app.color.orca_ink')).maxLength(160)
          .onChange((query: string) => {
            this.optionQuery = query;
            if (this.optionKind === 'files') {
              this.searchSheetFiles(query);
            }
          })
      }
      if (this.sendProblem) {
        this.optionNote(this.sendProblem)
      }
      if (this.optionKind === 'model') {
        this.modelPicker()
      } else {
        Scroll() {
          Column({ space: this.optionKind === 'add' || this.optionKind === 'settings' ? 10 : 0 }) {
            if (this.optionKind === 'add') {
              this.composerAddOptions()
            } else if (this.optionKind === 'settings') {
              this.composerSessionSettings()
            } else if (this.optionKind === 'goal') {
              this.goalSettings()
            } else if (this.optionKind === 'mcp') {
              this.mcpSettings()
            } else if (this.optionKind === 'effort') {
              ForEach(this.effortChoices(), (choice: ChatOptionChoice, index: number) => {
                if (index > 0) {
                  this.optionDivider(12)
                }
                this.optionRow(choice.label || choice.value, '', this.canChangeOption(),
                  () => this.chooseOption('effort', choice.value), choice.value === this.chatOptions?.current.effort)
              }, (choice: ChatOptionChoice) => choice.value)
            } else if (this.optionKind === 'files') {
              ForEach(this.sheetFiles, (path: string, index: number) => {
                if (index > 0) {
                  this.optionDivider(12)
                }
                this.optionRow(path, '', this.online, () => this.addSheetFile(path))
              }, (path: string) => path)
              if (this.sheetLoading || this.sheetStatus || this.sheetFiles.length === 0) {
                this.optionNote(this.sheetLoading ? localized($r('app.string.loading_workspace_files')) : this.sheetStatus || localized($r('app.string.no_matching_files')))
              }
            } else {
              if (!this.canInsertSlash()) {
                this.optionNote(localized($r('app.string.insert_after_draft')))
              }
              ForEach(this.slashChoices(this.optionQuery.trim().toLowerCase(),
                this.optionKind === 'skills' ? 'skill' : 'command', 100), (command: SlashCommand, index: number) => {
                if (index > 0) {
                  this.optionDivider(12)
                }
                this.optionRow('/' + command.name, command.description ?? '', this.canInsertSlash(),
                  () => this.chooseComposerCommand(command))
              }, (command: SlashCommand) => command.name)
              if (this.slashChoices(this.optionQuery.trim().toLowerCase(),
                this.optionKind === 'skills' ? 'skill' : 'command', 100).length === 0) {
                this.optionNote(this.commandsLoading ? localized($r('app.string.loading_session_options')) : localized($r('app.string.no_matching_options')))
              }
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
            .backgroundColor(this.optionKind === 'add' || this.optionKind === 'settings' ?
              Color.Transparent : $r('app.color.orca_panel')).borderRadius(12).clip(true)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
          .scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16, top: 0, bottom: 12 })
  }

  @Builder
  contextDetailRow(label: string, value: string) {
    Row({ space: 12 }) {
      Text(label)
        .fontSize(15)
        .fontColor($r('app.color.orca_secondary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(value)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontFeature(TABULAR_NUMS_FEATURE)
        .fontColor($r('app.color.orca_ink'))
        .maxLines(1)
        .flexShrink(0)
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  contextDetailSheet() {
    Scroll() {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          Stack({ alignContent: Alignment.Center }) {
            Row()
              .width(64)
              .height(64)
              .border({ width: 6, color: this.contextSheetTrackColor() })
              .borderRadius(32)
              .accessibilityLevel('no')
            if (this.contextDetails.hasData && this.contextDetails.hasWindow && this.contextDetails.percent > 0) {
              Progress({ value: this.contextDetails.percent, total: 100, type: ProgressType.Ring })
                .width(64)
                .height(64)
                .backgroundColor(Color.Transparent)
                .color(this.contextSheetArcColor())
                .style({ strokeWidth: 6, shadow: false, enableScanEffect: false })
                .accessibilityLevel('no')
            }
            Text(this.contextDetails.rawPercent !== undefined
              ? this.contextDetails.rawPercent.toString() + '%'
              : (this.contextDetails.hasData ? this.contextDetails.usedLabel : '--'))
              .fontSize(this.contextDetails.rawPercent !== undefined ? 15 : 13)
              .fontWeight(FontWeight.Medium)
              .fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1)
          }
          .width(64)
          .height(64)
          .flexShrink(0)

          Column({ space: 4 }) {
            Text(this.contextDetails.hasData
              ? this.contextDetails.summaryLabel
              : localized($r('app.string.context_detail_waiting')))
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.contextDetails.hasData
              ? (this.contextDetails.isEstimate
                ? localized($r('app.string.context_detail_estimate'))
                : localized($r('app.string.context_detail_exact')))
              : localized($r('app.string.context_detail_empty_hint')))
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(3)
            if (this.contextDetails.hasWindow && this.contextDetails.hasData) {
              Text(localizedArgs($r('app.string.context_detail_remaining_short'), this.contextDetails.remainingLabel))
                .fontSize(META.fontSize)
                .lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_secondary'))
                .maxLines(1)
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.showCompactAction()) {
            Button({ type: ButtonType.Capsule }) {
              Text(localized($r('app.string.context_detail_compact')))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_accent'))
                .maxLines(1)
            }
            .height(34)
            .padding({ left: 14, right: 14 })
            .backgroundColor($r('app.color.orca_soft_accent'))
            .flexShrink(0)
            .enabled(this.canCompactNow())
            .opacity(this.canCompactNow() ? 1 : 0.45)
            .accessibilityText(localized($r('app.string.context_detail_compact_a11y')))
            .hoverEffect(HoverEffect.Highlight)
            .focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.97, y: 0.97 }) } })
            .onClick(() => this.triggerCompactFromContext())
          }
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor($r('app.color.orca_sheet_group'))
        .alignItems(VerticalAlign.Center)

        if (this.contextDetails.hasData || this.contextDetails.hasWindow) {
          Column() {
            if (this.contextDetails.usedTokens !== undefined) {
              this.contextDetailRow(localized($r('app.string.context_detail_used')),
                formatExactTokens(this.contextDetails.usedTokens) + ' tokens')
            }
            if (this.contextDetails.windowTokens !== undefined) {
              if (this.contextDetails.usedTokens !== undefined) {
                this.optionDivider(14)
              }
              this.contextDetailRow(localized($r('app.string.context_detail_window')),
                formatExactTokens(this.contextDetails.windowTokens) + ' tokens')
            } else if (this.contextDetails.hasData) {
              this.optionDivider(14)
              this.contextDetailRow(localized($r('app.string.context_detail_window')),
                localized($r('app.string.context_detail_unknown')))
            }
            if (this.contextDetails.remainingTokens !== undefined) {
              this.optionDivider(14)
              this.contextDetailRow(localized($r('app.string.context_detail_remaining')),
                formatExactTokens(this.contextDetails.remainingTokens) + ' tokens')
            }
            if (this.contextDetails.inputTokens !== undefined) {
              this.optionDivider(14)
              this.contextDetailRow(localized($r('app.string.context_detail_input')),
                formatExactTokens(this.contextDetails.inputTokens) + ' tokens')
            }
            if (this.contextDetails.cacheReadInputTokens !== undefined && this.contextDetails.cacheReadInputTokens > 0) {
              this.optionDivider(14)
              this.contextDetailRow(localized($r('app.string.context_detail_cache_read')),
                formatExactTokens(this.contextDetails.cacheReadInputTokens) + ' tokens')
            }
            if (this.contextDetails.cacheCreationInputTokens !== undefined && this.contextDetails.cacheCreationInputTokens > 0) {
              this.optionDivider(14)
              this.contextDetailRow(localized($r('app.string.context_detail_cache_write')),
                formatExactTokens(this.contextDetails.cacheCreationInputTokens) + ' tokens')
            }
            if (this.contextDetails.capturedAt !== undefined && formatContextClock(this.contextDetails.capturedAt)) {
              this.optionDivider(14)
              this.contextDetailRow(localized($r('app.string.context_detail_updated')),
                formatContextClock(this.contextDetails.capturedAt))
            }
          }
          .width('100%')
          .borderRadius(16)
          .clip(true)
          .backgroundColor($r('app.color.orca_sheet_group'))
        }

        if (this.canReadUsage()) {
          Column() {
            this.optionRow(localized($r('app.string.session_usage')), '', this.online, () => {
              this.openUsageAfterContext = true;
              this.contextOpen = false;
            }, false, undefined, true)
          }
          .width('100%')
          .borderRadius(16)
          .clip(true)
          .backgroundColor($r('app.color.orca_sheet_group'))
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 20 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  chatUsageSheet() {
    AccountUsageSheet({ service: this.service, hostId: this.hostId, sessionId: this.sessionId })
  }

  @Builder
  rewindSheet() {
    RewindConfirmation({ checking: this.rewindChecking, files: this.rewindFiles,
      supportsCheckpoints: this.capabilities?.includes(REWIND_FILES) === true, available: this.canRewind(),
      onRewind: () => this.rewind(), onCancel: () => { this.rewindOpen = false; } })
  }

  private quoteMessage(text: string): void {
    const next = formatQuoteDraft(this.draft.text, text);
    if (next !== this.draft.text) {
      this.draft.replaceText(next, next.length);
    }
  }

  @Builder
  transcript() {
    List({ scroller: this.scroller, initialIndex: this.follow ? this.tailIndex() : 0 }) {
      if (this.hasOlder) {
        ListItem() {
          Button(this.loadingOlder ? localized($r('app.string.loading')) : this.historyProblem ? localized($r('app.string.retry_history')) : localized($r('app.string.load_earlier')))
            .height(40).fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_soft_accent'))
            .enabled(this.online && !this.loadingOlder)
            .visibility(this.online ? Visibility.Visible : Visibility.Hidden)
            .accessibilityLevel(this.online ? 'auto' : 'no')
            .onClick(() => this.historyExpired ? this.load() : this.older())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
      }
      if (this.historyProblem) {
        ListItem() { Text(this.historyProblem).fontSize(13).fontColor($r('app.color.orca_danger')) }
      }
      LazyForEach(this.rows, (message: DataRow<TranscriptMessage>) => {
        ListItem() {
          Row() {
            ChatMessage({ row: message, disclosures: this.draft.disclosures,
              conversation: detailKey(this.hostId, this.sessionId),
              canRewind: this.canRewind(), onRewind: (id: string) => this.offerRewind(id),
              streaming: this.streamingKey === message.key,
              canQuote: !this.readOnly, onQuote: (text: string) => this.quoteMessage(text),
              canOpenItem: this.online && this.canOpenBotItem, botChat: !!this.botId,
              onOpenItem: this.onOpenItem,
              canOpenMedia: this.online, onMedia: (media: ChatMediaRef, gallery?: PhotoGallery) => this.openMedia(media, gallery),
              online: this.online, hostId: this.hostId, sessionId: this.sessionId, worktreeId: this.imageWorktreeId(),
              connectionEpoch: this.connectionEpoch, imageReads: this.imageReads,
              service: this.service, botId: this.botId, caps: this.caps,
              canAnswer: this.canAnswerItems(),
              onItemsChanged: this.onItemsChanged, onSourceChat: (chatId: string) => this.onSourceChat(chatId),
              canOpenDiff: !!this.worktreeId && this.online, onDiff: this.onDiff, onOpenFile: this.onOpenFile })
          }.width('100%').justifyContent(FlexAlign.Center)
            .onSizeChange((before, after) => {
              if (before.height && before.height !== after.height) {
                if (this.follow) this.scheduleBottom();
                else this.alignReading();
              }
            })
        }
      }, (message: DataRow<TranscriptMessage>) => message.key)
      ListItem() {
        Column() {
          if (this.working && this.turnStartedAt > 0) {
            this.turnElapsedBar()
          }
          if (this.workflows.length > 0 && this.online) {
            WorkflowSummaryCard({ runs: this.workflows, open: $workflowOpen })
          }
        }.width('100%').alignItems(HorizontalAlign.Center)
      }
      .height(this.workflows.length || (this.working && this.turnStartedAt > 0) ? undefined : 0)
      .accessibilityLevel(this.workflows.length || (this.working && this.turnStartedAt > 0) ? 'auto' : 'no')
    }
    .width('100%').height('100%')
    .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: SPACING.md })
    .contentEndOffset(this.transcriptEndInset())
    .onSizeChange(() => {
      this.scheduleBottom();
      this.alignReading();
    })
    .onScrollIndex((first: number, last: number) => {
      this.firstVisible = first;
      this.lastVisible = last;
      if (this.turnAnchors.length) {
        let atEnd = false;
        try {
          atEnd = this.scroller.isAtEnd();
        } catch {
          atEnd = false;
        }
        this.currentTurnIndex = (this.follow || atEnd) ?
          Math.max(0, this.turnAnchors.length - 1) :
          scrubberActiveTurnFromRow(this.turnAnchors, Math.max(0, first - this.historyHeader()));
      }
      this.schedulePhotoHistory();
    })
    .alignListItem(ListItemAlign.Center).scrollBar(BarState.Off).maintainVisibleContentPosition(true)
    .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
      if (offset !== 0 && isUserScroll(source)) {
        this.reader.begin();
        this.tail.userScroll();
        this.follow = false;
        this.reportTail(false);
      }
      return { offsetRemain: offset };
    })
    .onScrollStop(() => {
      const atEnd = this.scroller.isAtEnd();
      this.tail.scrollStopped(atEnd);
      this.follow = this.tail.enabled;
      if (this.reader.dragging) this.rememberReading();
      this.reportTail(atEnd);
    })
  }

  private turnToolSummary(): string {
    let count = 0;
    for (let index = this.lastDisplayRows.length - 1; index >= 0; index--) {
      const row = this.lastDisplayRows[index];
      if (row.role === 'user') {
        break;
      }
      // The transcript already pairs each call with its result, regardless of the group's display title.
      count += row.activities?.filter(entry => entry.sections[0]?.kind === 'tool').length ?? 0;
    }
    return count ? ' · ' + localizedArgs($r('app.string.agent22_mcp_tools'), count) : '';
  }

  @Builder
  turnElapsedBar() {
    Column({ space: SPACING.xxs }) {
      Button({ type: ButtonType.Normal }) {
        CompactStatusRow({
          useIconSlot: true,
          prominentTitle: false,
          title: localizedArgs($r('app.string.chat_working_elapsed'), this.formatElapsedLabel(this.turnStartedAt)),
          showChevron: true,
          expanded: this.turnDetailsOpen,
          interactive: true
        }) {
          Row() {
            WorkingSpinnerRing({ ringSize: 14, paused: !this.active })
          }.width(COMPACT_STATUS_ICON_SIZE).height(COMPACT_STATUS_ICON_SIZE)
            .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center).flexShrink(0)
        }
      }
      .width('100%').constraintSize({ minHeight: COMPACT_STATUS_MIN_INTERACTIVE_HEIGHT })
      .padding({ left: SPACING.sm, right: SPACING.sm, top: 0, bottom: 0 })
      .borderRadius(RADIUS.tile)
      .backgroundColor(Color.Transparent)
      .focusBox(actionFocus())
      .hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(localizedArgs($r('app.string.chat_working_elapsed'), this.formatElapsedLabel(this.turnStartedAt)) +
        '，' + localized($r('app.string.chat_turn_details')))
      .onClick(() => this.turnDetailsOpen = !this.turnDetailsOpen)
      if (this.turnDetailsOpen) {
        Column({ space: 4 }) {
          if (this.contextText) {
            Text(this.contextText)
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontColor($r('app.color.orca_secondary'))
              .width('100%')
          }
          Text(localizedArgs($r('app.string.chat_working_elapsed'), this.formatElapsedLabel(this.turnStartedAt)) +
            this.turnToolSummary())
            .fontSize(META.fontSize)
            .lineHeight(lineHeightFp(META))
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
        }
        .width('100%')
        .padding({ left: SPACING.sm, right: SPACING.sm, top: SPACING.xxs, bottom: SPACING.xxs })
      }
    }.width('100%').constraintSize({ maxWidth: 780 }).alignItems(HorizontalAlign.Start)
      .padding({ top: SPACING.xxs, bottom: SPACING.xxs })
  }

  @Builder
  runningSubtasksBar() {
    Column({ space: SPACING.sm }) {
      ForEach(this.runningSubtasks(), (task: AgentActivityRow) => {
        Button({ type: ButtonType.Capsule }) {
          Row({ space: SPACING.xs }) {
            HarnessIcon({ harness: task.agentType ?? '', model: task.model ?? '', iconSize: 16 })
            Text(task.title)
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (task.stateStartedAt) {
              Text(this.formatElapsedLabel(task.stateStartedAt))
                .fontSize(META.fontSize)
                .lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .flexShrink(0)
            }
          }.width('100%').alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .padding({ left: SPACING.md, right: 14, top: SPACING.sm, bottom: SPACING.sm })
        .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
        .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
        .border(surfaceBorder('capsule', this.theme === 'dark'))
        .borderRadius(22).clip(true)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .enabled(this.canOpenTask)
        .focusBox(actionFocus())
        .hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(task.title + (task.stateStartedAt ? '，' + this.formatElapsedLabel(task.stateStartedAt) : ''))
        .onClick(() => { if (this.canOpenTask) { this.onOpenTask(task); } })
      }, (task: AgentActivityRow) => JSON.stringify([task.key, task.status, task.stateStartedAt, task.agentType, task.model]))
    }.width('100%').constraintSize({ maxWidth: 780 })
      .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  previewChoice(version: number) {
    Column({ space: SPACING.sm }) {
      Text(this.draft.originalText || localized($r('app.string.draft_empty')))
        .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.InApp)
      Row({ space: SPACING.sm }) {
        Button(localized($r('app.string.draft_keep_source'))).layoutWeight(1)
          .onClick(() => this.draft.choosePreview(false, version))
        Button(localized($r('app.string.draft_keep_preview'))).layoutWeight(1)
          .onClick(() => this.draft.choosePreview(true, version))
      }.width('100%')
    }.padding(SPACING.sm)
  }

  @Builder
  deliveryNotices() {
    Column({ space: SPACING.sm }) {
      if (this.draft.storageFailed) {
        if (!this.draft.awaitingPreviewSave) {
          Notice({ title: this.draft.previewConflict ? localized($r('app.string.draft_preview_conflict')) :
            this.draft.awaitingCommandSave ? localized($r('app.string.draft_saving')) :
              localized($r('app.string.draft_storage_error')),
            action: !this.draft.previewConflict && this.draft.retryStorage ? localized($r('app.string.action_retry')) : '',
            onAction: () => { this.draft.retryStorage?.(); } })
        }
      }
      if (this.draft.previewConflict) {
        this.previewChoice(this.draft.originalVersion)
      }
      if (!this.readOnly) {
        if (this.rewindBusy) {
          Notice({ title: localized($r('app.string.agent22_rewind_running')) })
        } else if (this.draft.unconfirmedRewindEpoch) {
          PendingRewindNotice({ online: this.online, checking: this.rewindStatusChecking,
            canRelease: this.canReleasePendingRewind(), checkFailed: this.rewindStatusFailed,
            onCheck: () => this.checkPendingRewind(), onRelease: () => this.confirmPendingRewindRelease() })
        }
        if (!this.lastStatus?.awaitsBlockingQuestion && this.asyncQuestion && this.asyncQuestion.itemId !== this.skippedQuestion && !this.prompts.length &&
          this.draft.handledQuestion !== this.questionKey(this.asyncQuestion)) {
          this.questionCard(this.asyncQuestion)
        }
        if (this.draft.pendingSend && !this.draft.submitting) {
          Notice({ title: localized($r('app.string.chat_pending_review')), action: this.online && !this.draft.busy && this.canWrite ? localized($r('app.string.chat_confirm_retry')) : '',
            onAction: () => this.checkSend(true) })
        }
        if (this.draft.pendingCommand && !this.draft.busy) {
          Notice({ title: localized($r('app.string.chat_command_pending')), action: this.online && this.canWrite ? localized($r('app.string.retry_with_original')) : '',
            onAction: () => this.submitCommand(this.draft.pendingCommand!) })
        }
        if (this.promptProblem && !this.promptOpen) {
          Notice({ title: this.promptProblem, action: this.online ? localized($r('app.string.action_refresh')) : '', onAction: () => this.load() })
        }
        if (this.prompts.length) {
          Notice({
            title: this.prompts.length > 1 ? localizedArgs($r('app.string.pending_count'), this.prompts.length) :
              this.prompts[0].body.kind === 'approval' ? localized($r('app.string.approval_needed')) : localized($r('app.string.agent_waiting_answer')),
            action: localized($r('app.string.action_view')), onAction: () => this.promptOpen = true
          })
        }
        if (this.online && !this.working && !this.hostWorking && !this.draft.submitting) {
          if (this.continueTurnId && this.capabilities?.includes(PHONE_CONTINUE) &&
            this.continueRequested !== this.continueTurnId) {
            Notice({ title: localized($r('app.string.task_interrupted')), action: localized($r('app.string.continue_task')), onAction: () => this.continueWork() })
          } else if ((this.hostInterrupted || this.interrupted) && this.capabilities &&
            !this.capabilities.includes(PHONE_CONTINUE)) {
            Notice({ title: localized($r('app.string.task_interrupted')), detail: localized($r('app.string.continue_unsupported')) })
          }
        }
      }
    }.width('100%').constraintSize({ maxWidth: 780 })
      .backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.surface)
  }

  private attachmentTargetChanged(): boolean {
    if (!this.draft.attachments.length) return false;
    const live = this.service?.getHostSnapshot(this.hostId);
    const destination = JSON.stringify([this.hostId, this.previewIdentity, this.sessionId]);
    return live?.fault?.action === 'pair' || (!!live && pairingScope(live.profile) !== this.previewIdentity) ||
      this.draft.attachments.some(item => !!item.destination && item.destination !== destination);
  }

  private attachmentWaiting(): string {
    if (!this.active || !this.online) return t('attach_waiting', '等待重连');
    if (this.chatOptions?.acceptsImages === false) return localized($r('app.string.attach_no_image_model'));
    if (this.optionsFailed || this.statusFailed || (this.capabilities && !this.phoneAttachments)) {
      return localized($r('app.string.state_unavailable'));
    }
    return localized($r('app.string.upload_pending'));
  }

  @Builder
  composerFeedback() {
    Column() {
      if (this.attachmentTargetChanged()) {
        Text(attachmentNotice('target')).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
          .padding({ left: SPACING.sm, right: SPACING.sm, top: 4, bottom: 4 })
      } else if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
          .maxLines(this.compactDock ? 2 : 4).textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: SPACING.sm, right: SPACING.sm, top: 4, bottom: 4 })
          .onClick(() => this.getUIContext().getPromptAction().showToast({ message: this.sendProblem }))
      }
      if (!this.readOnly && this.draft.attachments.length) {
        ChatAttachmentBar({ draft: this.draft, waiting: this.attachmentWaiting(),
          photoTarget: this.attachmentTargetChanged() ? '' : this.service?.getHostSnapshot(this.hostId)?.profile.name ?? '',
          canAttach: this.online && this.canWrite && this.phoneAttachments && !this.dictating && !this.picking && !this.attachmentTargetChanged(),
          onRetry: (item: ChatDraftAttachment) => this.retryAttachment(item),
          onRemove: (uri: string) => {
            this.draft.attachments = this.draft.attachments.filter(item => item.uri !== uri);
            if (!this.draft.attachments.length) this.sendProblem = '';
          } })
      }
    }.width('100%').constraintSize({ maxWidth: 780 }).backgroundColor($r('app.color.orca_panel'))
      .borderRadius(RADIUS.control)
      .onSizeChange((_, size) => {
        const height = Math.ceil(parseFloat(size.height?.toString() ?? ''));
        if (Number.isFinite(height) && height >= 0 && height !== this.feedbackHeight) {
          this.feedbackHeight = height;
          this.scheduleBottom();
        }
      })
  }

  @Builder
  composerDock() {
    Column() {
      this.composerFeedback()
      Scroll(this.dockScroller) {
        Column({ space: SPACING.sm }) {
          this.deliveryNotices()
          if (!this.readOnly) {
            this.completions()
            if (this.runningSubtasks().length) {
              this.runningSubtasksBar()
            }
            if (this.queued.length || this.queueProblem || this.queueText) {
              this.queueCard()
            }
            ChatComposer({
              draft: this.draft, models: this.models(),
              harness: this.agent,
              modelId: this.chatOptions?.current?.model ?? '',
              effortLabel: this.currentEffortLabel(),
              effortValue: this.chatOptions?.current?.effort ?? '',
              effortOptions: this.effortChoices(),
              permissionLabel: this.chatOptions?.current.permissionMode ?
                chatPermissionLabel(this.chatOptions.current.permissionMode) : '',
              permissionValue: this.chatOptions?.current?.permissionMode ?? '',
              permissionOptions: this.permissionChoices(),
              permissionWarning: this.chatOptions?.current.permissionMode === 'full-access',
              canChangeOptions: this.canChangeOption(),
              contextText: this.contextText,
              contextPercent: this.contextDetails.percent,
              contextTone: this.contextDetails.tone,
              canOptions: !!this.chatOptions || !!this.contextText,
              compact: this.compactDock && !!this.feedbackHeight,
              canAdd: this.online && !this.dictating,
              onAdd: () => this.openOptionPage('add'),
              onOptions: () => this.openOptionPage('settings'),
              onModel: () => {
                if (this.models().length || this.capabilities?.includes(MODEL_CATALOG)) {
                  this.openOptionPage('model');
                } else {
                  this.openOptionPage('settings');
                }
              },
              onSelectModel: (id: string) => {
                if (id !== this.chatOptions?.current.model) {
                  this.chooseOption('model', id, false);
                }
              },
              onSelectEffort: (value: string) => {
                if (value !== this.chatOptions?.current.effort) {
                  this.chooseOption('effort', value, false);
                }
              },
              onSelectPermission: (value: string) => {
                if (value !== this.chatOptions?.current.permissionMode) {
                  this.chooseOption('permissionMode', value, false);
                }
              },
              onContext: () => {
                this.getUIContext().getFocusController().clearFocus();
                this.contextOpen = true;
              },
              canSend: this.online && this.canWrite && !this.draft.busy && !this.rewindBusy && !this.goalBusy &&
                !this.draft.pendingSend && !this.draft.pendingCommand,
              queueSend: this.queueWhileBusy(),
              canChooseDelivery: this.queueWhileBusy() && (this.working || this.hostWorking) &&
                commandInput(this.draft.text) === undefined,
              showStop: this.online && (this.working || this.hostWorking || this.draft.submitting) &&
                (!!this.stopTurnId || this.capabilities?.includes(CONVERSATION_STOP) === true),
              canStop: this.canStopWork(), onStop: () => this.stopWork(),
              picking: this.picking, dictating: this.dictating,
              onDictate: () => this.toggleDictation(), onSend: (queue?: boolean) => this.send(queue),
              canPasteImages: this.canPasteImages(),
              suggestion: this.suggestionValue(),
              suggestionToken: this.candidate?.token ?? '',
              onAcceptSuggestion: (token: string) => this.acceptSuggestion(token),
              onImage: (pictures: image.PixelMap[]) => this.pasteImages(pictures),
              onPasteImages: () => this.pasteImages(),
              onInput: (value: string, caret: number) => this.composerChanged(value, caret)
            })
          }
        }.width('100%').alignItems(HorizontalAlign.Center)
          .padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: this.readOnly ? 0 : SPACING.sm })
          .hitTestBehavior(HitTestMode.None)
          .onSizeChange((_, size) => this.resizeDock(size, true))
      }.width('100%').height(this.dockContentHeight || undefined)
        .constraintSize(this.feedbackHeight > 0 ?
          { maxHeight: 'calc(100% - ' + (this.feedbackHeight + this.gestureInset + (this.compactDock ? 0 : 64)).toString() + 'vp)' } :
          { maxHeight: 'calc(100% - ' + (64 + this.gestureInset).toString() + 'vp)' })
        .margin({ bottom: this.gestureInset })
        .scrollBar(BarState.Off)
        .hitTestBehavior(this.dockContentHeight > this.dockHeight ? HitTestMode.Default : HitTestMode.None)
        .onSizeChange((_, size) => this.resizeDock(size, false))
    }.width('100%').hitTestBehavior(HitTestMode.None)
      .bindSheet($$this.optionOpen, this.optionSheet(), {
        height: this.optionKind === 'add' ? '57%' : this.optionKind === 'settings' ? '51%' : '60%',
        preferType: SheetType.BOTTOM, blurStyle: surfaceSheetBlurStyle(),
        backgroundColor: surfaceSheetBackground(this.theme === 'dark'), showClose: false, dragBar: false,
        onDisappear: () => this.optionClosed()
      })
  }

  build() {
    Column() {
      Column() {
        Column() {
          Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (this.messageCount > 0 || this.workflows.length > 0 || this.hasOlder || this.historyProblem) {
          this.transcript()
          if (!this.follow) {
            Row() {
              if (this.unreadBelow) {
                Text($r('app.string.chat_new_below')).fontSize(13).fontColor($r('app.color.orca_accent'))
                  .padding({ left: SPACING.sm }).onClick(() => this.bottom())
              }
              ActionIcon({ glyph: $r('sys.symbol.arrow_down'), label: localized($r('app.string.back_to_bottom')),
                action: () => this.bottom() })
                .borderRadius(RADIUS.floating).clip(true)
            }.margin({ right: SPACING.sm, bottom: this.transcriptEndInset() })
              .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
              .border(surfaceBorder('capsule', this.theme === 'dark'))
              .borderRadius(RADIUS.floating)
              .shadow(surfaceShadow('capsule', this.theme === 'dark'))
          }
          if (shouldShowTurnScrubber(this.turnAnchors.length)) {
            ChatTurnScrubber({
              anchors: this.turnAnchors,
              activeIndex: this.currentTurnIndex,
              topInset: SPACING.md,
              bottomInset: this.scrubberBottomInset(),
              onJump: (anchor: ChatTurnAnchor) => this.jumpToTurn(anchor)
            })
          }
        } else {
          Column() {
            if (this.loading) {
              LoadingSkeleton({ label: localized($r('app.string.loading_chat')), chat: true })
            } else if (this.working && this.turnStartedAt > 0) {
              this.turnElapsedBar()
            } else if (!this.problem && this.online && this.journalEpoch) {
              Text($r('app.string.no_messages')).fontSize(14).fontColor($r('app.color.orca_muted')).padding(10)
            }
          }.width('100%').height('100%').alignItems(HorizontalAlign.Center)
            .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: SPACING.md, bottom: this.transcriptEndInset() })
        }
        if (this.problem && this.online) {
          Notice({ title: localized($r('app.string.chat_sync_failed_title')), detail: this.problem, action: localized($r('app.string.action_retry')), onAction: () => this.load() })
            .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)')
            .position({ x: SCREEN_INSET, y: SPACING.sm })
            .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
            .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
            .border(surfaceBorder('capsule', this.theme === 'dark'))
            .borderRadius(RADIUS.surface).clip(true)
            .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        }
        if (!this.readOnly || this.sendProblem) {
          this.composerDock()
        }
        if (this.gestureInset > 0) {
          // Keep the list visible behind the indicator. No app action or gesture owns this strip.
          Row().width('100%').height(this.gestureInset).backgroundColor(Color.Transparent)
            .hitTestBehavior(HitTestMode.Block).accessibilityLevel('no')
        }
      }
      .width('100%').layoutWeight(1)
      .onSizeChange((_, size) => {
        this.compactDock = parseFloat(size.height?.toString() ?? '') - this.gestureInset < 360;
      })
      .bindSheet($$this.promptOpen, this.promptSheet(), {
        title: { title: localized($r('app.string.pending_requests')) }, height: SheetSize.LARGE, showClose: true,
        backgroundColor: $r('app.color.orca_background')
      })
          }
          .width('100%').height('100%').alignItems(HorizontalAlign.Center).backgroundColor($r('app.color.orca_chat_canvas'))
          // Each bindSheet is keyed by its host node; keep media, rewind, usage and context on separate hosts.
          .bindSheet($$this.mediaOpen, this.mediaSheet(), {
            title: { title: this.mediaSheetTitle() }, height: SheetSize.LARGE, showClose: true,
            backgroundColor: $r('app.color.orca_sheet_surface'),
            onDisappear: () => {
              this.media = undefined;
              this.gallery = undefined;
              this.mediaRpc = undefined;
              this.mediaImageCurrent = () => false;
            }
          })
        }
        .width('100%').height('100%')
        .bindSheet($$this.rewindOpen, this.rewindSheet(), {
          title: { title: localized($r('app.string.agent22_rewind_title')) }, height: '48%', showClose: true,
          backgroundColor: $r('app.color.orca_sheet_surface')
        })
      }
      .width('100%').height('100%')
      .bindSheet($$this.usageOpen, this.chatUsageSheet(), {
        title: { title: localized($r('app.string.session_usage')) }, height: SheetSize.LARGE, showClose: true,
        backgroundColor: $r('app.color.orca_grouped')
      })
    }
    .width('100%').height('100%')
    .bindSheet($$this.contextOpen, this.contextDetailSheet(), {
      title: { title: localized($r('app.string.context_detail_title')) },
      height: '48%',
      preferType: SheetType.BOTTOM,
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
      showClose: true,
      onDisappear: () => {
        if (this.openUsageAfterContext) {
          this.openUsageAfterContext = false;
          if (this.visible) {
            this.usageOpen = true;
          }
        }
      }
    })
  }

  @Builder
  mediaSheet() {
    ChatMediaSheet({ rpc: this.mediaRpc, media: this.media, hostTitle: this.mediaSheetTitle(), sessionId: this.sessionId,
      worktreeId: this.imageWorktreeId(), imageCurrent: this.mediaImageCurrent,
      imageReads: this.imageReads, imageHost: this.hostId, gallery: this.gallery,
      online: this.online, connectionEpoch: this.connectionEpoch })
  }
}
