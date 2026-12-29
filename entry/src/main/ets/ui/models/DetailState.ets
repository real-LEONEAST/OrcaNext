import type { EncryptedDraftStore } from '../../storage/EncryptedDraftStore';
import { CHAT_MEMORY_SESSION_LIMIT } from '../../storage/CachePolicy';
import type { ChatSendParams, UploadedChatAttachment } from '../../rpc/RuntimeRpc';
import type { ConversationCommand } from '../../rpc/ChatCommands';
import { AttachmentEvent, AttachmentIssue, AttachmentPhase, AttachmentSelection, ChatDraftAttachment,
  attachmentNotice, nextAttachmentTransfer, selectAttachments, traceAttachment } from './AttachmentTransfer';
import type { MentionEdit } from './ChatMentions';

export type PrimarySection = 'feed' | 'agents' | 'workspace' | 'bot' | 'usage' | 'automation' | 'activity' | 'tasks' | 'artifacts' | 'settings';

export function activeSection(section: PrimarySection, top?: string): PrimarySection {
  if (top === 'settings') {
    return 'settings';
  }
  if (top === 'workspace' || top === 'bot-chat' || top === 'bot-items' ||
    top === 'bot-groups' || top === 'automations') {
    return top === 'workspace' ? 'workspace' : 'bot';
  }
  return section;
}

export function detailKey(host: string, target: string): string {
  return JSON.stringify([host, target]);
}

export function replaceTopDetail(compact: boolean, top: string, fromNotice: boolean, topFromNotice: boolean): boolean {
  if (compact) {
    return top === 'session' && fromNotice && topFromNotice;
  }
  return top !== '' && top !== 'workspace' && top !== 'agent-activity' && top !== 'home-bot-catalog';
}

export class DisclosureState {
  private readonly expanded = new Set<string>();

  isExpanded(key: string): boolean {
    return this.expanded.has(key);
  }

  setExpanded(key: string, expanded: boolean): void {
    if (expanded) {
      this.expanded.add(key);
    } else {
      this.expanded.delete(key);
    }
  }
}

export class BotListPosition {
  private readonly offsets = new Map<string, number>();

  read(host: string, bot: string): number {
    return this.offsets.get(detailKey(host, bot)) ?? 0;
  }

  save(host: string, bot: string, offset: number): void {
    this.offsets.set(detailKey(host, bot), offset);
  }
}

export class SessionSelection {
  tabId: string = '';
  mode: string = 'chat';
}

@Observed
export class ChatDraft {
  readonly disclosures = new DisclosureState();
  composing = false;
  private deferred?: MentionEdit;
  mounted = 0;
  saved = false;
  storageFailed = false;
  // Keep the preview dirty until its linked save settles. Pending edits
  // during an older send are not storage errors.
  awaitingPreviewSave = false;
  awaitingCommandSave = false;
  retryStorage?: () => Promise<void>;
  private readonly editors = new Set<ChatDraft>();
  private owner?: ChatDraft;
  private ownerVersion = 0;
  private acceptedVersion = -1;
  private waitingForSentClear = false;
  private unsyncedEdit = false;
  previewConflict = false;

  linkPreview(source: ChatDraft): void {
    this.owner = source;
    this.ownerVersion = source.version;
    this.waitingForSentClear = (!!source.pendingSend && source.pendingVersion === source.version) ||
      (!!source.pendingCommand && source.commandVersion === source.version);
    this.observePreview();
    this.onEdit = () => this.forwardEdit();
    this.retryStorage = async (): Promise<void> => {
      if (this.retired || source.retired) return;
      if (this.unsyncedEdit) this.forwardEdit();
      if (!this.unsyncedEdit) await source.retryStorage?.();
    };
  }

  private forwardEdit(): void {
    const source = this.owner;
    if (!source || source.retired || this.retired) return;
    // The only intervening version a preview may cross is the empty edit
    // produced by acceptance of the exact message pending when it opened.
    if (this.waitingForSentClear && source.acceptedVersion === this.ownerVersion &&
      source.version === this.ownerVersion + 1 && !source.text) this.ownerVersion = source.version;
    this.previewConflict = source.version !== this.ownerVersion;
    this.unsyncedEdit = this.previewConflict || (source.busy && !source.pendingSend && !source.pendingCommand);
    this.awaitingCommandSave = false;
    this.awaitingPreviewSave = false;
    if (this.unsyncedEdit) {
      this.storageFailed = true;
      return;
    }
    // The prepared RPC owns an immutable body. Advancing the draft immediately
    // protects both a new edit and an intentional clear from the old receipt.
    this.waitingForSentClear = false;
    source.replaceText(this.text, this.caret);
    this.ownerVersion = source.version;
    this.awaitingPreviewSave = !!source.pendingSend && !source.storageFailed && !!source.retryStorage;
    this.awaitingCommandSave = !!source.pendingCommand && !source.storageFailed && !!source.retryStorage;
    this.storageFailed = source.storageFailed || !!source.pendingSend || this.awaitingCommandSave;
  }

