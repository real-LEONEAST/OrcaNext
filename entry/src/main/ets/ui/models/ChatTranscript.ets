import type { ChatContentFields, ChatItem, ChatItemBody } from '../../rpc/RuntimeRpc';
import { AgentMail, inputSource, mailItems, silentBotReply, transcriptMail } from '../../rpc/AgentMail';
import { BotItemSummary, pendingItemQuestion } from '../../rpc/BotItemMail';
import { workspacePath } from '../../rpc/WorkspaceRpc';
import { BotTurnEffect, projectBotTurnEffects, replyContent } from './BotTurnEffects';
import { AutomationMessage, hasPrompt, readAutomationMessage } from './AutomationMessage';
import type { ChatSection } from './ChatMarkdown';
import { parseDiffLines } from './ChatMarkdown';
import { t } from './Localizer';
import { transcriptGap } from './UiPolish';

export interface TurnFileChange {
  path: string;
  fileName: string;
  dirPath: string;
  additions: number;
  deletions: number;
  patch: string;
  truncated?: boolean;
}

const MAX_TURN_FILE_PATCH_CHARS = 32000;

export interface TranscriptItem {
  item: ChatItem;
  sections: ChatSection[];
  pageStart?: boolean;
  preview?: boolean;
}

export interface ActivityEntry {
  key: string;
  sections: ChatSection[];
}

export interface TranscriptMessage {
  key: string;
  itemId?: string;
  rewindItemId?: string;
  inputSource?: string;
  role: string;
  sections: ChatSection[];
  gap: number;
  activities?: ActivityEntry[];
  activityTitle?: string;
  activitySummary?: string;
  activityCount?: number;
  toolCount?: number;
  fileCount?: number;
  defaultExpanded?: boolean;
  reviewPatch?: boolean;
  copyText?: string;
  automation?: AutomationMessage;
  elapsed?: TimedTurn;
  failedCount?: number;
  runningCount?: number;
  mail?: AgentMail;
  turnEffects?: BotTurnEffect[];
  changedFiles?: TurnFileChange[];
}

// Each ChatPane owns its list. Bind the session when mounting the stateful row in ChatMessage.
export function automationRowKey(conversation: string, itemId: string, runId: string): string {
  return JSON.stringify([conversation, 'automation-run', itemId, runId]);
}

export interface MailProjection {
  mail: Map<string, AgentMail>;
  folded: Map<string, ActivityEntry[]>;
  hidden: Set<string>;
  automations: Map<string, AutomationMessage>;
}

interface TurnRecord {
  turnId?: string;
  requestedAt?: number;
  startedAt?: number;
  completedAt?: number;
  durationMs?: number;
  state?: string;
  outcome?: string;
  userItemId?: string;
}

interface QuietTurn {
  opener: string;
  activities: TranscriptItem[];
  silent: boolean;
  keep: boolean;
  hasPatch: boolean;
  automation?: string;
  unsafe?: boolean;
}

interface ShellInput {
  command?: string;
  CommandLine?: string;
}

export function activityHeader(entry: ActivityEntry): ChatSection {
  const first = entry.sections[0];
  const result = first.toolType === 'tool-call' ?
    entry.sections.find(section => section.toolType === 'tool-result') : undefined;
  if (!result && (first.kind !== 'tool' || first.toolStatus)) {
    return first;
  }
  const name = first.toolName || result?.toolName;
  const status = first.toolStatus === '出错' || first.toolStatus === '已中断' ? first.toolStatus : result?.toolStatus;
  return { kind: first.kind, title: first.title, toolName: name, toolType: result?.toolType ?? first.toolType, toolStatus: status,
    summary: [name, status || t('chat_compact_tool_result', '工具结果')].filter(value => value).join(' · '),
    detail: first.detail };
}

function sameSection(left: ChatSection, right: ChatSection): boolean {
  if (left === right) {
    return true;
  }
  const lm = left.media;
  const rm = right.media;
  const sameMedia = lm === rm || (!!lm && !!rm && lm.kind === rm.kind && lm.source === rm.source &&
    lm.title === rm.title && lm.allowOutsideWorktree === rm.allowOutsideWorktree);
  return left.kind === right.kind && left.title === right.title && left.summary === right.summary &&
    left.detail === right.detail && left.toolName === right.toolName && left.toolType === right.toolType &&
    left.toolStatus === right.toolStatus && left.callId === right.callId && left.toolDiff === right.toolDiff &&
    sameMedia;
}

function sameSections(left: ChatSection[], right: ChatSection[]): boolean {
  return left.length === right.length && left.every((section, index) => sameSection(section, right[index]));
}

function sameMail(left?: AgentMail, right?: AgentMail): boolean {
  if (left === right) {
    return true;
  }
  if (!left || !right || left.icon !== right.icon || left.sender !== right.sender || left.subject !== right.subject ||
    left.title !== right.title || left.summary !== right.summary || left.action !== right.action || left.byBot !== right.byBot ||
    left.detail !== right.detail || left.time !== right.time || left.itemEventId !== right.itemEventId ||
    left.answered !== right.answered) {
    return false;
  }
  // Include every item's routing and event fields, even when a replacement question has identical text.
  return JSON.stringify(mailItems(left)) === JSON.stringify(mailItems(right));
}

function sameAutomation(left?: AutomationMessage, right?: AutomationMessage): boolean {
  return left === right || (!!left && !!right && left.runId === right.runId &&
    left.automationId === right.automationId && left.name === right.name && left.observedAt === right.observedAt &&
    left.instructionsLength === right.instructionsLength && left.instructions === right.instructions &&
    left.text === right.text);
}

