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

  editText(text: string): void {
    this.text = text;
  }

  replaceText(text: string, caret: number = text.length): void {
    this.text = text;
    this.replacement = { raw: text, caret };
  }

  transfer(uri: string, phase: AttachmentPhase, percent: number = 0, uploaded?: UploadedChatAttachment): void {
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
  private readonly chats = new Map<string, ChatDraft>();
  private readonly terminals = new Map<string, string>();

  chat(host: string, target: string): ChatDraft {
    const key = detailKey(host, target);
    let draft = this.chats.get(key);
    if (!draft) {
      draft = new ChatDraft();
      this.chats.set(key, draft);
    }
    return draft;
  }

  terminal(host: string, target: string): string {
    return this.terminals.get(detailKey(host, target)) ?? '';
  }

  saveTerminal(host: string, target: string, text: string): void {
    const key = detailKey(host, target);
    if (text) {
      this.terminals.set(key, text);
    } else {
      this.terminals.delete(key);
    }
  }
}