  // Directory results can beat the deferred write callback. Compare the
  // actual versions here before allowing either preview route to disappear.
  holdPreview(): boolean {
    if (this.composing) return true;
    if (!this.owner || this.retired) return false;
    this.observePreview();
    return this.previewConflict || this.unsyncedEdit;
  }

  get originalText(): string {
    return this.owner?.text ?? '';
  }

  get originalVersion(): number {
    return this.owner?.version ?? -1;
  }

  choosePreview(usePreview: boolean, version: number): void {
    const source = this.owner;
    if (!source || source.retired || this.retired || !this.previewConflict || this.composing ||
      source.composing || version !== source.version) return;
    this.ownerVersion = version;
    this.waitingForSentClear = false;
    this.previewConflict = false;
    this.unsyncedEdit = false;
    if (usePreview) {
      this.forwardEdit();
    } else {
      this.text = source.text;
      this.caret = source.caret;
      this.replacement = { raw: this.text, caret: this.caret };
      this.storageFailed = source.storageFailed;
    }
  }

  observePreview(): void {
    if (!this.owner || this.retired) return;
    if (this.owner.retired) {
      this.retire();
      return;
    }
    this.owner.editors.add(this);
    if (this.version && this.ownerVersion !== this.owner.version) this.previewConflict = true;
    if (this.owner.saved || this.owner.storageFailed || this.previewConflict) this.awaitingPreviewSave = false;
    if (this.owner.saved || this.owner.storageFailed || this.previewConflict) this.awaitingCommandSave = false;
    this.storageFailed = this.unsyncedEdit || this.owner.storageFailed || this.previewConflict ||
      this.awaitingPreviewSave || this.awaitingCommandSave;
  }

  releasePreview(): void {
    if (!this.mounted) this.owner?.editors.delete(this);
  }

  storageResult(failed: boolean): void {
    this.storageFailed = failed;
    this.editors.forEach(copy => {
      if (copy.version && copy.ownerVersion !== this.version) copy.previewConflict = true;
      copy.awaitingPreviewSave = false;
      copy.awaitingCommandSave = false;
      copy.storageFailed = failed || copy.unsyncedEdit || copy.previewConflict;
    });
  }
  version = 0;
  caret = 0;
  transferSerial = 0;
  pendingVersion = 0;
  commandVersion = 0;
  loading?: Promise<void>;
  onEdit?: () => void;
  onStored?: () => void;
  text: string = '';
  replacement?: MentionEdit = undefined;
  fileReferences: string[] = [];
  attachments: ChatDraftAttachment[] = [];
  busy: boolean = false;
  sending: boolean = false;
  submitting: boolean = false;
  pendingSend?: ChatSendParams = undefined;
  pendingCommand?: ConversationCommand = undefined;
  unconfirmedRewindEpoch: string = '';
  handledQuestion: string = '';
  questionEpoch: string = '';
  pendingQuestion: string = '';
  retiredQuestions: Set<string> = new Set<string>();
  retired: boolean = false;

  releasable(): boolean {
    if (Array.from(this.editors).some(copy => copy.mounted > 0 || copy.composing)) return false;
    return !this.mounted && !this.storageFailed && (this.saved || (!this.version && !this.text)) && !this.attachments.length && !this.pendingCommand &&
      !this.pendingSend && !this.busy && !this.sending && !this.pendingQuestion && !this.unconfirmedRewindEpoch &&
      !this.retiredQuestions.size && !this.handledQuestion;
  }