function sameTurnFileChanges(left?: TurnFileChange[], right?: TurnFileChange[]): boolean {
  if (left === right) {
    return true;
  }
  if (!left || !right || left.length !== right.length) {
    return false;
  }
  for (let i = 0; i < left.length; i++) {
    const a = left[i];
    const b = right[i];
    if (a.path !== b.path || a.fileName !== b.fileName || a.dirPath !== b.dirPath ||
      a.additions !== b.additions || a.deletions !== b.deletions || a.patch !== b.patch ||
      !!a.truncated !== !!b.truncated) {
      return false;
    }
  }
  return true;
}

export function sameTranscriptMessage(left: TranscriptMessage, right: TranscriptMessage): boolean {
  const activities = left.activities ?? [];
  const updated = right.activities ?? [];
  return left.itemId === right.itemId && left.role === right.role && left.gap === right.gap &&
    left.rewindItemId === right.rewindItemId && left.inputSource === right.inputSource &&
    left.elapsed?.seconds === right.elapsed?.seconds && left.elapsed?.interrupted === right.elapsed?.interrupted &&
    left.elapsed?.harness === right.elapsed?.harness && sameAutomation(left.automation, right.automation) &&
    left.activitySummary === right.activitySummary && left.activityTitle === right.activityTitle &&
    left.activityCount === right.activityCount && left.toolCount === right.toolCount && left.fileCount === right.fileCount &&
    left.failedCount === right.failedCount && left.runningCount === right.runningCount &&
    left.defaultExpanded === right.defaultExpanded && left.reviewPatch === right.reviewPatch &&
    sameSections(left.sections, right.sections) &&
    left.copyText === right.copyText && sameMail(left.mail, right.mail) &&
    (left.turnEffects === right.turnEffects || JSON.stringify(left.turnEffects) === JSON.stringify(right.turnEffects)) &&
    sameTurnFileChanges(left.changedFiles, right.changedFiles) &&
    activities.length === updated.length && activities.every((row, index) =>
      row.key === updated[index].key && sameSections(row.sections, updated[index].sections));
}

function activitySection(section: ChatSection): boolean {
  return section.kind === 'tool' || section.kind === 'diff' || section.kind === 'reasoning';
}

function userMessage(entry: TranscriptItem): boolean {
  const body = entry.item.body;
  return body.kind === 'message' && body.role === 'user' && entry.sections.some(section =>
    !activitySection(section) || (section.kind === 'diff' && !section.toolDiff));
}

function turnRecord(body: ChatItemBody): TurnRecord | undefined {
  return body.kind === 'turn' ? body as TurnRecord : body.turnLifecycle;
}

// Once track C lands, reuse ChatActions.settledTurnSeconds(item) here.
export function settledTurnSeconds(item: ChatItem): number | undefined {
  const turn = turnRecord(item.body);
  if (!turn || (turn.state !== 'completed' && turn.state !== 'interrupted') ||
    turn.outcome === 'rejected' || turn.outcome === 'send-rejected') return undefined;
  const start = turn.startedAt;
  if (typeof start !== 'number' || !Number.isFinite(start) || start <= 0) return undefined;
  const end = turn.completedAt;
  const span = typeof end === 'number' && Number.isFinite(end) && end >= start ? end - start : undefined;
  const requested = turn.requestedAt;
  const duration = turn.durationMs;
  const preferSpan = typeof requested === 'number' && Number.isFinite(requested) && requested > 0;
  const validDuration = typeof duration === 'number' && Number.isFinite(duration) && duration >= 0;
  const ms = preferSpan && span !== undefined ? span : validDuration ? duration : span;
  return ms === undefined ? undefined : Math.floor(ms / 1000);
}

interface TimedTurn {
  key: string;
  seconds?: number;
  interrupted: boolean;
  harness?: string;
  anchor?: string;
  replyIndex?: number;
  beforeItem?: string;
}

// Resolve scopes before rendering. The journal can place the marker on either side of its
// opener, and a legacy lifecycle and a turn record can describe the same reply.
function timedTurns(items: TranscriptItem[], projection: MailProjection, liveTurn: string): Map<string, TimedTurn> {
  const scopes = new Map<string, TimedTurn>();
  const ids = new Map<string, TimedTurn>();
  const openers = new Map<string, TimedTurn>();
  for (const entry of items) {
    const item = entry.item;
    const record = turnRecord(item.body);
    if (!record) continue;
    const id = typeof record.turnId === 'string' && record.turnId.trim() ? record.turnId : item.itemId;
    const user = typeof record.userItemId === 'string' ? record.userItemId.trim() : '';
    let turn = ids.get(id) ?? openers.get(user);
    if (!turn) turn = { key: JSON.stringify(['elapsed', id, user]), interrupted: false };
    turn.seconds = item.itemId === liveTurn ? undefined : settledTurnSeconds(item);
    turn.interrupted = record.state === 'interrupted';
    turn.harness = item.body.harness || (typeof item.body.agent === 'string' ? item.body.agent : undefined);
    scopes.set(item.itemId, turn);
    ids.set(id, turn);
    if (user) openers.set(user, turn);
  }
  const anchors = new Map<string, TimedTurn>();
  if (!scopes.size) return anchors;
  for (const entry of items) {
    const item = entry.item;
    const id = item.itemId;
    const scope = item.turnScope;
    const turn = scope?.kind === 'turn' && scope.turnItemId ? scopes.get(scope.turnItemId) : openers.get(id);
    if (!turn || turn.seconds === undefined || turn === scopes.get(liveTurn) || projection.hidden.has(id)) continue;
    if (!turn.anchor && (projection.folded.has(id) || (turn.interrupted && openers.get(id) === turn))) {
      turn.anchor = id;
    }
    const mail = projection.mail.get(id);
    if (mail) {
      if (mail.icon === 'items') {
        // A trailing item update belongs below the work stamp, even when it later folds into the footer.
        if (turn.replyIndex === undefined && !turn.beforeItem) turn.beforeItem = id;
      } else {
        turn.beforeItem = undefined;
        turn.anchor = id;
        turn.replyIndex = undefined;
      }
      continue;
    }
    const assistant = item.body.role === 'assistant' && item.body.state !== 'running' && !silentBotReply(item.body);
    if (assistant && item.body.harness) turn.harness = item.body.harness;
    entry.sections.forEach((section, index) => {
      if ((activitySection(section) && item.body.role !== 'user') || section.kind === 'tool') {
        turn.beforeItem = undefined;
        turn.anchor = id;
        turn.replyIndex = undefined;
      } else if (assistant && replyContent(section)) {
        if (turn.replyIndex !== undefined && turn.anchor !== id) turn.beforeItem = undefined;
        turn.anchor = id;
        turn.replyIndex = index;
      }
    });
  }
  scopes.forEach(turn => {
    if (turn.anchor) anchors.set(turn.replyIndex !== undefined && turn.beforeItem ? turn.beforeItem : turn.anchor, turn);
  });
  return anchors;
}

