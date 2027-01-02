import { utf8 } from '../protocol/Bytes';
import type { ChatItem } from './RuntimeRpc';

export const CURRENT_REQUESTS = 'agent-session.current-requests.v1';
export const REGISTERED_AGENTS = 'agent-session.structured.registered-agents.v1';
export const PI_DIALOGS = 'agent-session.structured.pi-dialogs.v1';
export const CHAT_LAUNCH_CHOICE = 'agent-session.structured.client-launch-mode.v1';
export const TURN_ITEMS = 'agent-session.turn-item.v1';
export const QUESTION_ANSWERS = 'agent-session.question-answers.v1';
export const CONVERSATION_STOP = 'agent-session.conversation-stop.v1';
export const PHONE_CONTINUE = 'agent-session.continue-interrupted.phone.v1';
export const WORKTREE_REPLAY = 'worktree.create-replay-only.v1';

export interface AgentChoice {
  agent: string;
}

export interface AgentCatalog {
  agents: AgentChoice[];
}

export interface AgentCreateSupport {
  supported: boolean;
  reason?: string;
}

export interface AgentCreateFields {
  agent: string;
  worktree: string;
}

export interface MutationEnvelope {
  sessionId: string;
  clientOperationId: string;
  expectedRuntimeFence: number | null;
  payloadFingerprint: string;
}

export interface AgentCreateParams extends AgentCreateFields {
  envelope: MutationEnvelope;
}

export interface MutationRefusal {
  code: string;
  createAttemptRefusedBeforeCommit?: boolean;
}

export interface AgentCreateReceipt {
  sessionId: string;
}

export interface AgentMutationResult<T> {
  ok: boolean;
  value?: T;
  refusal?: MutationRefusal;
  fence?: number;
}

export interface WorktreeCreateParams {
  repo: string;
  name: string;
  clientMutationId: string;
  setupDecision: string;
  runHooks: boolean;
  clientMutationReplayOnly?: boolean;
}

export interface PromptOption {
  id: string;
  label: string;
  description?: string;
  preview?: string;
  intent?: string;
}

interface FreeTextInput {
  allowEmpty?: boolean;
  multiline?: boolean;
  initialValue?: string;
  placeholder?: string;
}

export interface AgentQuestion {
  id: string;
  question: string;
  header?: string;
  multiSelect: boolean;
  options: PromptOption[];
  freeTextQuestionId?: string;
  freeTextInput?: FreeTextInput;
  skippable?: boolean;
}

export interface QuestionAnswer {
  questionId: string;
  optionIds: string[];
  other?: string;
}

interface PromptSubject {
  kind: string;
  text?: string;
  filePath?: string;
  url?: string;
}

interface Resolution {
  state: string;
}

export interface PromptFields {
  toolName?: string;
  description?: string;
  decisionReason?: string;
  blockedPath?: string;
  personOnly?: boolean;
  subject?: PromptSubject;
  question?: string;
  questions?: AgentQuestion[];
  options?: PromptOption[];
  freeTextQuestionId?: string;
  freeTextInput?: FreeTextInput;
  resolution?: Resolution;
}

export interface PromptTarget {
  itemId: string;
  expectedRevision: number;
}

export interface PromptReceipt {
  itemId: string;
  revision: number;
  resolution: Resolution;
}

export interface PromptOptionResponse extends PromptTarget {
  optionId: string;
}

export interface QuestionResponse extends PromptTarget {
  answers: QuestionAnswer[];
}

export interface PromptParams extends PromptTarget {
  envelope: MutationEnvelope;
  optionId?: string;
  answers?: QuestionAnswer[];
}

export interface CurrentRequestsMarker {
  contract: string;
  sessionId: string;
  epoch: string;
  publisher: string;
  revision: number;
  owner: string;
  version: string;
}

export interface CurrentRequestsRead {
  sessionId: string;
  version: string;
  cursor: number;
}

export interface CurrentRequestsPiece {
  marker: CurrentRequestsMarker;
  json: string;
  nextCursor: number | null;
  restart?: boolean;
}

