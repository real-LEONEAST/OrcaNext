import { ChatDraftAttachment } from '../ChatAttachmentPicker';

export class SessionSelection {
  tabId: string = '';
  mode: string = 'chat';
}

export interface ChatDraft {
  text: string;
  attachments: ChatDraftAttachment[];
}

export class Drafts {
  private readonly chats = new Map<string, ChatDraft>();
  private readonly terminals = new Map<string, string>();

  chat(host: string, target: string): ChatDraft | undefined {
    return this.chats.get(JSON.stringify([host, target]));
  }

  saveChat(host: string, target: string, draft: ChatDraft): void {
    const key = JSON.stringify([host, target]);
    if (draft.text || draft.attachments.length) {
      this.chats.set(key, draft);
    } else {
      this.chats.delete(key);
    }
  }

  terminal(host: string, target: string): string {
    return this.terminals.get(JSON.stringify([host, target])) ?? '';
  }

  saveTerminal(host: string, target: string, text: string): void {
    const key = JSON.stringify([host, target]);
    if (text) {
      this.terminals.set(key, text);
    } else {
      this.terminals.delete(key);
    }
  }
}