function runsPullRequestCreate(body: ChatItemBody): boolean {
  if (body.kind !== 'tool-call' || !/^(bash|shell|execute|exec_command|run_command)$/i.test(body.name ?? '')) {
    return false;
  }
  const input = body.input as ShellInput | string | undefined;
  const command = typeof input === 'string' ? input : input?.command ?? input?.CommandLine ?? '';
  return typeof command === 'string' && /(?:^|[;&|\n])\s*gh\s+pr\s+create\b/.test(command);
}

function mergeItemNotice(note: AgentMail, notice: AgentMail): AgentMail {
  const items = mailItems(note).slice();
  const references = mailItems(notice);
  for (const ref of references) {
    const index = items.findIndex(item => item.uid && ref.uid ? item.uid === ref.uid :
      item.number !== undefined && item.number === ref.number);
    if (index < 0) {
      items.push(ref);
      continue;
    }
    const item = items[index];
    const answer = (ref.answered ?? (references.length === 1 && notice.answered)) && !item.questionId && !item.questionText;
    const merged: BotItemSummary = {
      uid: item.uid || ref.uid, ownerBotId: item.ownerBotId, number: item.number ?? ref.number,
      title: item.title || ref.title, status: item.status || ref.status, event: item.event || ref.event,
      answered: answer, action: answer ? ref.action : item.action, detail: answer ? ref.detail : item.detail,
      questionId: item.questionId, questionText: item.questionText, itemEventId: ref.itemEventId ?? item.itemEventId,
      entries: item.entries
    };
    items[index] = merged;
  }
  return { sender: note.sender, icon: note.icon, time: note.time, byBot: note.byBot, itemEventId: note.itemEventId, items,
    subject: notice.answered ? notice.subject : note.subject, answered: notice.answered,
    detail: items.map(item => item.detail).join('\n\n') || note.detail };
}

interface ToolFields extends ChatContentFields {
  exitCode?: number;
  editPatch?: Object;
  mcpApp?: Object;
  outputImagePaths?: string[];
  readImagePaths?: string[];
  attachments?: Object[];
  error?: Object;
  pending?: boolean;
  approval?: Object;
  question?: string;
  truncated?: boolean;
  changeType?: string;
  oldPath?: string;
  questions?: Object[];
  resolution?: Object;
  options?: Object[];
}

interface EditHunk {
  oldStart: number;
  oldLines: number;
  newStart: number;
  newLines: number;
  lines: string[];
}

interface EditPatch {
  filePath?: string;
  hunks?: EditHunk[];
  cut?: Object;
}

function appendEditPatch(member: ActivityEntry, raw?: ChatContentFields): void {
  const patch = (raw as ToolFields | undefined)?.editPatch as EditPatch | undefined;
  if (!patch || !Array.isArray(patch.hunks) || !patch.hunks.every(hunk => Array.isArray(hunk?.lines))) return;
  const text = patch.hunks.map(hunk => '@@ -' + hunk.oldStart + ',' + hunk.oldLines + ' +' +
    hunk.newStart + ',' + hunk.newLines + ' @@\n' + hunk.lines.join('\n')).join('\n');
  if (text || patch.cut) {
    const filePath = patch.filePath || (typeof raw?.path === 'string' ? raw.path : '');
    member.sections.push({ kind: 'diff', toolDiff: true, title: '文件变更', summary: filePath,
      detail: text + (patch.cut ? '\n…' : '') });
  }
}

interface TurnFileParts {
  path: string;
  key: string;
  fileName: string;
  dirPath: string;
}

function splitChangedFilePath(raw: string): TurnFileParts {
  const normalized = raw.trim().replace(/\\/g, '/');
  const slash = normalized.lastIndexOf('/');
  const fileName = slash >= 0 ? normalized.slice(slash + 1) : normalized;
  const dirPath = slash >= 0 ? normalized.slice(0, slash + 1) : '';
  const key = /^\/?[a-z]:\//i.test(normalized) ? normalized.toLowerCase() : normalized;
  return { path: normalized, key, fileName: fileName || normalized, dirPath };
}

