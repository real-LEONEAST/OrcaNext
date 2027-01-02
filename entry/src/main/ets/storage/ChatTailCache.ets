import { chatBlockType } from '../ui/models/ChatImageReads';
import { ReadingPosition, validPosition } from '../ui/models/ReadingAnchor';
import { utf8 } from '../protocol/Bytes';
import { AgentMail, agentMail, chatMessageText, inputSource, mailCategory, mailHarness, mailItems } from '../rpc/AgentMail';
import type { BotItemSummary } from '../rpc/BotItemMail';
import type { ChatContentFields, ChatItem, ChatItemBody, ChatTextBlock } from '../rpc/RuntimeRpc';
import { AutomationSnapshot, readAutomationMessage } from '../ui/models/AutomationMessage';

import { CACHE_AGE_MS, CHAT_DISK_SESSION_BYTES, CHAT_DISK_SESSION_LIMIT, CHAT_MEMORY_SESSION_LIMIT, CHAT_DISK_TOTAL_BYTES, CHAT_PERSISTED_ITEM_LIMIT, PREVIEW_GRACE_MS, WRITE_DELAY_MS } from './CachePolicy';

// The serialized array codec is only for legacy v1 import/export.
export const CHAT_CACHE_SESSIONS = 12;
export const CHAT_CACHE_BYTES = 1024 * 1024;
const TEXT_LIMIT = 12000;
const DEDUP_RENEW_MS = 3600000;

export interface ChatCacheLocation {
  worktreeId: string;
  tabId: string;
}

export interface CachedChatTail {
  position?: ReadingPosition;
  savedAt?: number;
  pairing?: string;
  hostId: string;
  sessionId: string;
  epoch: string;
  items: ChatItem[];
  location?: ChatCacheLocation;
  homeBotId?: string;
  hasOlder?: boolean;
}

export interface ChatArchive {
  identity(host: string): string;
  homeTarget(host: string, scope: string, bot: string): string | undefined;
  home(host: string, scope: string, bot: string): Promise<string>;
  peekTail(host: string, scope: string, session: string): Promise<CachedChatTail | undefined>;
  peekHomeMapping(host: string, scope: string, bot: string): Promise<string | undefined>;
  load(host: string, pairing: string, session: string, current: () => boolean): Promise<CachedChatTail | undefined>;
  save(page: CachedChatTail, current: () => boolean): Promise<boolean>;
  remove(host: string, pairing: string, session: string): Promise<void>;
  retryRemoval(host: string, pairing: string, session: string): Promise<void>;
  retryRemovals?(): Promise<void>;
  forget(host: string): Promise<void>;
  touch(host: string, pairing: string, session: string): void;
}

interface Hydration {
  host: string;
  promise?: Promise<CachedChatTail | undefined>;
}

interface CacheEntry {
  page: CachedChatTail;
  encoded: string;
  bytes: number;
}

interface PreviewItem {
  item: ChatItem;
  bytes: number;
}

interface RawToolFields extends ChatContentFields {
  exitCode?: number;
  error?: Object;
}

interface RawTurnFields {
  turnId?: string;
  state?: string;
  outcome?: string;
  startedAt?: number;
  requestedAt?: number;
  completedAt?: number;
  durationMs?: number;
  userItemId?: string;
}

const SAFE_PRESENTATIONS = ['provider-turn-start', 'pull-request-event', 'codex-browser-completion',
  'image-operation', 'generated-image'];
const SAFE_TOOL_KINDS = ['tool', 'tool-call', 'tool-result'];
const SAFE_TOOL_STATES = ['completed', 'failed', 'interrupted'];
const SAFE_TURN_STATES = ['completed', 'interrupted'];
const SAFE_TURN_OUTCOMES = ['success', 'rejected', 'send-rejected', 'failed', 'interrupted'];

function safePresentation(value?: string): string | undefined {
  return value && SAFE_PRESENTATIONS.includes(value) ? value : undefined;
}

function safeToolType(kind: string): string {
  const normalized = kind.toLowerCase().replace(/_/g, '-');
  return SAFE_TOOL_KINDS.includes(normalized) ? normalized : '';
}

function previewToolFields(fields: ChatContentFields): ChatContentFields {
  const raw = fields as RawToolFields;
  const result: ChatContentFields = {};
  const callId = previewId(fields.callId);
  if (callId) {
    result.callId = callId;
  }
  const rawName = [fields.name, fields.title, fields.filename].find(value => typeof value === 'string' && value);
  if (rawName) {
    const name = previewField(rawName, 80);
    if (name) {
      result.name = name;
    }
  }
  if (fields.state && SAFE_TOOL_STATES.includes(fields.state)) {
    result.state = fields.state;
  }
  if (fields.endedAs === 'completed' || fields.endedAs === 'interrupted') {
    result.endedAs = fields.endedAs;
  }
  const hasExitError = typeof raw.exitCode === 'number' && Number.isFinite(raw.exitCode) && raw.exitCode !== 0;
  if (fields.isError === true || hasExitError || !!raw.error) {
    result.isError = true;
  }
  const presentation = safePresentation(fields.presentation);
  if (presentation) {
    result.presentation = presentation;
  }
  return result;
}

function finitePositive(value?: number): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : undefined;
}

function finiteNonNegative(value?: number): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : undefined;
}