  retire(): void {
    this.retired = true;
    this.awaitingPreviewSave = false;
    this.deferred = undefined;
    this.owner?.editors.delete(this);
    this.owner = undefined;
    this.editors.forEach(copy => copy.retire());
    this.editors.clear();
    this.retryStorage = undefined;
    this.onEdit = undefined;
    this.onStored = undefined;
    this.text = '';
    this.replacement = undefined;
    this.fileReferences = [];
    this.attachments = [];
    this.pendingSend = undefined;
    this.pendingCommand = undefined;
    this.unconfirmedRewindEpoch = '';
    this.handledQuestion = '';
    this.questionEpoch = '';
    this.pendingQuestion = '';
    this.retiredQuestions.clear();
  }

  restore(text: string, caret: number): void {
    if (this.retired || this.version || this.text) return;
    if (this.composing) {
      this.deferred = { raw: text, caret };
      return;
    }
    this.saved = true;
    this.text = text;
    this.caret = caret;
    this.replacement = { raw: text, caret };
    if (!this.pendingSend && !this.pendingCommand && !this.busy) {
      this.editors.forEach(copy => copy.restore(text, caret));
    }
  }

  finishComposition(): void {
    this.composing = false;
    const deferred = this.deferred;
    if (!deferred || this.retired) return;
    // Wait for the editor to finish the change callback. A committed edit
    // (including clearing the text) always wins before a cancelled IME restore.
    Promise.resolve().then(() => {
      if (this.deferred !== deferred || this.composing || this.retired) return;
      this.deferred = undefined;
      this.restore(deferred.raw, deferred.caret);
    });
  }

  moveCaret(caret: number): void {
    if (this.retired || !this.text || caret === this.caret || caret < 0 || caret > this.text.length) return;
    this.caret = caret;
    this.saved = false;
    this.onEdit?.();
  }

  editText(text: string, caret: number = text.length): void {
    if (this.retired) return;
    this.deferred = undefined;
    this.version++;
    this.saved = false;
    this.text = text;
    this.caret = Math.max(0, Math.min(text.length, caret));
    this.onEdit?.();
  }

  replaceText(text: string, caret: number = text.length): void {
    if (this.retired) return;
    this.editText(text, caret);
    this.replacement = { raw: text, caret: this.caret };
  }

  acceptSent(version: number): void {
    if (this.retired || this.version !== version) return;
    this.acceptedVersion = version;
    this.fileReferences = [];
    this.replaceText('');
    // A second editor may already have been showing this version when Send
    // started. Retire its matching text without feeding another edit back.
    this.editors.forEach(copy => {
      if (copy.retired || copy.unsyncedEdit || copy.previewConflict || copy.ownerVersion !== version) return;
      copy.ownerVersion = this.version;
      copy.waitingForSentClear = false;
      copy.deferred = undefined;
      if (copy.text) {
        copy.text = '';
        copy.caret = 0;
        copy.replacement = { raw: '', caret: 0 };
      }
    });
  }

  traceAttachment(event: AttachmentEvent, count: number = 0): void {
    traceAttachment(event, count, this.attachments.length);
  }

  attachmentProblem(issue: AttachmentIssue): string {
    this.traceAttachment(issue);
    return attachmentNotice(issue);
  }

  addPicked(picked: ChatDraftAttachment[], limit: number, destination: string,
    imageIssue?: AttachmentIssue, ticket?: number): AttachmentSelection {
    const selection = selectAttachments(this.attachments, picked, limit, destination, imageIssue, ticket);
    if (selection.added.length) {
      selection.added.forEach(item => { item.attempt = ++this.transferSerial; });
      this.attachments = [...this.attachments, ...selection.added];
    }
    return selection;
  }

  interruptUploads(): void {
    this.attachments.forEach(item => {
      if (item.transfer.phase === 'uploading') {
        this.traceAttachment('interrupted');
        this.transfer(item.uri, 'queued');
      }
    });
  }

  transfer(uri: string, phase: AttachmentPhase, percent: number = 0, uploaded?: UploadedChatAttachment,
    thumbnail?: string): void {
    if (this.retired) return;
    this.attachments = this.attachments.map(item => {
      if (item.uri !== uri) {
        return item;
      }
      const transfer = nextAttachmentTransfer(item.transfer, phase, percent, uploaded);
      const next: ChatDraftAttachment = { uri: item.uri, name: item.name, image: item.image, bytes: item.bytes,
        destination: item.destination, previewTicket: item.previewTicket, attempt: item.attempt, thumbnail: thumbnail ?? item.thumbnail, transfer };
      return next;
    });
  }
}