function recordTurnFileChange(buckets: Map<string, Map<string, TurnFileChange>>, turnKey: string,
  section: ChatSection): void {
  if (!turnKey || section.kind !== 'diff') {
    return;
  }
  const rawPath = (section.summary ?? '').trim();
  if (!rawPath) {
    return;
  }
  const parts = splitChangedFilePath(rawPath);
  const detail = section.detail ?? '';
  let additions = 0;
  let deletions = 0;
  if (detail) {
    const lines = parseDiffLines(detail);
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].kind === 'addition') {
        additions++;
      } else if (lines[i].kind === 'deletion') {
        deletions++;
      }
    }
  }
  const clipped = /\n…$|…$/.test(detail);
  let files = buckets.get(turnKey);
  if (!files) {
    files = new Map<string, TurnFileChange>();
    buckets.set(turnKey, files);
  }
  const existing = files.get(parts.key);
  if (existing) {
    existing.additions += additions;
    existing.deletions += deletions;
    if (clipped) {
      existing.truncated = true;
    }
    if (detail) {
      const combined = existing.patch ? existing.patch + '\n' + detail : detail;
      if (combined.length > MAX_TURN_FILE_PATCH_CHARS) {
        existing.patch = combined.slice(0, MAX_TURN_FILE_PATCH_CHARS);
        existing.truncated = true;
      } else {
        existing.patch = combined;
      }
    }
    return;
  }
  const overLimit = detail.length > MAX_TURN_FILE_PATCH_CHARS;
  files.set(parts.key, {
    path: parts.path,
    fileName: parts.fileName,
    dirPath: parts.dirPath,
    additions,
    deletions,
    patch: overLimit ? detail.slice(0, MAX_TURN_FILE_PATCH_CHARS) : detail,
    truncated: overLimit || clipped ? true : undefined
  });
}

function recordActivitiesChanges(buckets: Map<string, Map<string, TurnFileChange>>, turnKey: string,
  activities?: ActivityEntry[], skipDiffs?: Set<string>): void {
  if (!turnKey || !activities?.length) {
    return;
  }
  for (let i = 0; i < activities.length; i++) {
    const entry = activities[i];
    for (let j = 0; j < entry.sections.length; j++) {
      const section = entry.sections[j];
      if (section.kind === 'diff' && (section.toolDiff || !skipDiffs?.has(entry.key))) {
        recordTurnFileChange(buckets, turnKey, section);
      }
    }
  }
}

function isRealDiffSource(body: ChatItemBody, section: ChatSection): boolean {
  if (section.kind !== 'diff' || body.role === 'user') {
    return false;
  }
  if (section.toolDiff || body.kind === 'diff' || body.kind === 'patch') {
    return true;
  }
  if (body.kind === 'message' && Array.isArray(body.blocks)) {
    return body.blocks.some(block => !!block && /^(?:diff|patch)$/i.test(block.type));
  }
  return false;
}

// A raw prompt or MCP interaction can be invisible in chatSections. It still ends a work summary.
function workBoundary(content: ChatContentFields): boolean {
  const fields = content as ToolFields;
  return !!fields.mcpApp || !!fields.pending || fields.approval !== undefined || fields.question !== undefined ||
    fields.questions !== undefined || fields.resolution !== undefined || fields.options !== undefined ||
    !!fields.attachments?.length || !!fields.readImagePaths?.length || !!fields.outputImagePaths?.length ||
    fields.presentation === 'provider-turn-start';
}

function interactiveWork(body: ChatItemBody): boolean {
  return hasPrompt(body) || workBoundary(body) || !!body.origin || !!body.orcaStop ||
    (Array.isArray(body.blocks) && body.blocks.some(block => !block || workBoundary(block) ||
      !/^(?:tool(?:[-_](?:call|result))?|diff|patch|thinking|reasoning|text)$/i.test(block.type)));
}

function unsafeChange(raw: ChatContentFields): boolean {
  const fields = raw as ToolFields;
  return !!fields.truncated || !!fields.oldPath || /^(?:delet|remov|renam)/i.test(fields.changeType ?? '') ||
    !!(fields.editPatch as EditPatch | undefined)?.cut || !!(fields.patch as ToolFields | undefined)?.truncated;
}

function unsafeFileState(raw: ChatContentFields): boolean {
  return (!!raw.state && raw.state !== 'completed') || !!raw.isError ||
    (!!raw.endedAs && raw.endedAs !== 'completed') || !!(raw as ToolFields).error;
}

// Recognize a complete unified patch. Missing hunk lines, clipped output and path moves stay visible.
function reviewPatch(section: ChatSection): boolean {
  const text = section.detail;
  if (text.length > 16000 || /^(?:deleted file mode |rename (?:from|to) |[+]{3} \/dev\/null|…)/m.test(text)) return true;
  const paths = /^--- (?:a\/)?([^\n\t]+)(?:\t[^\n]*)?\n[+]{3} (?:b\/)?([^\n\t]+)/m.exec(text);
  if (paths && paths[1] !== '/dev/null' && paths[1] !== paths[2]) return true;
  let oldLines = 0;
  let newLines = 0;
  let hunks = 0;
  for (const line of text.split('\n')) {
    const hunk = /^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@/.exec(line);
    if (hunk) {
      if (oldLines || newLines) return true;
      oldLines = Number(hunk[1] ?? 1);
      newLines = Number(hunk[2] ?? 1);
      hunks++;
    } else if (hunks && line && !line.startsWith('\\ No newline')) {
      if (!/^[+ -]/.test(line)) return true;
      if (!line.startsWith('+')) oldLines--;
      if (!line.startsWith('-')) newLines--;
    }
  }
  return !hunks || oldLines !== 0 || newLines !== 0;
}

interface WorkGroup {
  turn: string;
  row: TranscriptMessage;
  members: ActivityEntry[];
}

function combineWork(group: WorkGroup, members: ActivityEntry[], tools: number, files: number): void {
  const row = group.row;
  group.members.push(...members);
  row.key = JSON.stringify(['work', group.turn, group.members[0].key]);
  row.activities = group.members;
  row.sections = [];
  row.toolCount = (row.toolCount ?? 0) + tools;
  row.fileCount = (row.fileCount ?? 0) + files;
  row.activityCount = row.toolCount + row.fileCount;
  row.activityTitle = '工具活动';
  row.activitySummary = row.toolCount.toString() + ' 项 · 文件变更 ' + row.fileCount.toString() + ' 项';
}