function previewTurnFields(source?: RawTurnFields, requireTurnId: boolean = false): RawTurnFields | undefined {
  if (!source || !source.state || !SAFE_TURN_STATES.includes(source.state)) {
    return undefined;
  }
  const startedAt = finitePositive(source.startedAt);
  const completedAt = finitePositive(source.completedAt);
  const durationMs = finiteNonNegative(source.durationMs);
  if (startedAt === undefined || (durationMs === undefined && (completedAt === undefined || completedAt < startedAt))) {
    return undefined;
  }
  const turnId = previewId(source.turnId);
  if (requireTurnId && !turnId) {
    return undefined;
  }
  const result: RawTurnFields = { state: source.state, startedAt };
  if (turnId) {
    result.turnId = turnId;
  }
  if (source.outcome && SAFE_TURN_OUTCOMES.includes(source.outcome)) {
    result.outcome = source.outcome;
  }
  const requestedAt = finitePositive(source.requestedAt);
  if (requestedAt !== undefined) {
    result.requestedAt = requestedAt;
  }
  if (completedAt !== undefined && completedAt >= startedAt) {
    result.completedAt = completedAt;
  }
  if (durationMs !== undefined) {
    result.durationMs = durationMs;
  }
  const userItemId = previewId(source.userItemId);
  if (userItemId) {
    result.userItemId = userItemId;
  }
  return result;
}

function previewTurnItem(item: ChatItem): ChatItem | undefined {
  const isTurn = item.body.kind === 'turn';
  const source: RawTurnFields | undefined = isTurn ? item.body as RawTurnFields : item.body.turnLifecycle;
  const timing = previewTurnFields(source, !isTurn);
  if (!timing) {
    return undefined;
  }
  const body: ChatItemBody = { kind: isTurn ? 'turn' : 'status' };
  if (isTurn) {
    body.turnId = timing.turnId;
    body.state = timing.state;
    body.outcome = timing.outcome;
    body.startedAt = timing.startedAt;
    body.requestedAt = timing.requestedAt;
    body.completedAt = timing.completedAt;
    body.durationMs = timing.durationMs;
    body.userItemId = timing.userItemId;
  } else if (timing.turnId && timing.state) {
    body.turnLifecycle = {
      turnId: timing.turnId,
      state: timing.state,
      outcome: timing.outcome,
      startedAt: timing.startedAt,
      requestedAt: timing.requestedAt,
      completedAt: timing.completedAt,
      durationMs: timing.durationMs,
      userItemId: timing.userItemId
    };
  }
  const harness = mailHarness(item.body.harness ?? (typeof item.body.agent === 'string' ? item.body.agent : undefined));
  if (harness && harness !== 'items') {
    body.harness = harness;
  }
  return {
    itemId: item.itemId, sequence: item.sequence, revision: item.revision, body,
    sequenceIndex: Number.isSafeInteger(item.sequenceIndex) ? item.sequenceIndex : undefined,
    observedAt: Number.isFinite(item.observedAt) ? item.observedAt : undefined,
    turnScope: validId(item.turnScope?.turnItemId ?? '') ? { kind: 'turn', turnItemId: item.turnScope?.turnItemId } : undefined
  };
}

function previewBlockVisible(role: string, presentation?: string): boolean {
  if (role === 'system') {
    return presentation === 'pull-request-event' || presentation === 'codex-browser-completion';
  }
  return presentation !== 'provider-turn-start';
}

function previewOrderedBlocks(item: ChatItem): ChatTextBlock[] {
  const role = item.body.role ?? '';
  const blocks: ChatTextBlock[] = [];
  const original = item.body.blocks;
  if (!Array.isArray(original)) {
    const fallbackPresentation = safePresentation(item.body.presentation);
    if (!previewBlockVisible(role, fallbackPresentation)) {
      return blocks;
    }
    const text = previewMessageText(item.body);
    if (text.trim()) {
      const entry: ChatTextBlock = { type: 'text', text };
      if (fallbackPresentation) {
        entry.presentation = fallbackPresentation;
      }
      blocks.push(entry);
    }
    return blocks;
  }
  let remaining = TEXT_LIMIT;
  for (const block of original) {
    if (!block || typeof block.type !== 'string') {
      continue;
    }
    const presentation = safePresentation(block.presentation);
    if (!previewBlockVisible(role, presentation)) {
      continue;
    }
    if (block.type === 'text') {
      if (typeof block.text !== 'string' || !block.text.trim() || remaining <= 0) {
        continue;
      }
      const safe = previewText(block.text);
      const clipped = safe.length > remaining ? safe.slice(0, remaining).replace(/[\uD800-\uDBFF]$/, '') + '…' : safe;
      remaining -= clipped.length;
      const entry: ChatTextBlock = { type: 'text', text: clipped };
      if (presentation) {
        entry.presentation = presentation;
      }
      blocks.push(entry);
    } else if (/^(?:attachment|file(?:[-_]ref)?|image(?:[-_]ref|Ref)?)$/.test(block.type)) {
      const type = chatBlockType(block.type, role, block.path || block.url || '');
      const label = [block.name, block.filename, block.alt].find(value => typeof value === 'string' && value);
      const entry: ChatTextBlock = { type, name: label ? previewText(label).slice(0, 180) : undefined };
      if (presentation) {
        entry.presentation = presentation;
      }
      blocks.push(entry);
    } else if (safeToolType(block.type)) {
      const fields = previewToolFields(block);
      const entry: ChatTextBlock = {
        type: block.type, callId: fields.callId, name: fields.name,
        state: fields.state, endedAs: fields.endedAs, isError: fields.isError,
        presentation: fields.presentation
      };
      blocks.push(entry);
    }
  }
  if (!blocks.length && typeof item.body.text === 'string' && item.body.text.trim()) {
    const fallbackPresentation = safePresentation(item.body.presentation);
    if (previewBlockVisible(role, fallbackPresentation)) {
      const text = previewMessageText(item.body);
      if (text.trim()) {
        const entry: ChatTextBlock = { type: 'text', text };
        if (fallbackPresentation) {
          entry.presentation = fallbackPresentation;
        }
        blocks.push(entry);
      }
    }
  }
  return blocks;
}

