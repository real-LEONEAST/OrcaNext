import type { FilePreview } from './WorkspaceRpc';
import { HostSession } from '../session/HostSession';
import { fromBase64, toBase64, utf8 } from '../protocol/Bytes';
import { RpcConnection, RpcError } from './RpcConnection';

interface Target { worktree: string; relativePath: string }
interface Owned { worktree: string; expectedExecutionHostId: string }
interface Create extends Owned { relativePath: string }
interface DeleteTarget extends Create { recursive: boolean }
interface Rename extends Owned { oldRelativePath: string; newRelativePath: string }
interface Copy extends Owned { sourceRelativePath: string; destinationRelativePath: string }
interface Condition { expectedSignature: string; requireLosslessUtf8: boolean }
interface Save extends Create { content: string; diskPrecondition: Condition }
interface Begin extends Create { totalBytes: number }
interface Ticket { saveId: string }
interface Chunk extends Ticket { offset: number; contentBase64: string }
interface ReadChunk extends Target { offset: number; length: number }
interface DataChunk { bytesRead: number; contentBase64: string; eof: boolean }
interface Metadata { size: number; mtime: number; ctime?: number; isDirectory: boolean }
interface Receipt { ok?: boolean; diskConflict?: string }
const CHUNK = 384 * 1024;

export function fileCapability(caps: string[], action: string): boolean {
  if (!caps.includes('files.mutation-ownership.v1')) return false;
  if (action === 'edit') return caps.includes('files.mobile-write-if-unchanged.v1') &&
    caps.includes('files.write.identical-noop.v1');
  if (action === 'upload') return caps.includes('files.upload.staged.v1');
  return caps.includes('files.mobile-explorer-mutations.v1');
}

export function editablePreview(file: FilePreview): boolean {
  return !file.truncated && !file.isBinary && !file.isImage && typeof file.content === 'string' &&
    file.content.length <= 120000 && !/[\x00\ufffd]/.test(file.content);
}

export function nameCollision(error: Error): boolean {
  return error instanceof RpcError && error.remote &&
    /already exists|EEXIST|file_exists/i.test(error.code + ' ' + error.message);
}

// Only a definite refusal permits reusing a mutation form. An unanswered delete may already have succeeded.
export function requiresReselection(action: string, error: Error): boolean {
  if (action === 'delete') return true;
  if (action === 'edit' || action === 'share' || nameCollision(error)) return false;
  return !(error instanceof RpcError && error.code === 'invalid_path');
}

export function validEntry(name: string, directory: boolean, link?: boolean): boolean {
  return typeof name === 'string' && !!name && name !== '.' && name !== '..' &&
    !/[\x00-\x1f\x7f\\/:]/.test(name) && typeof directory === 'boolean' &&
    (link === undefined || typeof link === 'boolean');
}

export function safeFileName(name: string): boolean {
  return typeof name === 'string' && !!name && name.length <= 255 && name.trim() === name && !name.endsWith('.') &&
    !/[\x00-\x1f\x7f\\/:*?"<>|\u202a-\u202e\u2066-\u2069]/.test(name) &&
    !/^(?:\.git|git~1|(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]) *(?:\..*)?)$/i.test(name);
}

export function safeFilePath(path: string): boolean {
  return path.length <= 4096 && path.split('/').every(part => safeFileName(part));
}

export function copyName(name: string): string {
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(0, dot) + ' copy' + name.slice(dot) : name + ' copy';
}

// android-v0.0.78 shared/file-write/disk-baseline-signature, hashing UTF-16 units after UTF-8 round trip.
export function diskSignature(text: string): string {
  const value = text.replace(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g, '\ufffd');
  let a = 2166136261;
  let b = 84696351;
  for (let i = 0; i < value.length; i++) {
    const unit = value.charCodeAt(i);
    a = Math.imul(a ^ unit, 16777619);
    b = Math.imul(b ^ unit, 1099511627);
  }
  return (a >>> 0).toString(16) + '-' + (b >>> 0).toString(16) + '-' + value.length.toString(16);
}

function fail(code: string): never {
  throw new RpcError(code, code);
}

export class FileOperations {
  private readonly connection: RpcConnection;
  private readonly session: HostSession;
  private readonly worktree: string;
  private readonly epoch: number;
  private readonly caps: string[];
  private readonly active: () => boolean;

  constructor(session: HostSession, worktree: string, epoch: number, caps: string[], active: () => boolean) {
    this.connection = session.rpcAtEpoch(epoch);
    this.session = session;
    this.worktree = worktree;
    this.epoch = epoch;
    this.caps = caps;
    this.active = active;
  }

  private check(): void {
    if (!this.active() || this.session.rpcAtEpoch(this.epoch) !== this.connection) fail('disconnected');
  }

  private validate(action: string, path: string): void {
    this.check();
    if (!/^id:.+/.test(this.worktree) || !safeFilePath(path)) fail('invalid_path');
    if (action !== 'share' && !fileCapability(this.caps, action)) fail('method_not_found');
  }

  private async send(method: string, params: Object): Promise<void> {
    this.check();
    const result = await this.connection.call(method, params, 60000) as Receipt;
    if (result?.ok !== true) fail('refused');
    this.check();
  }

