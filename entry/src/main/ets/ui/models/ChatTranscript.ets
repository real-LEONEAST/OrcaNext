import type { ChatContentFields, ChatItem, ChatItemBody } from '../../rpc/RuntimeRpc';
import { AgentMail, agentMail, mailItems, silentBotReply } from '../../rpc/AgentMail';
import type { BotItemSummary } from '../../rpc/BotItemMail';
import { workspacePath } from '../../rpc/WorkspaceRpc';
import { BotTurnEffect, projectBotTurnEffects, replyContent } from './BotTurnEffects';
import { AutomationMessage, hasPrompt, readAutomationMessage } from './AutomationMessage';
import type { ChatSection } from './ChatMarkdown';
import { transcriptGap } from './UiPolish';

export interface TranscriptItem {
  item: ChatItem;
  sections: ChatSection[];
}

export interface ActivityEntry {
  key: string;
  sections: ChatSection[];
}

export interface TranscriptMessage {
  key: string;
  itemId?: string;
  role: string;
  sections: ChatSection[];
  gap: number;
  activities?: ActivityEntry[];
  activityTitle?: string;
  activitySummary?: string;
  copyText?: string;
  automation?: AutomationMessage;
  showTime?: boolean;
  mail?: AgentMail;
  turnEffects?: BotTurnEffect[];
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
  if (!result) {
    return first;
  }
  return { kind: first.kind, title: first.title,
    summary: [first.toolName, result.toolStatus || '已完成'].filter(value => value).join(' · '), detail: first.detail };
}

function sameSections(left: ChatSection[], right: ChatSection[]): boolean {
  return left.length === right.length && left.every((section, index) => section === right[index]);
}