export interface CurrentRequests {
  marker: CurrentRequestsMarker;
  items: ChatItem[];
}

export interface TurnState {
  turnId: string;
  state: string;
  outcome?: string;
  startedAt?: number;
  requestedAt?: number;
  completedAt?: number;
  durationMs?: number;
}

export interface LatestTurn {
  itemId: string;
  turn: TurnState;
}

export interface ChatWorkState {
  working?: boolean;
  latestTurn?: LatestTurn | null;
  actionablePromptIds?: string[];
}

export interface ChatTurnScope {
  kind: string;
  turnItemId?: string;
}

export interface ChatSubmissionState {
  clientMessageId?: string;
  queuedMessageId?: string;
  dispatchState?: string;
  userItemId?: string;
  providerItemId?: string | null;
  handoverRecorded?: boolean;
  handedOverAt?: number;
  answeredInTurn?: SubmissionTurn;
  notAnswered?: string;
}

interface SubmissionTurn {
  turnItemId: string;
  via: string;
}

export interface CancelFields {
  turnId?: string;
}

export interface CancelParams extends CancelFields {
  envelope: MutationEnvelope;
}

export interface ContinueParams {
  sessionId: string;
  turnItemId: string;
}

export interface ContinueResult {
  outcome?: string;
}

export function agentTitle(agent: string): string {
  switch (agent) {
    case 'codex': return 'Codex';
    case 'claude': return 'Claude Code';
    case 'opencode': return 'OpenCode';
    case 'antigravity': return 'Antigravity';
    case 'dsh': return 'DeepSeek Harness';
    default: return agent;
  }
}

export function isPendingPrompt(item: ChatItem): boolean {
  return !!item.itemId && Number.isSafeInteger(item.revision) && item.revision > 0 &&
    (item.body?.kind === 'approval' || item.body?.kind === 'question') && item.body.resolution?.state === 'pending';
}

export function questionFields(body: PromptFields): AgentQuestion[] {
  return body.questions ?? [{
    id: body.freeTextQuestionId ?? 'q1', question: body.question ?? '', multiSelect: false,
    options: body.options ?? [], freeTextQuestionId: body.freeTextQuestionId, freeTextInput: body.freeTextInput
  }];
}

export function initialQuestionAnswers(body: PromptFields): QuestionAnswer[] {
  const answers: QuestionAnswer[] = [];
  for (const question of questionFields(body)) {
    const input = question.freeTextInput;
    if (question.options.length === 0 && question.freeTextQuestionId && input &&
      (input.initialValue !== undefined || input.allowEmpty)) {
      answers.push({ questionId: question.id, optionIds: [], other: input.initialValue ?? '' });
    }
  }
  return answers;
}

export function canAnswerQuestions(questions: AgentQuestion[], answers: QuestionAnswer[]): boolean {
  let answered = false;
  for (const question of questions) {
    const answer = answers.find(entry => entry.questionId === question.id);
    const choices = answer?.optionIds ?? [];
    const other = answer?.other;
    const hasText = other !== undefined && (question.freeTextInput?.allowEmpty || other.trim().length > 0);
    const count = choices.length + (hasText ? 1 : 0);
    if (choices.some(id => !question.options.some(option => option.id === id)) ||
      (hasText && (!question.freeTextQuestionId || utf8(other!).length > 64 * 1024)) ||
      (!question.multiSelect && count > 1) || (count === 0 && !question.skippable)) {
      return false;
    }
    answered = answered || count > 0;
  }
  return answered;
}

export function legacyQuestionAnswer(body: PromptFields, answers: QuestionAnswer[]): string {
  if (body.questions) {
    return 'question-group:' + JSON.stringify(answers.map((answer): QuestionAnswer => ({
      questionId: answer.questionId, optionIds: answer.optionIds, other: answer.other
    }))).replace(/%/g, '%25');
  }
  const answer = answers[0];
  const other = body.freeTextInput?.allowEmpty ? answer?.other : answer?.other?.trim();
  return answer?.optionIds[0] ?? (other === undefined ? '' :
    encodeURIComponent(answer.questionId) + ':' + encodeURIComponent(other));
}
