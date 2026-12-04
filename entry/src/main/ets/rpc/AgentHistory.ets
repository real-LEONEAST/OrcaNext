export const AGENT_HISTORY = 'aiVault.v1';
export const REVEAL_AGENT_SESSION = 'agent-session.structured.reveal.v1';

export interface HistoryMessage {
  role: string;
  text: string;
}

export interface HistoryChat {
  sessionId: string;
  workspaceId: string;
}

export interface HistorySession {
  id: string;
  agent: string;
  title: string;
  cwd?: string | null;
  cwdAliases?: string[];
  filePath?: string;
  updatedAt?: string | null;
  modifiedAt?: string;
  messageCount?: number;
  queuedMessageCount?: number;
  subagentTranscriptCount?: number;
  previewMessages: HistoryMessage[];
  structuredSession?: HistoryChat;
}

export interface HistoryScanIssue {
  kind?: string;
}

export interface HistoryScan {
  sessions: HistorySession[];
  issues: HistoryScanIssue[];
  cancelled?: true;
  wslReaderPreparing?: true;
}