function plainTool(content: ChatContentFields): boolean {
  const fields = content as ToolFields;
  return !fields.isError && !fields.error && !fields.endedAs && !fields.patch && !fields.editPatch && !fields.mcpApp &&
    !fields.attachments?.length && !fields.pending && fields.approval === undefined && fields.question === undefined &&
    !fields.outputImagePaths?.length && !fields.readImagePaths?.length &&
    (fields.exitCode === undefined || fields.exitCode === 0);
}

// The Markdown projection does not carry exitCode or error. A completed transport can
// still contain an unsuccessful command. Preserve the original sections for disclosure.
function toolSection(section: ChatSection, content?: ChatContentFields): ChatSection {
  if (!content) return section;
  const raw = content as ToolFields;
  let status = section.toolStatus;
  if (raw.endedAs === 'interrupted' || raw.state === 'interrupted') {
    status = '已中断';
  } else if (raw.error || raw.isError || raw.state === 'failed' || (raw.exitCode !== undefined && raw.exitCode !== 0)) {
    status = '出错';
  } else if (raw.endedAs && raw.endedAs !== 'completed') {
    status = '';
  }
  if (status === section.toolStatus) return section;
  return { kind: section.kind, title: section.title, detail: section.detail, toolType: section.toolType,
    toolName: section.toolName, callId: section.callId, toolStatus: status,
    summary: [section.toolName, status].filter(value => value).join(' · ') };
}

function completedTool(entry: TranscriptItem, turn: string): boolean {
  const item = entry.item;
  const body = item.body;
  if (item.turnScope?.kind !== 'turn' || item.turnScope.turnItemId !== turn || !plainTool(body) ||
    hasPrompt(body) || body.origin || runsPullRequestCreate(body) ||
    !entry.sections.every(section => section.kind === 'tool' && !section.media)) {
    return false;
  }
  if (body.kind === 'message') {
    return (!body.state || body.state === 'completed') && Array.isArray(body.blocks) && body.blocks.length > 0 &&
      body.blocks.every(block => block && /^tool([-_](call|result))?$/.test(block.type) &&
        block.state === 'completed' && plainTool(block));
  }
  return ['tool', 'tool-call', 'tool-result'].includes(body.kind) && body.state === 'completed';
}

function botMailProjection(items: TranscriptItem[], botChat: boolean, working: boolean, liveTurn: string): MailProjection {
  const mail = new Map<string, AgentMail>();
  const automations = new Map<string, AutomationMessage>();
  const folded = new Map<string, ActivityEntry[]>();
  const hidden = new Set<string>();
  const itemNotes = new Map<string, string>();
  const records = new Map<string, TurnRecord>();
  const openedBy = new Map<string, string>();
  for (const entry of items) {
    const item = entry.item;
    if (!botChat && !item.previewMail && !item.body.botItems && item.body.origin !== 'automation-run' &&
      item.body.kind !== 'bot-item-note' && item.body.kind !== 'agent-start' &&
      item.body.kind !== 'agent-handoff' && item.body.from?.kind !== 'agent') {
      continue;
    }
    const automation = readAutomationMessage(item);
    // Ordinary workers retain inline instructions. A header-only preview still needs the run card.
    if (automation && (botChat || !automation.text)) {
      automations.set(item.itemId, automation);
    }
    // A saved instruction may itself contain a legacy mail envelope.
    const message = item.body.origin === 'automation-run' && !item.body.botItems && !item.previewMail ?
      undefined : transcriptMail(item);
    if (message) {
      mail.set(item.itemId, message);
      if (item.body.kind === 'bot-item-note' && message.itemEventId) {
        itemNotes.set(message.itemEventId, item.itemId);
      }
    }
    const record = turnRecord(item.body);
    if (record) {
      records.set(item.itemId, record);
      if (record.userItemId) {
        openedBy.set(record.userItemId, item.itemId);
      }
    }
  }

  if (!botChat) {
    return { mail, folded, hidden, automations };
  }
  const turns = new Map<string, QuietTurn>();
  let active = '';
  for (const entry of items) {
    const item = entry.item;
    const body = item.body;
    const notice = body.kind === 'message' ? mail.get(item.itemId) : undefined;
    const noteId = notice?.itemEventId ? itemNotes.get(notice.itemEventId) : undefined;
    if (noteId && notice) {
      // The transport prompted the turn. Its matching note is the row the person reads.
      mail.set(noteId, mergeItemNotice(mail.get(noteId)!, notice));
      mail.delete(item.itemId);
      hidden.add(item.itemId);
    }
    const auto = body.origin === 'card-answer' || body.origin === 'automation-run' || body.origin === 'bot-created';
    const human = !notice && !auto && userMessage(entry);
    const scope = item.turnScope?.turnItemId || openedBy.get(item.itemId) ||
      (records.has(item.itemId) || notice || human || auto ? item.itemId : '');
    active = scope || active;
    // Hosts before turn scopes used contiguous journal order. An explicit thread item has no turn.
    const key = scope || (item.turnScope?.kind === 'thread' ? '' : active);
    if (!key) {
      continue;
    }
    let turn = turns.get(key);
    if (!turn) {
      turn = { opener: '', activities: [], silent: false, keep: false, hasPatch: false };
      turns.set(key, turn);
    }
    // Never use the contiguous-order fallback for automation. A turn may contain several
    // triggers (sharesTurn), human input or an intervening request that owns its tools.
    if (body.origin === 'automation-run') {
      turn.keep = true;
      const explicit = item.turnScope?.kind === 'turn' ? item.turnScope.turnItemId : openedBy.get(item.itemId);
      if (!turn.automation && typeof explicit === 'string' && explicit.trim() && explicit === key &&
        automations.get(item.itemId)?.text) {
        turn.automation = item.itemId;
      } else {
        turn.unsafe = true;
      }
    } else if (human || notice || auto || hasPrompt(body) || body.orcaStop ||
      ['approval', 'question', 'bot-item-note'].includes(body.kind) ||
      entry.sections.some(section => section.kind === 'permission' || section.kind === 'attachment' ||
        section.kind === 'diff' || section.kind === 'visual')) {
      turn.unsafe = true;
    }
    if (notice && !turn.opener) {
      turn.opener = noteId ?? item.itemId;
    } else if (auto && !turn.opener) {
      turn.opener = item.itemId;
    }
    const silent = silentBotReply(body);
    const sections = silent ? entry.sections.filter(section => section.kind !== 'markdown') : entry.sections;
    if (body.role === 'assistant') {
      turn.silent = turn.silent || silent;
    }
    if (!notice && !auto) {
      const diffs = sections.filter(section => section.kind === 'diff');
      turn.hasPatch = turn.hasPatch || diffs.some(section => /^@@ |^diff --git /m.test(section.detail));
      // Keep workspace changes in view. Scratch files and clipped output are still in the mail's activity details.
      turn.keep = turn.keep || human || diffs.some(section => !!workspacePath(section.summary)) ||
        sections.some(section => section.kind === 'permission' ||
          (body.role === 'assistant' && (section.kind === 'markdown' || section.kind === 'attachment'))) ||
        runsPullRequestCreate(body);
    }
    if (sections.length && sections.every(activitySection)) {
      turn.activities.push(silent ? { item, sections } : entry);
    }
  }
  turns.forEach((turn, key) => {
    const record = records.get(key);
    const settled = record ? record.state === 'completed' && (!record.outcome || record.outcome === 'success') :
      !!turn.opener;
    const anchor = mail.has(turn.opener);
    const scheduled = turn.automation && !turn.unsafe && key !== liveTurn && (!working || !!liveTurn) &&
      (!record?.userItemId || record.userItemId === turn.automation) &&
      turn.activities.every(entry => completedTool(entry, key));
    if (!settled || !turn.activities.length ||
      (!scheduled && (!turn.silent || turn.keep || (turn.hasPatch && !anchor)))) {
      return;
    }
    if (anchor || scheduled) {
      const details: ActivityEntry[] = [];
      for (const row of transcriptRows(turn.activities)) {
        details.push(...(row.activities ?? [{ key: row.key, sections: row.sections }]));
      }
      folded.set(turn.opener, (folded.get(turn.opener) ?? []).concat(details));
    }
    turn.activities.forEach(entry => hidden.add(entry.item.itemId));
  });
  return { mail, folded, hidden, automations };
}