  async mutate(action: string, folder: string, name: string, source: string, directory: boolean): Promise<void> {
    const parent = folder ? folder + '/' : '';
    if (!safeFileName(name)) fail('invalid_path');
    const relativePath = parent + name;
    this.validate(action, relativePath);
    const worktree = this.worktree;
    const expectedExecutionHostId = 'local';
    if (action === 'file' || action === 'folder') {
      const create: Create = { worktree, expectedExecutionHostId, relativePath };
      return this.send(action === 'file' ? 'files.createFile' : 'files.createDir', create);
    }
    if (!safeFileName(source)) fail('invalid_path');
    const original = parent + source;
    this.validate(action, original);
    if (action === 'delete' && source === name && typeof directory === 'boolean') {
      const remove: DeleteTarget = { worktree, expectedExecutionHostId, relativePath, recursive: directory };
      return this.send('files.delete', remove);
    }
    if (original === relativePath) fail('invalid_path');
    if (action === 'rename') {
      const rename: Rename = { worktree, expectedExecutionHostId, oldRelativePath: original, newRelativePath: relativePath };
      return this.send('files.rename', rename);
    }
    if (action === 'copy' && !directory) {
      const copy: Copy = { worktree, expectedExecutionHostId, sourceRelativePath: original, destinationRelativePath: relativePath };
      return this.send('files.copy', copy);
    }
    fail('invalid_path');
  }

  async save(relativePath: string, baseline: string, content: string): Promise<void> {
    this.validate('edit', relativePath);
    if (baseline === content) return;
    if (utf8(content).length > 512 * 1024) fail('too_large');
    const params: Save = { worktree: this.worktree, expectedExecutionHostId: 'local', relativePath, content,
      diskPrecondition: { expectedSignature: diskSignature(baseline), requireLosslessUtf8: true } };
    const result = await this.connection.call('files.writeIfUnchanged', params, 30000) as Receipt;
    this.check();
    if (result?.ok !== true || result.diskConflict !== undefined) {
      if (result?.ok === false && ['changed', 'missing', 'not-utf8'].includes(result.diskConflict ?? '')) {
        fail(result.diskConflict!);
      }
      fail('protocol');
    }
  }

  async upload(relativePath: string, totalBytes: number, read: (length: number) => Promise<Uint8Array>,
    progress: (sent: number) => void): Promise<void> {
    this.validate('upload', relativePath);
    if (!Number.isSafeInteger(totalBytes) || totalBytes < 0 || totalBytes > 50 * 1024 * 1024) fail('too_large');
    const begin: Begin = { worktree: this.worktree, expectedExecutionHostId: 'local', relativePath, totalBytes };
    const reply = await this.connection.call('files.uploadBegin', begin) as Ticket;
    if (typeof reply?.saveId !== 'string' || !reply.saveId) fail('protocol');
    const ticket: Ticket = { saveId: reply.saveId };
    try {
      let offset = 0;
      while (offset < totalBytes) {
        this.check();
        const length = Math.min(CHUNK, totalBytes - offset);
        const bytes = await read(length);
        if (!bytes.length || bytes.length > length) fail('source_changed');
        const part: Chunk = { saveId: ticket.saveId, offset, contentBase64: toBase64(bytes) };
        await this.send('files.saveChunk', part);
        offset += bytes.length;
        progress(offset);
      }
      this.check();
      if ((await read(1)).length) fail('source_changed');
      await this.send('files.uploadCommit', ticket);
    } catch (error) {
      if (this.session.connectionEpoch === this.epoch) {
        this.connection.call('files.saveAbort', ticket).catch(() => undefined);
      }
      throw error as Error;
    }
  }

  async download(relativePath: string, append: (bytes: Uint8Array) => Promise<void>): Promise<void> {
    this.validate('share', relativePath);
    const target: Target = { worktree: this.worktree, relativePath };
    const stat = await this.connection.call('files.stat', target) as Metadata;
    if (stat?.isDirectory !== false || !Number.isSafeInteger(stat.size) || stat.size < 0 ||
      !Number.isFinite(stat.mtime)) fail('protocol');
    if (stat.size > 256 * 1024 * 1024) fail('too_large');
    let offset = 0;
    while (offset < stat.size) {
      this.check();
      const params: ReadChunk = { worktree: this.worktree, relativePath, offset, length: Math.min(CHUNK, stat.size - offset) };
      const chunk = await this.connection.call('files.readChunk', params, 30000) as DataChunk;
      this.check();
      if (!chunk?.bytesRead || chunk.bytesRead > params.length || chunk.contentBase64.length > CHUNK * 4 / 3) fail('protocol');
      const bytes = fromBase64(chunk.contentBase64);
      offset += bytes.length;
      if (bytes.length !== chunk.bytesRead || typeof chunk.eof !== 'boolean' || (chunk.eof && offset !== stat.size)) fail('source_changed');
      await append(bytes);
    }
    this.check();
    const end = await this.connection.call('files.stat', target) as Metadata;
    this.check();
    if (end.size !== stat.size || end.mtime !== stat.mtime || end.ctime !== stat.ctime || end.isDirectory !== false) {
      fail('source_changed');
    }
  }
}
