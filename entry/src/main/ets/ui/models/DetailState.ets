import { CHAT_MEMORY_SESSION_LIMIT } from '../../storage/CachePolicy';
import type { ChatSendParams, UploadedChatAttachment } from '../../rpc/RuntimeRpc';
import type { ConversationCommand } from '../../rpc/ChatCommands';
import { AttachmentPhase, ChatDraftAttachment, nextAttachmentTransfer } from './AttachmentTransfer';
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
  mounted = 0;
  saved = false;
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
    return !this.mounted && (!this.text || this.saved) && !this.attachments.length && !this.pendingCommand &&
      !this.pendingSend && !this.busy && !this.sending && !this.pendingQuestion && !this.unconfirmedRewindEpoch &&
      !this.retiredQuestions.size && !this.handledQuestion;
  }

  retire(): void {
    this.retired = true;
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

  editText(text: string): void {
    if (this.retired) return;
    this.saved = false;
    this.text = text;
  }

  replaceText(text: string, caret: number = text.length): void {
    if (this.retired) return;
    this.saved = false;
    this.text = text;
    this.replacement = { raw: text, caret };
  }

  transfer(uri: string, phase: AttachmentPhase, percent: number = 0, uploaded?: UploadedChatAttachment): void {
    if (this.retired) return;
    this.attachments = this.attachments.map(item => {
      if (item.uri !== uri) {
        return item;
      }
      const transfer = nextAttachmentTransfer(item.transfer, phase, percent, uploaded);
      const next: ChatDraftAttachment = { uri: item.uri, name: item.name, image: item.image, bytes: item.bytes, transfer };
      return next;
    });
  }
}

export class Drafts {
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
    }
    this.recent.delete(draft);
    this.recent.set(draft, [host, target]);
    this.trim(CHAT_MEMORY_SESSION_LIMIT, draft);
    return draft;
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
