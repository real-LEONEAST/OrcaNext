import type { ChatItem } from '../../rpc/RuntimeRpc';
import { AgentMail, agentMail, silentBotReply } from '../../rpc/AgentMail';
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
  role: string;
  sections: ChatSection[];
  gap: number;
  activities?: ActivityEntry[];
  activityTitle?: string;
  activitySummary?: string;
  mail?: AgentMail;
}

interface MailProjection {
  mail: Map<string, AgentMail>;
  folded: Map<string, ActivityEntry[]>;
  hidden: Set<string>;
}

interface MailTurn {
  itemId: string;
  turn: string;
  activities: TranscriptItem[];
  silent: boolean;
  spoke: boolean;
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

export function sameTranscriptMessage(left: TranscriptMessage, right: TranscriptMessage): boolean {
  const activities = left.activities ?? [];
  const updated = right.activities ?? [];
  return left.role === right.role && left.gap === right.gap && sameSections(left.sections, right.sections) &&
    left.mail?.sender === right.mail?.sender && left.mail?.subject === right.mail?.subject &&
    left.mail?.detail === right.mail?.detail && left.mail?.time === right.mail?.time &&
    activities.length === updated.length && activities.every((row, index) =>
      row.key === updated[index].key && sameSections(row.sections, updated[index].sections));
}

function activitySection(section: ChatSection): boolean {
  return section.kind === 'tool' || section.kind === 'diff' || section.kind === 'reasoning';
}

function userMessage(entry: TranscriptItem): boolean {
  const body = entry.item.body;
  const blocks = body.blocks;
  const toolResults = Array.isArray(blocks) && blocks.length > 0 && blocks.every(block => block?.type === 'tool-result');
  return body.kind === 'message' && body.role === 'user' && !toolResults;
}

function botMailProjection(items: TranscriptItem[]): MailProjection {
  const mail = new Map<string, AgentMail>();
  const folded = new Map<string, ActivityEntry[]>();
  const hidden = new Set<string>();
  const humanTurns = new Set<string>();
  for (const entry of items) {
    const message = agentMail(entry.item);
    if (message) {
      mail.set(entry.item.itemId, message);
    } else if (userMessage(entry) && entry.item.turnScope?.turnItemId) {
      humanTurns.add(entry.item.turnScope.turnItemId);
    }
  }

  let turn: MailTurn | undefined;
  const finish = (): void => {
    if (turn?.silent && !turn.spoke && !humanTurns.has(turn.turn) && turn.activities.length) {
      const details: ActivityEntry[] = [];
      for (const row of transcriptRows(turn.activities)) {
        details.push(...(row.activities ?? [{ key: row.key, sections: row.sections }]));
      }
      folded.set(turn.itemId, details);
      turn.activities.forEach(entry => hidden.add(entry.item.itemId));
    }
    turn = undefined;
  };
  for (const entry of items) {
    const item = entry.item;
    const scope = item.turnScope?.turnItemId ?? (item.body.kind === 'turn' ? item.itemId : '');
    if (userMessage(entry)) {
      finish();
      if (mail.has(item.itemId)) {
        turn = { itemId: item.itemId, turn: scope, activities: [], silent: false, spoke: false };
      }
      continue;
    }
    if (!turn) {
      continue;
    }
    if (scope && turn.turn && scope !== turn.turn) {
      finish();
      continue;
    }
    turn.turn = scope || turn.turn;
    const silent = silentBotReply(item.body);
    if (silent) {
      turn.silent = true;
    }
    if (item.body.role === 'assistant' && entry.sections.some(section =>
      section.kind === 'attachment' || (!silent && section.kind === 'markdown'))) {
      turn.spoke = true;
    }
    if (entry.sections.length && entry.sections.every(activitySection) && (!turn.silent || !!scope)) {
      turn.activities.push(entry);
    }
  }
  finish();
  return { mail, folded, hidden };
}

export function transcriptRows(items: TranscriptItem[], botChat: boolean = false): TranscriptMessage[] {
  const rows: TranscriptMessage[] = [];
  const collaboration = botChat ? botMailProjection(items) : undefined;
  let previous = '';
  let run: ActivityEntry[] = [];
  let runTurn = '';
  let last: ActivityEntry | undefined;
  const awaiting = new Map<string, ActivityEntry>();
  let unnamed: ActivityEntry[] = [];
  let unnamedResult = 0;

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
  };

  for (const entry of items) {
    const item = entry.item;
    const mail = collaboration?.mail.get(item.itemId);
    if (mail) {
      flush();
      rows.push({ key: JSON.stringify(['mail', item.itemId]), role: '', sections: [], mail,
        gap: transcriptGap(previous, 'mail'), activities: collaboration?.folded.get(item.itemId) });
      previous = 'mail';
      continue;
    }
    if (collaboration?.hidden.has(item.itemId)) {
      continue;
    }
    const silent = botChat && silentBotReply(item.body);
    const turn = item.turnScope?.turnItemId ?? '';
    if (item.body.kind === 'turn' || (turn && runTurn && turn !== runTurn)) {
      flush();
    }
    let prose: ChatSection[] = [];
    let proseStart = 0;
    const publishProse = (): void => {
      if (prose.length) {
        rows.push({ key: JSON.stringify(['message', item.itemId, proseStart]), role: item.body.role ?? '',
          sections: prose, gap: transcriptGap(previous, prose[0].kind) });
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
  }
  flush();
  return rows;
}
