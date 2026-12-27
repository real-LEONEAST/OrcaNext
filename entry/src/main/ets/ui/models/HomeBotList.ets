import type { HomeBotHost, HomeBotRow } from '../../app/HomeBots';
import type { BotGroup } from '../../rpc/BotGroupsRpc';
import type { BotConversation } from '../../rpc/RuntimeRpc';
import { GroupPortrait, groupPortrait } from './BotGroupPresentation';
import { homeFolded, homePinKey, HomePinKind, HomePinState, PINNED_SECTION } from '../../storage/HomeBotPins';

export interface HomeListItem {
  key: string;
  kind: HomePinKind;
  hostId: string;
  hostName: string;
  id: string;
  name: string;
  row?: HomeBotRow;
  portrait?: GroupPortrait;
  matchingChats?: BotConversation[];
  nested: boolean;
  folded: boolean;
  needsYouCount: number;
}

export interface HomeListOptions {
  chatMatches?: Record<string, BotConversation[]>;
  query?: string;
  preview?: boolean;
  needsOnly?: boolean;
  showPaused?: boolean;
}

export interface HomeListView {
  pinned: HomeListItem[];
  pinnedCount: number;
  pinnedFolded: boolean;
  pinnedNeeds: number;
  ordinary: HomeListItem[];
}

class Entry {
  readonly item: HomeListItem;
  readonly children: Entry[] = [];
  readonly members = new Set<string>();

  constructor(hostId: string, hostName: string, kind: HomePinKind, id: string, name: string, row?: HomeBotRow) {
    this.item = { key: homePinKey(hostId, kind, id), hostId, hostName, kind, id, name, row,
      nested: false, folded: false, needsYouCount: 0 };
  }
}

function memberKey(hostId: string, id: string): string {
  return JSON.stringify([hostId, id]);
}

// bots.list here is the paired computer's local catalog. There is no route
// information for remote execution hosts, so never match a member by suffix.
function placements(hosts: HomeBotHost[], entries: Map<string, Entry>, pins: HomePinState): Map<string, Entry> {
  const claimed = new Map<string, Entry>();
  const ambiguous = new Set<string>();
  for (const host of hosts) {
    for (const folder of host.folders) {
      const entry = new Entry(host.hostId, host.hostName, 'folder', folder.id, folder.name);
      entry.item.folded = homeFolded(pins, entry.item.key, folder.folded);
      for (const key of folder.keys) {
        const slash = key.lastIndexOf('/');
        if (slash < 0 || key.slice(0, slash) !== 'local' || slash === key.length - 1) {
          continue;
        }
        const id = key.slice(slash + 1);
        const member = memberKey(host.hostId, id);
        const sharedId = entries.has(homePinKey(host.hostId, 'bot', id)) && entries.has(homePinKey(host.hostId, 'group', id));
        if (sharedId || (claimed.has(member) && claimed.get(member) !== entry)) {
          ambiguous.add(member);
        }
        claimed.set(member, entry);
      }
    }
  }
  ambiguous.forEach(key => claimed.delete(key));
  return claimed;
}

function total(keys: Set<string>, counts: Map<string, number>): number {
  let sum = 0;
  keys.forEach(key => sum += counts.get(key) ?? 0);
  return sum;
}

function visible(entries: Entry[], term: string): HomeListItem[] {
  const result: HomeListItem[] = [];
  const matches = (entry: Entry): boolean => !!entry.item.matchingChats?.length ||
    entry.item.name.toLowerCase().includes(term) || entry.item.hostName.toLowerCase().includes(term);
  for (const entry of entries) {
    const match = !term || matches(entry);
    const children = match ? entry.children : entry.children.filter(matches);
    if (!match && !children.length) {
      continue;
    }
    if (term) {
      entry.item.folded = false;
    }
    result.push(entry.item);
    if (!entry.item.folded) {
      children.forEach(child => result.push(child.item));
    }
  }
  return result;
}

export function homeBotList(rows: HomeBotRow[], hosts: HomeBotHost[], pins: HomePinState,
  options: HomeListOptions = {}): HomeListView {
  const entries = new Map<string, Entry>();
  const counts = new Map<string, number>();
  const pinnedKeys = new Set(pins.keys);
  for (const row of rows) {
    const entry = new Entry(row.hostId, row.hostName, 'bot', row.bot.id, row.bot.name, row);
    if (options.query?.trim() && options.chatMatches?.[row.key]?.length) {
      entry.item.matchingChats = options.chatMatches[row.key];
    }
    entries.set(entry.item.key, entry);
    if (options.showPaused !== false || !row.bot.paused) {
      counts.set(entry.item.key, row.needsYouCount);
      entry.members.add(entry.item.key);
    }
  }
  for (const host of hosts) {
    const bots = rows.filter(row => row.hostId === host.hostId).map(row => row.bot);
    for (const group of host.groups) {
      const entry = new Entry(host.hostId, host.hostName, 'group', group.id, group.name);
      entry.item.portrait = groupPortrait(host.hostId, group, bots);
      for (const member of group.members) {
        const key = homePinKey(host.hostId, 'bot', member?.botId);
        if (counts.has(key) && !pinnedKeys.has(key)) {
          entry.members.add(key);
        }
      }
      entries.set(entry.item.key, entry);
    }
  }

  // Group the complete ranked catalog first. A folder occupies its first
  // member's position, regardless of how many children are visible.
  const folders = placements(hosts, entries, pins);
  const roots = new Map<string, Entry>();
  entries.forEach(entry => {
    const item = entry.item;
    item.needsYouCount = total(entry.members, counts);
    if ((item.kind === 'bot' && !counts.has(item.key)) || (options.needsOnly && !item.needsYouCount)) {
      return;
    }
    const folder = folders.get(memberKey(item.hostId, item.id));
    if (!folder || pinnedKeys.has(item.key)) {
      roots.set(item.key, entry);
      return;
    }
    item.nested = true;
    folder.children.push(entry);
    entry.members.forEach(key => folder.members.add(key));
    roots.set(folder.item.key, folder);
  });

  const ordinary: Entry[] = [];
  roots.forEach(entry => {
    if (entry.item.kind === 'folder') {
      entry.item.needsYouCount = total(entry.members, counts);
    }
    if (!pinnedKeys.has(entry.item.key)) {
      ordinary.push(entry);
    }
  });
  const pinned: Entry[] = [];
  const members = new Set<string>();
  pinnedKeys.forEach(key => {
    const entry = roots.get(key);
    if (entry) {
      pinned.push(entry);
      entry.members.forEach(member => members.add(member));
    }
  });

  const term = options.query?.trim().toLowerCase() ?? '';
  const folded = !term && homeFolded(pins, PINNED_SECTION);
  return {
    pinned: folded ? [] : visible(pinned, term),
    pinnedCount: pinned.length,
    pinnedFolded: folded,
    pinnedNeeds: total(members, counts),
    ordinary: visible(options.preview && !term ? ordinary.slice(0, 3) : ordinary, term)
  };
}

// A route can be resolved after a refresh. Going back to the list must not
// immediately navigate to the same group again.
export class InitialGroup {
  private picked = false;

  take(groups: BotGroup[], initialGroupId: string): BotGroup | undefined {
    if (this.picked || !initialGroupId) {
      return undefined;
    }
    const match = groups.find(group => group.id === initialGroupId);
    if (match) {
      this.picked = true;
    }
    return match;
  }
}