function sameMail(left?: AgentMail, right?: AgentMail): boolean {
  if (left === right) {
    return true;
  }
  if (!left || !right || left.icon !== right.icon || left.sender !== right.sender || left.subject !== right.subject ||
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

export function sameTranscriptMessage(left: TranscriptMessage, right: TranscriptMessage): boolean {
  const activities = left.activities ?? [];
  const updated = right.activities ?? [];
  return left.itemId === right.itemId && left.role === right.role && left.gap === right.gap &&
    left.showTime === right.showTime && sameAutomation(left.automation, right.automation) &&
    sameSections(left.sections, right.sections) &&
    left.copyText === right.copyText && sameMail(left.mail, right.mail) &&
    (left.turnEffects === right.turnEffects || JSON.stringify(left.turnEffects) === JSON.stringify(right.turnEffects)) &&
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
  return body.kind === 'turn' ? { state: body.state, outcome: body.outcome, userItemId: body.userItemId } :
    body.turnLifecycle;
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
  return { sender: note.sender, icon: note.icon, time: note.time, itemEventId: note.itemEventId, items,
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
}

function plainTool(content: ChatContentFields): boolean {
  const fields = content as ToolFields;
  return !fields.isError && !fields.error && !fields.endedAs && !fields.patch && !fields.editPatch && !fields.mcpApp &&
    !fields.attachments?.length && !fields.pending && fields.approval === undefined && fields.question === undefined &&
    !fields.outputImagePaths?.length && !fields.readImagePaths?.length &&
    (fields.exitCode === undefined || fields.exitCode === 0);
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
    if (!botChat && item.body.kind !== 'bot-item-note') {
      continue;
    }
    const automation = readAutomationMessage(item);
    if (automation) {
      automations.set(item.itemId, automation);
    }
    // A saved instruction may itself contain a legacy mail envelope.
    const message = item.body.origin === 'automation-run' && !item.body.botItems ? undefined : agentMail(item);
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
  return { sender: mail.sender, icon: mail.icon, time: mail.time, answered: mail.answered, items,
    itemEventId: original[0] === items[0] ? mail.itemEventId : undefined,
    subject: items[0].action, detail: items.map(item => item.detail).join('\n\n') };
}

export function transcriptRows(items: TranscriptItem[], botChat: boolean = false,
  working: boolean = false, liveTurn: string = ''): TranscriptMessage[] {
  const rows: TranscriptMessage[] = [];
  const collaboration = botMailProjection(items, botChat, working, liveTurn);
  const effects = projectBotTurnEffects(items, collaboration, working, liveTurn);
  let previous = '';
  let run: ActivityEntry[] = [];
  let runTurn = '';
  let last: ActivityEntry | undefined;
  const afterActivity: TranscriptMessage[] = [];
  const awaiting = new Map<string, ActivityEntry>();
  let unnamed: ActivityEntry[] = [];
  let unnamedResult = 0;

  const publishMail = (row: TranscriptMessage): void => {
    row.gap = transcriptGap(previous, 'mail');
    rows.push(row);
    previous = 'mail';
  };

  const flush = (): void => {
    if (!run.length) {
      return;
    }
    const key = run[0].key;
    const tools = run.filter(entry => entry.sections[0].kind === 'tool');
    const fileChanges = run[0].sections[0].kind === 'diff';
    const kind = fileChanges ? 'diff' : tools.length ? 'tool' : 'reasoning';
    const gap = transcriptGap(previous, kind);
    if (!tools.length && run.length === 1) {
      rows.push({ key, role: '', gap, sections: run[0].sections });
    } else {
      const failed = tools.filter(entry => entry.sections.some(section =>
        section.toolStatus === '出错' || section.toolStatus === '已中断')).length;
      const working = tools.filter(entry => {
        const call = entry.sections[0];
        return call.toolStatus === '运行中' && !entry.sections.some(section => section.toolType === 'tool-result');
      }).length;
      const summary = [(tools.length || run.length).toString() + ' 项', working ? working.toString() + ' 项运行中' : '',
        failed ? failed.toString() + ' 项异常' : ''].filter(value => value).join(' · ');
      rows.push({ key, role: '', gap, sections: [], activities: run,
        activityTitle: fileChanges ? '文件变更' : tools.length ? '工具活动' : '思考过程', activitySummary: summary });
    }
    previous = kind;
    run = [];
    runTurn = '';
    awaiting.clear();
    unnamed = [];
    unnamedResult = 0;
    last = undefined;
    afterActivity.forEach(publishMail);
    afterActivity.length = 0;
  };

  for (const entry of items) {
    const item = entry.item;
    let mail = collaboration.mail.get(item.itemId);
    const collapsed = effects.collapsed.get(item.itemId);
    if (mail && collapsed) {
      mail = remainingMail(mail, collapsed);
      if (!mail) {
        continue;
      }
    }
    const turn = item.turnScope?.turnItemId ?? '';
    if (turnRecord(item.body) || (turn && runTurn && turn !== runTurn && (mail || entry.sections.length))) {
      flush();
    }
    if (mail) {
      const row: TranscriptMessage = { key: JSON.stringify(['mail', item.itemId]), role: '', sections: [], mail,
        gap: 0, activities: collaboration.folded.get(item.itemId) };
      if (item.body.kind === 'message') {
        flush();
      }
      if (run.length) {
        afterActivity.push(row);
      } else {
        publishMail(row);
      }
      continue;
    }
    if (collaboration.hidden.has(item.itemId)) {
      continue;
    }
    const automation = collaboration.automations.get(item.itemId);
    if (automation) {
      flush();
      const prior = rows[rows.length - 1]?.automation?.observedAt;
      const at = automation.observedAt;
      const showTime = at !== undefined && (prior === undefined || Math.floor(at / 60000) !== Math.floor(prior / 60000));
      rows.push({ key: JSON.stringify(['automation-run', item.itemId]), itemId: item.itemId, role: 'user',
        automation, showTime, gap: transcriptGap(previous, 'automation-run'),
        sections: entry.sections.filter(section => section.kind !== 'markdown'),
        activities: collaboration.folded.get(item.itemId) });
      previous = 'automation-run';
      continue;
    }
    const silent = botChat && silentBotReply(item.body);
    const turnEffects = effects.byReply.get(item.itemId);
    let reply: TranscriptMessage | undefined;
    let prose: ChatSection[] = [];
    let proseStart = 0;
    const publishProse = (): void => {
      if (prose.length) {
        const copyText = prose.filter(section => section.kind === 'markdown').map(section => section.detail).join('\n\n');
        const row: TranscriptMessage = { key: JSON.stringify(['message', item.itemId, proseStart]),
          // Bubble actions use itemId as the rewind target. Even a legacy run is never rewindable.
          itemId: item.body.origin === 'automation-run' ? undefined : item.itemId,
          role: item.body.role ?? '', sections: prose, gap: transcriptGap(previous, prose[0].kind),
          copyText: copyText.trim() ? copyText : undefined };
        rows.push(row);
        if (turnEffects && prose.some(replyContent)) {
          reply = row;
        }
        previous = prose[prose.length - 1].kind;
        prose = [];
      }
    };
    entry.sections.forEach((section, index) => {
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
        flush();
      }
      runTurn = turn || runTurn;
      if (toolDiff && last) {
        last.sections.push(section);
        return;
      }
      const result = section.toolType === 'tool-result';
      const paired = result ? (section.callId ? awaiting.get(section.callId) : unnamed[unnamedResult]) : undefined;
      if (paired) {
        paired.sections.push(section);
        if (section.callId) {
          awaiting.delete(section.callId);
        } else {
          unnamedResult++;
        }
        last = paired;
        return;
      }
      const member: ActivityEntry = { key: JSON.stringify(['activity', item.itemId, index]), sections: [section] };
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
    if (reply) {
      reply.turnEffects = turnEffects;
    }
  }
  flush();
  return rows;
}
