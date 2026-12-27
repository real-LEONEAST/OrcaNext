import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

// Local display preference only. Read through on each change so other page instances keep their changes.
export class ClosedGroupThreadsStore {
  private readonly prefs: preferences.Preferences;

  constructor(context: common.UIAbilityContext) {
    this.prefs = preferences.getPreferencesSync(context, { name: 'closed_group_threads' });
  }

  read(hostId: string, groupId: string): string[] {
    try {
      const raw = this.prefs.getSync(JSON.stringify([hostId, groupId]), '[]');
      if (typeof raw !== 'string') return [];
      const ids = JSON.parse(raw) as string[];
      return Array.isArray(ids) ? ids.filter(id => typeof id === 'string' && !!id) : [];
    } catch {
      return [];
    }
  }

  setClosed(hostId: string, groupId: string, threadId: string, closed: boolean, failed: () => void): string[] {
    if (!hostId || !groupId || !threadId) return this.read(hostId, groupId);
    const ids = this.read(hostId, groupId).filter(id => id !== threadId);
    if (closed) ids.push(threadId);
    try {
      this.prefs.putSync(JSON.stringify([hostId, groupId]), JSON.stringify(ids));
      this.prefs.flush().catch(failed);
      return ids;
    } catch {
      failed();
      return this.read(hostId, groupId);
    }
  }
}