type SaveChatCache = (serialized: string) => Promise<void>;

function validId(value: string): boolean {
  return typeof value === 'string' && value.length > 0 && value.length <= 256;
}

function previewText(text: string): string {
  const safe = text
    .replace(/orca:\/\/pair\/?[?#][^\s<>"'\x60]+/gi, '[配对凭证已省略]')
    .replace(/-----BEGIN [A-Z0-9 ]*(?:PRIVATE KEY|CERTIFICATE)-----[\s\S]*?(?:-----END [A-Z0-9 ]*(?:PRIVATE KEY|CERTIFICATE)-----|$)/g,
      '[密钥或证书已省略]')
    .replace(/^\[Payload:[^\r\n]*\]/gmi, '[协作载荷已省略]')
    .replace(/\b(?:Bearer|Basic)[ \t]+[A-Za-z0-9._~+/=-]+/gi, '[凭证已省略]')
    .replace(/(\b(?:[\w-]*(?:token|secret|password|authorization)|api[-_ ]?key|private[-_ ]?key|pairing[-_ ]?(?:code|credential))\b["']?[ \t]*[:=][ \t]*)(?:\[凭证已省略\]|"[^"\r\n]*"|'[^'\r\n]*'|[^\s,;}\]\x60]+)/gi,
      '$1[凭证已省略]')
    .replace(/\b(?:sk-[\w-]{12,}|gh[pousr]_[\w]{16,}|github_pat_[\w]{16,}|xox[baprs]-[\w-]{12,}|AKIA[A-Z0-9]{16}|AIza[\w-]{30,})\b/g,
      '[凭证已省略]')
    .replace(/\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, '[凭证已省略]')
    .replace(/file:\/\/[^\s<>"'\x60)]+|\b[A-Za-z0-9+/_=-]{48,}\b/g,
      (match: string): string => /^file:\/\//i.test(match) ? match : '[长凭证已省略]');
  return safe.length > TEXT_LIMIT ? safe.slice(0, TEXT_LIMIT).replace(/[\uD800-\uDBFF]$/, '') + '…' : safe;
}

function previewId(value?: string): string | undefined {
  return value && validId(value) && /^[\w.:-]+$/.test(value) && previewText(value) === value ? value : undefined;
}

function previewField(value: string | undefined, limit: number): string {
  if (typeof value !== 'string') {
    return '';
  }
  const safe = previewText(value);
  return safe.length > limit ? safe.slice(0, limit).replace(/[\uD800-\uDBFF]$/, '') + '…' : safe;
}

function previewSummaries(mail: AgentMail): BotItemSummary[] {
  const items: BotItemSummary[] = [];
  const summaries = mailItems(mail);
  // Share the text budget across the batch so one long set of prompts cannot evict the session.
  const budget = Math.floor(TEXT_LIMIT / Math.max(1, summaries.length));
  for (const item of summaries) {
    if (!item) {
      continue;
    }
    const uid = previewId(item.uid);
    const number = Number.isSafeInteger(item.number) ? item.number : undefined;
    const title = previewField(item.title, 200);
    if (!uid && number === undefined && !title) {
      continue;
    }
    // Keep the display projection only. Raw note entries may carry images and other private payloads.
    items.push({ uid, number, title, ownerBotId: previewId(item.ownerBotId), questionId: previewId(item.questionId),
      itemEventId: previewId(item.itemEventId), status: previewField(item.status, 40) || undefined,
      event: previewField(item.event, 40) || undefined, action: previewField(item.action, 160),
      answered: item.answered === true, questionText: previewField(item.questionText, Math.min(2000, budget)) || undefined,
      detail: previewField(item.detail, Math.min(4000, budget)) || undefined });
  }
  return items;
}

function previewAutomation(item: ChatItem): AutomationSnapshot | undefined {
  const message = readAutomationMessage(item);
  if (!message) {
    return undefined;
  }
  const runId = previewId(message.runId);
  const id = previewId(message.automationId);
  const name = previewField(message.name, 200);
  if (!runId || !id || !name) {
    return undefined;
  }
  // A header is sufficient offline. Never re-use a redacted prefix as the original instructions.
  return { runId, automation: { id, name }, trigger: 'scheduled', instructionsLength: message.instructionsLength };
}

function previewMessageText(body: ChatItemBody): string {
  const text = chatMessageText(body);
  if (body.origin !== 'automation-run' || body.automationRun === undefined) {
    // Includes older hosts and already-sanitized text-only previews.
    return previewText(text);
  }
  const length = (body.automationRun as AutomationSnapshot | null)?.instructionsLength;
  // Unsupported runs may have event context appended. With no boundary, keep only attachment labels.
  return typeof length === 'number' && Number.isSafeInteger(length) && length >= 0 ?
    previewText(text.slice(0, length)) : '';
}

function previewItem(item: ChatItem): ChatItem | undefined {
  if (!item?.body || !validId(item.itemId) || !Number.isSafeInteger(item.sequence) ||
    !Number.isSafeInteger(item.revision)) {
    return undefined;
  }
  if (item.body.kind === 'turn' || (item.body.kind === 'status' && item.body.turnLifecycle)) {
    return previewTurnItem(item);
  }
  const standaloneTool = safeToolType(item.body.kind);
  if (standaloneTool) {
    const fields = previewToolFields(item.body);
    const body: ChatItemBody = {
      kind: standaloneTool, callId: fields.callId, name: fields.name,
      state: fields.state, endedAs: fields.endedAs, isError: fields.isError,
      presentation: fields.presentation
    };
    return {
      itemId: item.itemId, sequence: item.sequence, revision: item.revision, body,
      sequenceIndex: Number.isSafeInteger(item.sequenceIndex) ? item.sequenceIndex : undefined,
      observedAt: Number.isFinite(item.observedAt) ? item.observedAt : undefined,
      turnScope: validId(item.turnScope?.turnItemId ?? '') ? { kind: 'turn', turnItemId: item.turnScope?.turnItemId } : undefined
    };
  }
  const automatic = item.body.origin === 'automation-run';
  const automationRun = automatic ? previewAutomation(item) : undefined;
  const mail = automatic ? undefined : agentMail(item);
  let previewMail: AgentMail | undefined;
  if (mail && typeof mail.sender === 'string' && typeof mail.subject === 'string' && typeof mail.detail === 'string') {
    previewMail = {
      sender: previewText(mail.sender), subject: previewText(mail.subject), detail: previewText(mail.detail),
      category: mailCategory(item),
      byBot: mail.byBot === true ? true : undefined,
      time: Number.isFinite(mail.time) ? mail.time : undefined, icon: mailHarness(mail.icon),
      itemEventId: /^e\d+$/.test(mail.itemEventId ?? '') ? mail.itemEventId : undefined, answered: mail.answered === true
    };
    const items = previewSummaries(mail);
    if (items.length) {
      previewMail.items = items;
    }
  }
  if (!previewMail && (item.body.kind !== 'message' || !['user', 'assistant', 'system'].includes(item.body.role ?? ''))) {
    return undefined;
  }
  const note = item.body.kind === 'bot-item-note';
  let blocks: ChatTextBlock[] = [];
  if (note) {
    blocks = [];
  } else if (automatic) {
    const text = automationRun ? '' : previewMessageText(item.body);
    if (text.trim()) {
      blocks.push({ type: 'text', text });
    }
    const original = item.body.blocks;
    for (const block of Array.isArray(original) ? original : []) {
      if (block && /^(?:attachment|file(?:[-_]ref)?|image(?:[-_]ref)?)$/.test(block.type)) {
        const label = [block.name, block.filename, block.alt].find(value => typeof value === 'string' && value);
        blocks.push({ type: block.type, name: label ? previewText(label).slice(0, 180) : undefined });
      }
    }
  } else {
    blocks = previewOrderedBlocks(item);
  }
  if (!previewMail && !automationRun && !blocks.length) {
    return undefined;
  }
  // Copy display fields only. Tool payloads, attachment data and RPC authorization stay out of storage.
  const origin = item.body.origin ?? '';
  const body: ChatItemBody = { kind: item.body.kind, role: item.body.role, blocks,
    origin: ['card-answer', 'bot-created', 'automation-run'].includes(origin) ? origin : undefined };
  const bodyPresentation = safePresentation(item.body.presentation);
  if (bodyPresentation) {
    body.presentation = bodyPresentation;
  }
  if (item.body.state && SAFE_TOOL_STATES.includes(item.body.state)) {
    body.state = item.body.state;
  }
  const bodyHarness = mailHarness(item.body.harness);
  if (bodyHarness && bodyHarness !== 'items') {
    body.harness = bodyHarness;
  }
  if (automationRun) {
    body.automationRun = automationRun;
  }
  if (item.body.typedBy !== undefined) {
    body.typedBy = item.body.typedBy?.by === 'agent' ? { by: 'agent' } : { kind: 'user' };
  }
  return {
    itemId: item.itemId, sequence: item.sequence, revision: item.revision, body, previewMail,
    previewSource: previewMail || automatic ? undefined : inputSource(item) || undefined,
    sequenceIndex: Number.isSafeInteger(item.sequenceIndex) ? item.sequenceIndex : undefined,
    observedAt: Number.isFinite(item.observedAt) ? item.observedAt : undefined,
    turnScope: validId(item.turnScope?.turnItemId ?? '') ? { kind: 'turn', turnItemId: item.turnScope?.turnItemId } : undefined
  };
}

export class ChatTailCache {
  private readonly leases = new Map<string, number>();
  private revision = 0;

  lease(host: string, session: string): () => boolean {
    const key = this.key(host, session);
    const revision = this.leases.get(key) ?? ++this.revision;
    this.leases.set(key, revision);
    return () => this.enabled && this.leases.get(key) === revision;
  }
  private readonly loading = new Map<string, Hydration>();
  private readonly knownHosts = new Set<string>();
  private readonly dirty = new Map<string, CachedChatTail>();
  private readonly dirtyBytes = new Map<string, number>();
  private readonly failed = new Set<CachedChatTail>();
  private dirtyTotalBytes = 0;
  private drainingRetries = false;
  private readonly writing = new Set<CachedChatTail>();
  private readonly archive?: ChatArchive;

  readonly previewGraceMs = PREVIEW_GRACE_MS;

  // Unlike hydration, a peek never adopts a page or registers a known host.
  // Only the archive can verify the v2 origin and the on-disk deletion marker.
  private peekRevision = 0;

  async peekChatTail(host: string, pairing: string, session: string): Promise<CachedChatTail | undefined> {
    const disk = this.archive;
    if (!this.enabled || !disk || !pairing || !validId(session) || disk.identity(host) !== pairing) return undefined;
    const revision = this.peekRevision;
    const key = this.key(host, session);
    if (this.dirty.has(key)) return undefined;
    const page = await disk.peekTail(host, pairing, session);
    if (!page || !this.enabled || revision !== this.peekRevision || disk.identity(host) !== pairing ||
      page.hostId !== host || page.pairing !== pairing || page.sessionId !== session || !this.current(page)) return undefined;
    return page;
  }

  async peekHomeMapping(host: string, pairing: string, bot: string): Promise<string | undefined> {
    const disk = this.archive;
    if (!this.enabled || !disk || !pairing || !validId(bot) || disk.identity(host) !== pairing) return undefined;
    const revision = this.peekRevision;
    const session = await disk.peekHomeMapping(host, pairing, bot);
    return this.enabled && revision === this.peekRevision && disk.identity(host) === pairing &&
      session && validId(session) ? session : undefined;
  }

  hydrateHome(host: string, pairing: string, bot: string): Promise<CachedChatTail | undefined> | undefined {
    const disk = this.archive;
    if (!this.enabled || !disk || !pairing || !validId(bot) || disk.identity(host) !== pairing) return undefined;
    return disk.home(host, pairing, bot).then(async (session: string): Promise<CachedChatTail | undefined> => {
      if (!validId(session) || !this.enabled || disk.identity(host) !== pairing) return undefined;
      const page = await this.hydrate(host, pairing, session);
      if (!page || page.homeBotId !== bot || page.pairing !== pairing || page.sessionId !== session) return undefined;
      return this.localPreview(host, pairing, session, '', '', bot);
    });
  }

  hydrate(host: string, pairing: string, session: string): Promise<CachedChatTail | undefined> {
    const disk = this.archive;
    if (!this.enabled || !pairing || !validId(session) || (disk && disk.identity(host) !== pairing)) {
      return Promise.resolve(undefined);
    }
    const key = this.key(host, session);
    const hit = this.localPreview(host, pairing, session) ?? this.dirty.get(key);
    if (hit?.pairing === pairing && this.current(hit)) {
      if (!this.entries.has(key)) this.restore([hit]);
      this.read(host, session);
      return Promise.resolve(hit);
    }
    if (!disk) return Promise.resolve(undefined);
    const inflight = this.loading.get(key);
    if (inflight?.promise) return inflight.promise;
    this.knownHosts.add(host);
    const job: Hydration = { host };
    this.loading.set(key, job);
    const current = (): boolean => this.enabled && this.loading.get(key) === job && disk.identity(host) === pairing;
    job.promise = disk.load(host, pairing, session, current).then(page => {
      if (!current() || !page || page.hostId !== host || page.sessionId !== session || page.pairing !== pairing ||
        !this.current(page)) return undefined;
      this.restore([page]);
      return this.localPreview(host, pairing, session);
    }).catch(() => undefined).finally(() => {
      if (this.loading.get(key) === job) this.loading.delete(key);
    });
    return job.promise;
  }

  private deleteDirty(key: string): void {
    const prior = this.dirty.get(key);
    if (prior) {
      this.failed.delete(prior);
      this.dirty.delete(key);
    }
    const bytes = this.dirtyBytes.get(key);
    if (bytes !== undefined) {
      this.dirtyTotalBytes -= bytes;
      this.dirtyBytes.delete(key);
    }
  }

  private touchDirty(key: string): void {
    const page = this.dirty.get(key);
    if (!page) return;
    this.dirty.delete(key);
    this.dirty.set(key, page);
  }

  private trimDirty(keep: string): void {
    if (this.dirty.size <= CHAT_DISK_SESSION_LIMIT && this.dirtyTotalBytes <= CHAT_DISK_TOTAL_BYTES) return;
    for (const candidate of Array.from(this.dirty.keys())) {
      if (this.dirty.size <= CHAT_DISK_SESSION_LIMIT && this.dirtyTotalBytes <= CHAT_DISK_TOTAL_BYTES) break;
      if (candidate === keep || candidate === this.pinned) continue;
      this.deleteDirty(candidate);
    }
  }

  private markDirty(key: string): void {
    const entry = this.entries.get(key);
    if (!this.archive || !entry) return;
    const page = entry.page;
    const snapshot: CachedChatTail = { hostId: page.hostId, pairing: page.pairing, sessionId: page.sessionId,
      epoch: page.epoch, location: page.location, homeBotId: page.homeBotId, items: page.items,
      savedAt: page.savedAt, position: page.position };
    this.deleteDirty(key);
    this.dirty.set(key, snapshot);
    this.dirtyBytes.set(key, entry.bytes);
    this.dirtyTotalBytes += entry.bytes;
    this.trimDirty(key);
  }

  private invokeSave(disk: ChatArchive, page: CachedChatTail, current: () => boolean): Promise<boolean> {
    try {
      return Promise.resolve(disk.save(page, current));
    } catch (error) {
      return Promise.reject(error as Error);
    }
  }

  private saveOne(disk: ChatArchive, key: string, page: CachedChatTail): Promise<boolean> {
    this.writing.add(page);
    const current = (): boolean => this.enabled && this.dirty.get(key) === page &&
      disk.identity(page.hostId) === page.pairing;
    return this.invokeSave(disk, page, current).then((committed: boolean) => {
      this.writing.delete(page);
      if (committed || !current()) {
        if (this.dirty.get(key) === page) this.deleteDirty(key);
        return true;
      }
      this.failed.add(page);
      return false;
    }, (error: Error) => {
      this.writing.delete(page);
      if (!current()) {
        if (this.dirty.get(key) === page) this.deleteDirty(key);
        return true;
      }
      this.failed.add(page);
      throw error;
    });
  }

  private persist(): Promise<void> {
    const disk = this.archive!;
    const work: Promise<void>[] = [];
    if (disk.retryRemovals) work.push(disk.retryRemovals());
    const fresh: Array<[string, CachedChatTail]> = [];
    const retries: Array<[string, CachedChatTail]> = [];
    this.dirty.forEach((page, key) => {
      if (this.writing.has(page)) return;
      if (this.failed.has(page)) retries.push([key, page]);
      else fresh.push([key, page]);
    });
    const freshJobs = fresh.map(pair => this.saveOne(disk, pair[0], pair[1]));
    if (freshJobs.length) {
      work.push(Promise.all(freshJobs).then(() => {}));
    }
    if (retries.length && !this.drainingRetries) {
      this.drainingRetries = true;
      const drain = async (): Promise<void> => {
        try {
          if (freshJobs.length) {
            const results = await Promise.allSettled(freshJobs);
            if (results.some(r => r.status === 'rejected' || !r.value)) return;
          }
          for (const pair of retries) {
            if (this.dirty.get(pair[0]) !== pair[1] || this.writing.has(pair[1])) continue;
            const ok = await this.saveOne(disk, pair[0], pair[1]);
            if (!ok) break;
          }
        } finally {
          this.drainingRetries = false;
        }
      };
      work.push(drain());
    }
    const prior = this.pending;
    const batch = Promise.all([prior, ...work]).then(() => {});
    this.pending = Promise.allSettled([prior, ...work, ...freshJobs]).then(() => {});
    return batch;
  }

  private pinned = '';
  private enabled = true;

  pin(host: string, session: string): void {
    this.pinned = this.key(host, session);
    this.read(host, session);
  }

  unpin(host: string, session: string): void {
    if (this.pinned === this.key(host, session)) this.pinned = '';
  }

  trim(limit: number = 1): void {
    for (const key of Array.from(this.entries.keys())) {
      if (this.entries.size <= limit) break;
      if (key !== this.pinned) this.delete(key);
    }
  }
  private readonly entries = new Map<string, CacheEntry>();
  private readonly previews = new WeakMap<ChatItem, PreviewItem>();
  private readonly save?: SaveChatCache;
  private bytes = 2;
  private timer = -1;
  private pending: Promise<void> = Promise.resolve();

  constructor(serialized: string = '', save?: SaveChatCache, archive?: ChatArchive) {
    this.archive = archive;
    this.save = save;
    if (!serialized || utf8(serialized).length > CHAT_CACHE_BYTES) {
      return;
    }
    try {
      const entries = JSON.parse(serialized) as CachedChatTail[];
      if (Array.isArray(entries)) {
        this.restore(entries);
      }
    } catch {
      this.entries.clear();
      this.bytes = 2;
    }
  }

  restore(entries: CachedChatTail[]): void {
    if (!this.enabled) return;
    entries.forEach(page => {
      if (page && Array.isArray(page.items)) {
        this.store(page.hostId, page.sessionId, page.epoch, page.items, page.location, page.homeBotId,
          page.pairing, page.savedAt, page.position, page.hasOlder);
      }
    });
  }

  setEnabled(enabled: boolean): void {
    this.enabled = enabled;
    if (!enabled) this.keepHosts([]);
  }

  private current(page: CachedChatTail): boolean {
    const age = Date.now() - (page.savedAt ?? 0);
    return age >= 0 && age < CACHE_AGE_MS;
  }

  pages(): CachedChatTail[] {
    return Array.from(this.entries.values()).map(entry => entry.page).filter(page => this.current(page));
  }

  // Pure lookup. Legacy entries without a pairing fingerprint cannot bootstrap a preview.
  localPreview(hostId: string, pairing: string, sessionId: string, worktreeId: string = '',
    tabId: string = '', homeBotId: string = ''): CachedChatTail | undefined {
    if (!pairing || (!sessionId && !worktreeId && !homeBotId) ||
      (this.archive && this.archive.identity(hostId) !== pairing)) return undefined;
    const mapped = homeBotId ? this.archive?.homeTarget(hostId, pairing, homeBotId) : undefined;
    if (homeBotId && this.archive && !mapped) return undefined;
    return this.pages().reverse().find(page =>
      (mapped === undefined || mapped === page.sessionId) &&
      page.hostId === hostId && pairing === page.pairing && (!sessionId || sessionId === page.sessionId) &&
      (!worktreeId || page.location?.worktreeId === worktreeId) && (!tabId || page.location?.tabId === tabId) &&
      (!homeBotId || page.homeBotId === homeBotId));
  }

  read(hostId: string, sessionId: string): CachedChatTail | undefined {
    const key = this.key(hostId, sessionId);
    const entry = this.entries.get(key);
    if (entry && !this.current(entry.page)) return undefined;
    if (entry?.page.pairing) this.archive?.touch(hostId, entry.page.pairing, sessionId);
    if (this.dirty.has(key)) this.touchDirty(key);
    if (entry && key !== this.newestKey()) {
      this.entries.delete(key);
      this.entries.set(key, entry);
      this.scheduleSave();
    }
    return entry?.page;
  }

  workspaceChat(hostId: string, worktreeId: string, tabId: string, sessionId: string): CachedChatTail | undefined {
    return this.pages().reverse().find(page =>
      page.hostId === hostId && page.location?.worktreeId === worktreeId &&
      (!tabId || page.location.tabId === tabId) && (!sessionId || page.sessionId === sessionId));
  }

  botHome(hostId: string, botId: string): CachedChatTail | undefined {
    return this.pages().reverse().find(page =>
      page.hostId === hostId && page.homeBotId === botId);
  }

  write(hostId: string, sessionId: string, epoch: string, items: ChatItem[], location?: ChatCacheLocation,
    homeBotId?: string, pairing?: string, hasOlder?: boolean): void {
    if (!this.enabled) return;
    if (this.archive && (!pairing || this.archive.identity(hostId) !== pairing)) return;
    this.peekRevision++;
    const key = this.key(hostId, sessionId);
    this.knownHosts.add(hostId);
    this.loading.delete(key);
    let changed = false;
    if (homeBotId && validId(homeBotId) && validId(sessionId) && validId(epoch)) {
      this.entries.forEach(entry => {
        const page = entry.page;
        if (page.hostId === hostId && page.sessionId !== sessionId && page.homeBotId === homeBotId) {
          entry.page = { hostId: page.hostId, sessionId: page.sessionId, pairing: page.pairing,
            location: page.location, epoch: page.epoch, position: page.position, savedAt: page.savedAt, items: page.items,
            hasOlder: page.hasOlder };
          entry.encoded = JSON.stringify(entry.page);
          this.bytes -= entry.bytes;
          entry.bytes = utf8(entry.encoded).length + 1;
          this.bytes += entry.bytes;
          this.markDirty(this.key(page.hostId, page.sessionId));
          changed = true;
        }
      });
    }
    if (this.store(hostId, sessionId, epoch, items, location, homeBotId, pairing, Date.now(), undefined, hasOlder)) {
      if (!this.entries.has(key)) this.clearPage(hostId, sessionId);
      else this.markDirty(key);
      changed = true;
    }
    if (changed) {
      this.scheduleSave();
    }
  }

  savePosition(host: string, pairing: string, session: string, position: ReadingPosition): void {
    const key = this.key(host, session);
    const entry = this.entries.get(key);
    if (!entry || !this.enabled || entry.page.pairing !== pairing || !this.current(entry.page)) return;
    const point = validPosition(position, entry.page.epoch);
    if (!point || JSON.stringify(point) === JSON.stringify(entry.page.position)) return;
    const page = entry.page;
    page.position = point;
    this.bytes -= entry.bytes;
    entry.encoded = JSON.stringify(page);
    while (utf8(entry.encoded).length + 128 > CHAT_DISK_SESSION_BYTES && page.items.length > 1) {
      page.items = page.items.slice(1);
      entry.encoded = JSON.stringify(page);
    }
    entry.bytes = utf8(entry.encoded).length + 1;
    this.bytes += entry.bytes;
    this.peekRevision++;
    this.markDirty(key);
    this.scheduleSave();
  }

  retryRemoval(host: string, pairing: string, session: string): Promise<void> {
    return this.archive?.retryRemoval(host, pairing, session) ?? Promise.resolve();
  }

  remove(hostId: string, sessionId: string): Promise<boolean> {
    const key = this.key(hostId, sessionId);
    this.leases.delete(key);
    return this.clearPage(hostId, sessionId);
  }

  // An empty authoritative window removes stale previews but the open conversation remains live.
  private clearPage(hostId: string, sessionId: string): Promise<boolean> {
    this.peekRevision++;
    const key = this.key(hostId, sessionId);
    this.loading.delete(key);
    this.deleteDirty(key);
    const identity = this.archive?.identity(hostId);
    const removal = this.archive && identity ? this.archive.remove(hostId, identity, sessionId) : Promise.resolve();
    this.track(removal);
    if (this.delete(key)) {
      this.scheduleSave();
    }
    return removal.then(() => true, () => false);
  }

  private track(job: Promise<void>): void {
    this.pending = Promise.all([this.pending, job]).then(() => {}).catch(() => {});
  }

  forget(host: string): void {
    this.peekRevision++;
    this.knownHosts.delete(host);
    this.leases.forEach((_revision, key) => {
      if ((JSON.parse(key) as string[])[0] === host) this.leases.delete(key);
    });
    this.loading.forEach((job, key) => { if (job.host === host) this.loading.delete(key); });
    this.dirty.forEach((page, key) => { if (page.hostId === host) this.deleteDirty(key); });
    this.entries.forEach((entry, key) => { if (entry.page.hostId === host) this.delete(key); });
    if (this.archive) this.track(this.archive.forget(host));
  }

  keepHosts(hostIds: string[]): void {
    this.peekRevision++;
    if (!hostIds.length) this.leases.clear();
    if (this.archive) {
      this.knownHosts.forEach(host => { if (!hostIds.includes(host)) this.forget(host); });
      hostIds.forEach(host => this.knownHosts.add(host));
      return;
    }
    let changed = false;
    this.entries.forEach((entry, key) => {
      if (!hostIds.includes(entry.page.hostId)) {
        changed = this.delete(key) || changed;
      }
    });
    if (changed) {
      this.scheduleSave();
    }
  }

  flush(): Promise<void> {
    clearTimeout(this.timer);
    this.timer = -1;
    if (this.archive) return this.persist();
    const serialized = '[' + Array.from(this.entries.values()).map(entry => entry.encoded).join(',') + ']';
    const write = this.pending.then(() => this.save?.(serialized));
    this.pending = write.catch(() => {});
    return write;
  }

  private store(hostId: string, sessionId: string, epoch: string, items: ChatItem[],
    location?: ChatCacheLocation, homeBotId?: string, pairing?: string, savedAt: number = Date.now(),
    position?: ReadingPosition, hasOlder?: boolean): boolean {
    if (!validId(hostId) || !validId(sessionId) || !validId(epoch)) {
      return false;
    }
    const key = this.key(hostId, sessionId);
    const existing = this.entries.get(key);
    const fingerprint = typeof pairing === 'string' && /^[0-9a-f]{64}$/.test(pairing) ? pairing : undefined;
    const prior = existing?.page.pairing === fingerprint && existing?.page.epoch === epoch ? existing : undefined;
    const scope: ChatCacheLocation | undefined = location && validId(location.worktreeId) && validId(location.tabId) ?
      { worktreeId: location.worktreeId, tabId: location.tabId } : prior?.page.location;
    const resolvedHasOlder = typeof hasOlder === 'boolean' ? hasOlder : prior?.page.hasOlder;
    const page: CachedChatTail = { hostId, sessionId, epoch, items: [], location: scope, pairing: fingerprint, savedAt,
      position: validPosition(position ?? prior?.page.position, epoch),
      homeBotId: validId(homeBotId ?? '') ? homeBotId : prior?.page.homeBotId,
      hasOlder: resolvedHasOlder };
    if (!Number.isSafeInteger(savedAt) || !this.current(page)) return false;
    let remaining = CHAT_DISK_SESSION_BYTES - 128 - utf8(JSON.stringify(page)).length;
    for (let i = items.length - 1; i >= 0 && page.items.length < CHAT_PERSISTED_ITEM_LIMIT; i--) {
      const candidate = this.preview(items[i]);
      if (candidate) {
        if (candidate.bytes > remaining) {
          if (page.items.length) break;
          continue;
        }
        remaining -= candidate.bytes;
        page.items.push(candidate.item);
      }
    }
    if (!page.items.length) {
      return this.delete(key) || !!this.archive;
    }
    page.items.reverse();
    if (prior && this.current(prior.page) && this.sameScope(page, prior.page)) {
      const elapsed = savedAt - (prior.page.savedAt ?? 0);
      const stablePage: CachedChatTail = {
        hostId: page.hostId, sessionId: page.sessionId, epoch: page.epoch, items: page.items,
        location: page.location, pairing: page.pairing, savedAt: prior.page.savedAt, position: page.position,
        homeBotId: page.homeBotId, hasOlder: page.hasOlder
      };
      const stable = JSON.stringify(stablePage);
      if (elapsed >= 0 && elapsed < DEDUP_RENEW_MS && prior.encoded === stable) {
        return false;
      }
    }
    const encoded = JSON.stringify(page);
    if (prior?.encoded === encoded && key === this.newestKey()) {
      return false;
    }
    this.delete(key);
    const bytes = utf8(encoded).length + 1;
    this.entries.set(key, { page, encoded, bytes });
    this.bytes += bytes;
    const countLimit = this.archive ? CHAT_MEMORY_SESSION_LIMIT : CHAT_CACHE_SESSIONS;
    const byteLimit = this.archive ? CHAT_DISK_TOTAL_BYTES : CHAT_CACHE_BYTES;
    while (this.entries.size > countLimit || this.bytes > byteLimit) {
      const oldest = Array.from(this.entries.keys()).find(candidate => candidate !== this.pinned);
      if (!oldest) break;
      this.delete(oldest);
    }
    return true;
  }

  private sameScope(page: CachedChatTail, prior: CachedChatTail): boolean {
    return page.location?.worktreeId === prior.location?.worktreeId &&
      page.location?.tabId === prior.location?.tabId && page.homeBotId === prior.homeBotId;
  }

  private key(hostId: string, sessionId: string): string {
    return JSON.stringify([hostId, sessionId]);
  }

  private preview(item: ChatItem): PreviewItem | undefined {
    const existing = this.previews.get(item);
    if (existing) {
      return existing;
    }
    const preview = previewItem(item);
    if (!preview) {
      return undefined;
    }
    const result: PreviewItem = { item: preview, bytes: utf8(JSON.stringify(preview)).length + 1 };
    this.previews.set(item, result);
    return result;
  }

  private newestKey(): string | undefined {
    const keys = Array.from(this.entries.keys());
    return keys[keys.length - 1];
  }

  private delete(key: string): boolean {
    const entry = this.entries.get(key);
    if (!entry) {
      return false;
    }
    this.bytes -= entry.bytes;
    return this.entries.delete(key);
  }

  private scheduleSave(): void {
    if ((this.archive || this.save) && this.timer === -1) {
      this.timer = setTimeout(() => this.flush().catch(() => {}), WRITE_DELAY_MS);
    }
  }
}
