import { BotGroup, GroupMember, GroupMessage, GroupPage, GroupRemoteMember, groupWriteIssue } from '../../rpc/BotGroupsRpc';
import type { DesktopBot } from '../../rpc/RuntimeRpc';

export type GroupEntryMode = 'list' | 'room' | 'create';

export interface GroupPortrait {
  version: string;
  members: DesktopBot[];
}

export function groupMemberVersion(group: BotGroup): string {
  const local = group.members.map(member => JSON.stringify([member?.botId, member?.sessionId])).sort();
  const remote = (Array.isArray(group.remoteMembers) ? group.remoteMembers : []).map(member =>
    JSON.stringify([member?.environmentId, member?.botId, member?.chatSessionId])).sort();
  return JSON.stringify([group.id, local, remote]);
}

export function memberBot(id: string, bots: DesktopBot[], fallback: string = '?'): DesktopBot {
  const matches = id ? bots.filter(bot => bot.id === id) : [];
  return matches.length === 1 ? matches[0] : { id: id ?? '', name: fallback };
}

// bots is the catalog of this host alone. Remote ids are not in that namespace.
export function groupPortrait(hostId: string, group: BotGroup, bots: DesktopBot[]): GroupPortrait {
  const members = selectedBots(group.members.map(member => member?.botId), bots,
    Array.isArray(group.remoteMembers) ? group.remoteMembers : []);
  const appearance = members.map(bot =>
    JSON.stringify([bot.id, bot.name, bot.avatar, bot.avatarColor, bot.avatarOutfit]));
  return { members, version: JSON.stringify([hostId, groupMemberVersion(group), group.revision, group.name, appearance]) };
}

export function selectedBots(ids: string[], bots: DesktopBot[], remote: GroupRemoteMember[]): DesktopBot[] {
  const members = ids.map(id => memberBot(id, bots));
  for (const member of remote) {
    members.push({ id: JSON.stringify(['remote', member?.environmentId, member?.botId]), name: member?.name || '?' });
  }
  return members;
}

export function groupNameSuggestion(ids: string[], bots: DesktopBot[]): string {
  let name = '';
  for (const id of ids) {
    const next = memberBot(id, bots, '').name.trim();
    if (!next) {
      continue;
    }
    const candidate = name ? name + ' · ' + next : next;
    if (candidate.length > 64) {
      break;
    }
    name = candidate;
  }
  return name;
}

export function groupEditIssue(name: string, ids: string[], bots: DesktopBot[], group?: BotGroup): string {
  const original = group?.members.map(member => member?.botId) ?? [];
  const available = new Set(bots.map(bot => bot.id));
  if (available.size !== bots.length || bots.some(bot => !bot.id?.trim()) ||
    original.some(id => !available.has(id)) || new Set(original).size !== original.length ||
    ids.some(id => !available.has(id)) || (group && !Number.isSafeInteger(group.revision))) {
    return 'identity';
  }
  const issue = groupWriteIssue(name, ids, !!group);
  if (issue) {
    return issue;
  }
  return group && group.name.trim() === name.trim() && original.length === ids.length &&
    original.every(id => ids.includes(id)) ? 'unchanged' : '';
}

export function toggleGroupMember(ids: string[], id: string, original: GroupMember[]): string[] {
  if (ids.includes(id)) {
    return ids.filter(member => member !== id);
  }
  if (ids.length >= 32) {
    return ids;
  }
  const selected = [...ids, id];
  const old = original.map(member => member.botId);
  return old.filter(member => selected.includes(member)).concat(selected.filter(member => !old.includes(member)));
}

export interface TopicChoice {
  id: string;
  name: string;
  suffix: string;
}

export function topicChoices(group: BotGroup, main: string, untitled: string): TopicChoice[] {
  const rows: TopicChoice[] = [{ id: '', name: main, suffix: '' }];
  for (const topic of group.threads ?? []) {
    if (topic.id && !rows.some(row => row.id === topic.id)) {
      rows.push({ id: topic.id, name: topic.title?.trim() || untitled, suffix: '' });
    }
  }
  rows.forEach((row, index) => {
    if (index && rows.some(other => other.id !== row.id && other.name === row.name)) {
      row.suffix = '#' + index;
    }
  });
  return rows;
}

export interface GroupWindow {
  messages: GroupMessage[];
  hasEarlier: boolean;
  reload: boolean;
}

function contiguousStart(rows: GroupMessage[]): number {
  for (let index = rows.length - 1; index > 0; index--) {
    if (rows[index - 1].sequence + 1 !== rows[index].sequence) {
      return index;
    }
  }
  return 0;
}

export function mergeGroupWindow(group: BotGroup, current: GroupMessage[], hasEarlier: boolean, page: GroupPage,
  before?: number): GroupWindow {
  const recent = page.messages.slice().sort((a, b) => a.sequence - b.sequence);
  const start = contiguousStart(recent);
  const reset: GroupWindow = { messages: recent.slice(start), hasEarlier: start > 0 || page.hasEarlier, reload: false };
  const gap = start > 0 || contiguousStart(current) > 0;
  const changed = groupMemberVersion(group) !== groupMemberVersion(page.group);
  if (before !== undefined) {
    // An earlier page cannot replace the latest view or introduce a gap in its middle.
    if (gap || changed || before !== current[0]?.sequence || recent.some(row => row.sequence >= before) ||
      (recent.length ? recent[recent.length - 1].sequence + 1 !== before : page.hasEarlier) ||
      recent.some(row => current.some(existing => existing.id === row.id))) {
      return { messages: [], hasEarlier: false, reload: true };
    }
    return { messages: recent.concat(current), hasEarlier: page.hasEarlier, reload: false };
  }
  if (gap || changed || !current.length || !recent.length || !page.hasEarlier) {
    return reset;
  }
  const boundary = recent[0];
  const overlap = current.findIndex(row => row.sequence === boundary.sequence);
  if (overlap < 0 && current[current.length - 1].sequence + 1 !== boundary.sequence) {
    return reset;
  }
  if (overlap >= 0 && current.slice(overlap).some((row, index) =>
    recent[index]?.id !== row.id || recent[index]?.sequence !== row.sequence)) {
    return reset;
  }
  const prefix = current.slice(0, overlap < 0 ? current.length : overlap);
  const ids = new Set(recent.map(row => row.id));
  if (!prefix.length || prefix.some(row => ids.has(row.id))) {
    return reset;
  }
  return { messages: prefix.concat(recent), hasEarlier, reload: false };
}

export function sameGroupMessage(left: GroupMessage, right: GroupMessage): boolean {
  if (left === right) {
    return true;
  }
  return left.id === right.id && left.sequence === right.sequence && left.text === right.text &&
    left.author.kind === right.author.kind && left.author.id === right.author.id && left.author.name === right.author.name &&
    left.turns?.length === right.turns?.length && (left.turns ?? []).every((turn, index) => {
      const next = right.turns[index];
      return turn.botId === next.botId && turn.botName === next.botName && turn.reply === next.reply &&
        turn.error === next.error && turn.revoked === next.revoked;
    }) && left.remoteAsks?.length === right.remoteAsks?.length && (left.remoteAsks ?? []).every((ask, index) => {
      const next = right.remoteAsks![index];
      return ask.name === next.name && ask.computer === next.computer && ask.state === next.state &&
        ask.stopped === next.stopped && ask.reply?.kind === next.reply?.kind && ask.reply?.text === next.reply?.text;
    }) && left.images?.length === right.images?.length && (left.images ?? []).every((image, index) => {
      const next = right.images![index];
      return image.path === next.path && image.name === next.name && image.bytes === next.bytes;
    });
}
