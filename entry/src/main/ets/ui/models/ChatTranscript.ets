import type { ChatItem } from '../../rpc/RuntimeRpc';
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
    activities.length === updated.length && activities.every((row, index) =>
      row.key === updated[index].key && sameSections(row.sections, updated[index].sections));
}

export function transcriptRows(items: TranscriptItem[]): TranscriptMessage[] {
  const rows: TranscriptMessage[] = [];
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