export class Drafts {
  storage?: EncryptedDraftStore;
  private readonly recent = new Map<ChatDraft, string[]>();
  private readonly chats = new Map<string, Map<string, ChatDraft>>();
  private readonly terminals = new Map<string, Map<string, string>>();
  private readonly scopes = new Map<string, string>();
  private readonly revisions = new Map<string, number>();

  revision(host: string): number {
    return this.revisions.get(host) ?? 0;
  }

  bind(host: string, scope: string): boolean {
    if (this.scopes.get(host) === scope) return false;
    const replaced = this.scopes.has(host) || this.chats.has(host) || this.terminals.has(host);
    if (replaced) this.retire(host);
    this.scopes.set(host, scope);
    return replaced;
  }

  retire(host: string): void {
    this.chats.get(host)?.forEach(draft => {
      this.recent.delete(draft);
      draft.retire();
    });
    this.chats.delete(host);
    this.terminals.delete(host);
    this.scopes.set(host, '');
    this.revisions.set(host, this.revision(host) + 1);
  }

  chat(host: string, target: string, scope?: string): ChatDraft {
    // An old page cannot rebind its host. Only the service observer owns that transition.
    const current = this.scopes.get(host);
    if (scope === '' || current === '' || (scope !== undefined && current !== undefined && current !== scope)) {
      const invalid = new ChatDraft();
      invalid.retire();
      return invalid;
    }
    if (scope && current === undefined) this.scopes.set(host, scope);
    let bucket = this.chats.get(host);
    if (!bucket) {
      bucket = new Map<string, ChatDraft>();
      this.chats.set(host, bucket);
    }
    let draft = bucket.get(target);
    if (!draft) {
      draft = new ChatDraft();
      bucket.set(target, draft);
      const identity = this.scopes.get(host);
      if (identity && this.storage) {
        this.storage.bind(host, identity, target, draft);
        draft.onStored = () => this.trim();
      }
    }
    this.recent.delete(draft);
    this.recent.set(draft, [host, target]);
    this.trim(CHAT_MEMORY_SESSION_LIMIT, draft);
    return draft;
  }

  // A preview editor exposes only text, even if the live draft has an unresolved operation.
  preview(host: string, target: string, scope: string): ChatDraft {
    const copy = new ChatDraft();
    const source = this.chat(host, target, scope);
    if (source.retired) {
      copy.retire();
      return copy;
    }
    copy.linkPreview(source);
    if (source.text && ((!source.pendingSend && !source.pendingCommand && !source.busy) ||
      (source.pendingCommand && source.commandVersion !== source.version) ||
      (source.pendingSend && source.pendingVersion !== source.version))) {
      copy.restore(source.text, source.caret);
    }
    copy.loading = source.loading;
    return copy;
  }

  transferPreview(host: string, target: string, scope: string, preview: ChatDraft): void {
    if (!preview.text || !preview.version || preview.retired || preview.previewConflict) return;
    const draft = this.chat(host, target, scope);
    const version = preview.version;
    const apply = (): void => {
      if (!draft.retired && !draft.text && !draft.version && !draft.storageFailed && !preview.retired &&
        preview.version === version) draft.replaceText(preview.text, preview.caret);
    };
    if (draft.loading) draft.loading.then(apply);
    else apply();
  }

  remove(host: string, target: string): Promise<void> {
    const draft = this.chats.get(host)?.get(target);
    if (draft) {
      this.recent.delete(draft);
      this.chats.get(host)?.delete(target);
      draft.retire();
    }
    const scope = this.scopes.get(host);
    return scope && this.storage ? this.storage.remove(host, scope, target) : Promise.resolve();
  }

  trim(limit: number = CHAT_MEMORY_SESSION_LIMIT, keep?: ChatDraft): void {
    this.recent.forEach((address, draft) => {
      if (this.recent.size <= limit || draft === keep || !draft.releasable()) return;
      this.recent.delete(draft);
      this.chats.get(address[0])?.delete(address[1]);
      draft.retire();
    });
  }

  terminal(host: string, target: string): string {
    return this.terminals.get(host)?.get(target) ?? '';
  }

  saveTerminal(host: string, target: string, text: string, revision: number = this.revision(host)): void {
    if (revision !== this.revision(host) || this.scopes.get(host) === '') return;
    let bucket = this.terminals.get(host);
    if (!bucket) {
      bucket = new Map<string, string>();
      this.terminals.set(host, bucket);
    }
    if (text) bucket.set(target, text);
    else bucket.delete(target);
  }
}