function remainingMail(mail: AgentMail, collapsed: Set<string>): AgentMail | undefined {
  const original = mailItems(mail);
  const items = original.filter(item => !item.uid || !collapsed.has(item.uid));
  if (!items.length) {
    return undefined;
  }
  // A delivery ID belongs to the original first item, never promote it to a different sibling.
  return { sender: mail.sender, icon: mail.icon, time: mail.time, byBot: mail.byBot, answered: mail.answered, items,
    itemEventId: original[0] === items[0] ? mail.itemEventId : undefined,
    subject: items[0].action, detail: items.map(item => item.detail).join('\n\n') };
}

export function transcriptRows(items: TranscriptItem[], botChat: boolean = false,
  working: boolean = false, liveTurn: string = ''): TranscriptMessage[] {
  const rows: TranscriptMessage[] = [];
  const rowTurns: string[] = [];
  const turnChanges = new Map<string, Map<string, TurnFileChange>>();
  const skipProseDiffs = new Set<string>();
  const timedKeyToTurn = new Map<string, string>();
  const collaboration = botMailProjection(items, botChat, working, liveTurn);
  const effects = projectBotTurnEffects(items, collaboration, working, liveTurn);
  const timings = timedTurns(items, collaboration, liveTurn);
  let fallbackSegment = 0;
  let activeTurnKey = '';
  const pushRow = (row: TranscriptMessage, turnKey: string): void => {
    rows.push(row);
    rowTurns.push(turnKey);
  };
  let previous = '';
  let run: ActivityEntry[] = [];
  let runTurn = '';
  let runTurnKey = '';
  let group: WorkGroup | undefined;
  let groupTurnKey = '';
  let blocked = false;
  let review = false;
  let last: ActivityEntry | undefined;
  const afterActivity: TranscriptMessage[] = [];
  const afterActivityTurns: string[] = [];
  const awaiting = new Map<string, ActivityEntry>();
  let unnamed: ActivityEntry[] = [];
  let unnamedResult = 0;

  const publishMail = (row: TranscriptMessage, turnKey: string): void => {
    const prominent = mailItems(row.mail).some(item => pendingItemQuestion(item) || item.entries?.some(entry =>
      entry.images?.length || /agent-session-attachments[\\/]/i.test(entry.text ?? '')));
    const kind = prominent ? 'item-card' : 'mail';
    row.gap = transcriptGap(previous, kind);
    recordActivitiesChanges(turnChanges, turnKey, row.activities, skipProseDiffs);
    pushRow(row, turnKey);
    previous = kind;
  };

  const publishElapsed = (turn: TimedTurn, turnKey: string): void => {
    const resolved = timedKeyToTurn.get(turn.key) ?? turnKey;
    pushRow({ key: turn.key, role: '', sections: [], elapsed: turn, gap: transcriptGap(previous, 'elapsed') }, resolved);
    previous = 'elapsed';
  };

  // Pair calls first. Only a change between files and tools may extend the previous group.
  const flush = (continueWork: boolean = false): void => {
    if (!run.length) {
      group = undefined;
      groupTurnKey = '';
      return;
    }
    const key = run[0].key;
    const tools = run.filter(entry => entry.sections[0].kind === 'tool');
    const fileChanges = run[0].sections[0].kind === 'diff';
    const kind = fileChanges ? 'diff' : tools.length ? 'tool' : 'reasoning';
    const gap = transcriptGap(previous, kind);
    const files = fileChanges ? run.length : 0;
    const headers = tools.map(activityHeader);
    const failed = headers.filter(section => section.toolStatus === '出错' || section.toolStatus === '已中断').length;
    const running = headers.filter(section => section.toolStatus === '运行中').length;
    const patchAlert = run.some(member => member.sections.some(section =>
      section.kind === 'diff' && (review || reviewPatch(section))));
    const attention = patchAlert || headers.some(header => header.toolStatus !== '已完成');
    const safe = !!runTurn && !blocked && !attention && (tools.length > 0 || fileChanges) && !afterActivity.length &&
      !tools.some(member => member.sections[0].toolType === 'tool-result');
    const row: TranscriptMessage = { key, role: '', gap, sections: [], toolCount: tools.length, fileCount: files,
      reviewPatch: patchAlert };
    if (!tools.length && run.length === 1) {
      row.sections = run[0].sections;
    } else {
      const activityCount = tools.length || run.length;
      row.activitySummary = [activityCount.toString() + ' 项', running ? running.toString() + ' 项运行中' : '',
        failed ? failed.toString() + ' 项异常' : ''].filter(value => value).join(' · ');
      row.activities = run;
      row.activityCount = activityCount;
      row.failedCount = failed;
      row.runningCount = running;
      row.defaultExpanded = false;
      row.activityTitle = fileChanges ? '文件变更' : tools.length ? '工具活动' : '思考过程';
    }
    const effectiveTurnKey = runTurnKey || (runTurn ? 'turn:' + runTurn : activeTurnKey);
    recordActivitiesChanges(turnChanges, effectiveTurnKey, run, skipProseDiffs);
    if (safe && group && group.turn === runTurn) {
      combineWork(group, run, tools.length, files);
      if (effectiveTurnKey && !groupTurnKey) {
        groupTurnKey = effectiveTurnKey;
      }
    } else {
      pushRow(row, effectiveTurnKey);
      group = safe ? { turn: runTurn, row, members: run } : undefined;
      groupTurnKey = safe ? effectiveTurnKey : '';
    }
    if (!continueWork) {
      group = undefined;
      groupTurnKey = '';
    }
    previous = kind;
    run = [];
    runTurn = '';
    runTurnKey = '';
    blocked = false;
    review = false;
    awaiting.clear();
    unnamed = [];
    unnamedResult = 0;
    last = undefined;
    for (let i = 0; i < afterActivity.length; i++) {
      publishMail(afterActivity[i], afterActivityTurns[i]);
    }
    afterActivity.length = 0;
    afterActivityTurns.length = 0;
  };

  for (const entry of items) {
    const item = entry.item;
    const body = item.body;
    const turn = item.turnScope?.kind === 'turn' && typeof item.turnScope.turnItemId === 'string' &&
      item.turnScope.turnItemId.trim() ? item.turnScope.turnItemId : '';
    const humanTurnOpener = !collaboration.mail.has(item.itemId) && userMessage(entry) &&
      body.origin !== 'card-answer' && body.origin !== 'automation-run' && body.origin !== 'bot-created';
    if (humanTurnOpener) {
      fallbackSegment++;
      activeTurnKey = turn ? 'turn:' + turn : 'seg:' + fallbackSegment.toString();
    } else if (turn) {
      activeTurnKey = 'turn:' + turn;
    } else if (!activeTurnKey) {
      activeTurnKey = 'seg:' + fallbackSegment.toString();
    }
    const itemTurnKey = turn ? 'turn:' + turn : activeTurnKey;
    const interactive = interactiveWork(body);
    if (entry.pageStart || turnRecord(body) || (run.length && turn !== runTurn) || interactive ||
      (turn && !entry.sections.length && !collaboration.mail.has(item.itemId)) ||
      body.kind === 'approval' || body.kind === 'question') {
      flush();
    }
    const timing = timings.get(item.itemId);
    if (timing && !timedKeyToTurn.has(timing.key)) {
      timedKeyToTurn.set(timing.key, itemTurnKey);
    }
    if (timing?.beforeItem === item.itemId) {
      flush();
      publishElapsed(timing, itemTurnKey);
    }
    let mail = collaboration.mail.get(item.itemId);
    const collapsed = effects.collapsed.get(item.itemId);
    if (mail && collapsed) {
      flush();
      mail = remainingMail(mail, collapsed);
      if (!mail) {
        continue;
      }
    }
    if (mail) {
      const row: TranscriptMessage = { key: JSON.stringify(['mail', item.itemId]), role: '', mail,
        sections: entry.sections.filter(section => section.kind !== 'markdown'),
        gap: 0, activities: collaboration.folded.get(item.itemId) };
      if (item.body.kind === 'message') {
        flush();
      }
      if (run.length) {
        afterActivity.push(row);
        afterActivityTurns.push(itemTurnKey);
      } else {
        publishMail(row, itemTurnKey);
      }
      if (timing && timing.beforeItem !== item.itemId) {
        flush();
        publishElapsed(timing, itemTurnKey);
      }
      continue;
    }
    if (collaboration.hidden.has(item.itemId)) {
      flush();
      continue;
    }
    const automation = collaboration.automations.get(item.itemId);
    if (automation) {
      flush();
      const autoRow: TranscriptMessage = { key: JSON.stringify(['automation-run', item.itemId]), itemId: item.itemId, role: 'user',
        automation, gap: transcriptGap(previous, 'automation-run'),
        sections: entry.sections.filter(section => section.kind !== 'markdown'),
        activities: collaboration.folded.get(item.itemId) };
      recordActivitiesChanges(turnChanges, itemTurnKey, autoRow.activities, skipProseDiffs);
      pushRow(autoRow, itemTurnKey);
      previous = 'automation-run';
      if (timing) publishElapsed(timing, itemTurnKey);
      continue;
    }
    const silent = botChat && silentBotReply(item.body);
    if (!entry.sections.length || silent) {
      if (run.length) blocked = true;
      group = undefined;
      groupTurnKey = '';
    }
    const requiresReview = !!item.shortened || unsafeChange(body) ||
      (Array.isArray(body.blocks) && body.blocks.some(block => !!block && (unsafeChange(block) ||
        (/^(?:patch|diff)$/i.test(block.type) && unsafeFileState(block))))) ||
      ((body.kind === 'patch' || body.kind === 'diff') && unsafeFileState(body));
    const source = inputSource(item);
    const turnEffects = effects.byReply.get(item.itemId);
    let reply: TranscriptMessage | undefined;
    let prose: ChatSection[] = [];
    let proseStart = 0;
    const publishProse = (): void => {
      if (prose.length) {
        if (timing?.replyIndex !== undefined && timing.replyIndex >= proseStart &&
          timing.replyIndex < proseStart + prose.length) publishElapsed(timing, itemTurnKey);
        const copyText = prose.filter(section => section.kind === 'markdown').map(section => section.detail).join('\n\n');
        const row: TranscriptMessage = { key: JSON.stringify(['message', item.itemId, proseStart]),
          itemId: source ? undefined : item.itemId, inputSource: source || undefined,
          role: source ? '' : item.body.role ?? '', sections: prose, gap: transcriptGap(previous, prose[0].kind),
          copyText: copyText.trim() ? copyText : undefined };
        pushRow(row, itemTurnKey);
        if (turnEffects && prose.some(replyContent)) {
          reply = row;
        }
        previous = prose[prose.length - 1].kind;
        prose = [];
      }
    };
    const toolBlocks = item.body.kind === 'message' && Array.isArray(item.body.blocks) ?
      item.body.blocks.filter(block => block && /^tool([-_](call|result))?$/i.test(block.type) &&
        block.presentation !== 'provider-turn-start') : undefined;
    let toolIndex = 0;
    entry.sections.forEach((section, index) => {
      let raw: ChatContentFields | undefined;
      if (section.kind === 'tool') {
        raw = toolBlocks ? toolBlocks[toolIndex++] : item.body;
        section = toolSection(section, raw);
      }
      if (silent && section.kind === 'markdown') {
        return;
      }
      const toolDiff = section.toolDiff && last?.sections[0].kind === 'tool';
      const fileChange = section.kind === 'diff' && item.body.role !== 'user' && !toolDiff;
      if (section.kind !== 'tool' && section.kind !== 'reasoning' && !toolDiff && !fileChange) {
        flush();
        if (!prose.length) {
          proseStart = index;
        }
        prose.push(section);
        return;
      }
      publishProse();
      if (run.length && fileChange !== (run[0].sections[0].kind === 'diff')) {
        flush(true);
      }
      runTurn = turn;
      runTurnKey = itemTurnKey;
      blocked = blocked || interactive || !!entry.preview;
      review = review || requiresReview;
      if (toolDiff && last) {
        last.sections.push(section);
        return;
      }
      const result = section.toolType === 'tool-result';
      const paired = result ? (section.callId ? awaiting.get(section.callId) : unnamed[unnamedResult]) : undefined;
      if (paired) {
        paired.sections.push(section);
        if (!entry.sections[index + 1]?.toolDiff) appendEditPatch(paired, raw);
        if (section.callId) {
          awaiting.delete(section.callId);
        } else {
          unnamedResult++;
        }
        last = paired;
        return;
      }
      const memberKey = JSON.stringify(['activity', item.itemId, index]);
      if (section.kind === 'diff' && !isRealDiffSource(body, section)) {
        skipProseDiffs.add(memberKey);
      }
      const member: ActivityEntry = { key: memberKey, sections: [section] };
      if (raw && !entry.sections[index + 1]?.toolDiff) appendEditPatch(member, raw);
      run.push(member);
      last = member;
      if (section.toolType === 'tool-call') {
        if (section.callId) {
          awaiting.set(section.callId, member);
        } else {
          unnamed.push(member);
        }
      }
    });
    publishProse();
    if (timing && timing.replyIndex === undefined) {
      flush();
      publishElapsed(timing, itemTurnKey);
    }
    if (reply) {
      reply.turnEffects = turnEffects;
    }
  }
  flush();
  if (turnChanges.size) {
    const anchors = new Map<string, number>();
    for (let i = 0; i < rows.length; i++) {
      const turnKey = rowTurns[i];
      if (!turnKey || !turnChanges.has(turnKey)) {
        continue;
      }
      const row = rows[i];
      if (row.role === 'user' && !row.automation) {
        continue;
      }
      anchors.set(turnKey, i);
    }
    anchors.forEach((rowIndex, turnKey) => {
      const fileMap = turnChanges.get(turnKey);
      if (fileMap && fileMap.size > 0) {
        rows[rowIndex].changedFiles = Array.from(fileMap.values());
      }
    });
  }
  return rows;
}
