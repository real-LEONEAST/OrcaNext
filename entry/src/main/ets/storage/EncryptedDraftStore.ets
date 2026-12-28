import type { ChatDraft } from '../ui/models/DetailState';
import { DRAFT_AGE_MS, DRAFT_TOTAL_BYTES, WRITE_DELAY_MS } from './CachePolicy';
import { digest, SealedDirectory } from './EncryptedSnapshotCache';

interface DraftRecord {
  version: number;
  savedAt: number;
  text: string;
  caret: number;
}

interface DraftChange {
  draft: ChatDraft;
  record: DraftRecord;
  writing: boolean;
}

export class EncryptedDraftStore {
  private readonly files: SealedDirectory;
  private readonly dirty = new Map<string, DraftChange>();
  private timer = -1;

  constructor(filesDir: string) {
    this.files = new SealedDirectory(filesDir ? filesDir + '/orca-drafts-v1' : '', true);
    // Restart recovery reads opaque filenames only. Never decrypt other drafts.
    if (filesDir) this.files.run(async () => {
      for (const marker of await this.files.draftBarriers()) {
        await this.purge(marker.replace('-x2-', '-d1-')).catch(() => {});
      }
    }).catch(() => {});
  }

  private name(host: string, scope: string, session: string): string {
    return digest(host) + '-d1-' + digest(scope) + '-' + digest(session);
  }

  private purge(name: string): Promise<void> {
    return this.files.retireFiles(name.replace('-d1-', '-x2-'), [name], () => this.files.remove(name));
  }

  private async recover(name: string): Promise<void> {
    if (await this.files.blocked(name.replace('-d1-', '-x2-'))) await this.purge(name);
  }

  retryRemoval(host: string, scope: string, session: string): Promise<void> {
    return this.files.run(() => this.recover(this.name(host, scope, session)));
  }

  bind(host: string, scope: string, session: string, draft: ChatDraft): void {
    if (!host || !scope || !session || draft.retired) return;
    const name = this.name(host, scope, session);
    draft.onEdit = () => {
      if (draft.retired) return;
      const record: DraftRecord = { version: 1, savedAt: Date.now(), text: draft.text, caret: draft.caret };
      this.dirty.set(name, { draft, record, writing: false });
      if (!record.text) this.flush();
      else if (this.timer === -1) this.timer = setTimeout(() => this.flush(), WRITE_DELAY_MS);
    };
    draft.retryStorage = (): Promise<void> => {
      if (draft.retired) return Promise.resolve();
      if (draft.version || this.dirty.has(name)) return this.flush();
      this.bind(host, scope, session, draft);
      return draft.loading!;
    };
    draft.loading = this.files.run(async () => {
      if (draft.retired || draft.version) return;
      await this.recover(name);
      if (draft.retired || draft.version) return;
      const text = await this.files.read(name, DRAFT_TOTAL_BYTES);
      if (draft.retired || draft.version || draft.text) return;
      if (!text) {
        draft.storageResult(false);
        return;
      }
      const data = JSON.parse(text) as DraftRecord;
      const age = Date.now() - data.savedAt;
      if (data.version !== 1 || !Number.isSafeInteger(data.savedAt) || age < 0 ||
        typeof data.text !== 'string' || !Number.isSafeInteger(data.caret) || data.caret < 0 ||
        data.caret > data.text.length) throw new Error('Invalid draft');
      draft.storageResult(false);
      if (age >= DRAFT_AGE_MS) {
        await this.files.remove(name);
        return;
      }
      draft.restore(data.text, data.caret);
    }).catch(() => {
      if (!draft.retired && !draft.version) draft.storageResult(true);
    });
  }

  flush(): Promise<void> {
    clearTimeout(this.timer);
    this.timer = -1;
    this.files.retryRemovals();
    // Process clears and smaller replacements first so they can free budget for other edits.
    const changes = Array.from(this.dirty.entries()).sort((a, b) => a[1].record.text.length - b[1].record.text.length);
    changes.forEach(pair => {
      const name = pair[0];
      const change = pair[1];
      if (change.writing) return;
      change.writing = true;
      const draft = change.draft;
      const current = (): boolean => this.dirty.get(name) === change && !draft.retired;
      this.files.run(async () => {
        if (!current()) return;
        await this.recover(name);
        if (!current()) return;
        if (!change.record.text) await this.files.remove(name);
        else if (!await this.files.replace(name, JSON.stringify(change.record), DRAFT_TOTAL_BYTES, current)) {
          throw new Error('Draft not saved');
        }
        if (!current()) return;
        this.dirty.delete(name);
        draft.saved = true;
        draft.storageResult(false);
        draft.onStored?.();
      }).catch(() => {
        change.writing = false;
        if (current()) draft.storageResult(true);
      });
    });
    return this.files.run(async () => {});
  }

  remove(host: string, scope: string, session: string): Promise<void> {
    const name = this.name(host, scope, session);
    this.dirty.delete(name);
    return this.files.run(() => this.purge(name));
  }

  forget(host: string): Promise<void> {
    const prefix = digest(host) + '-';
    this.dirty.forEach((_change, name) => {
      if (name.startsWith(prefix)) this.dirty.delete(name);
    });
    return this.files.run(() => this.files.clear(prefix));
  }
}
