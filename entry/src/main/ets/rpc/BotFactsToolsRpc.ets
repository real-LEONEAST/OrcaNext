import type { HostSession } from '../session/HostSession';
import { botFolderWorktreeTarget } from './BotRpc';
import { RpcError } from './RpcConnection';

export interface BotMemoryDocument {
  content: string;
  truncated: boolean;
  byteLength?: number;
  missing?: boolean;
}

export interface BotMemoryAddReply {
  alreadyInMemory: boolean;
}

export interface BotMemoryForgetReply {
  forgot: boolean;
}

export interface BotToolSignIn {
  state: string;
  limited?: boolean;
  problem?: string;
}

export interface BotToolEntry {
  name: string;
  detail: string;
  remote: boolean;
  signIn?: BotToolSignIn;
  keyMissing?: boolean;
}

export interface BotInheritedTool {
  name: string;
  plugin?: boolean;
}

export interface BotToolsListReply {
  agent: string;
  own: BotToolEntry[];
  inherited: BotInheritedTool[];
  hostMcpServers?: boolean;
  hostMcpWorkspaceKey?: string;
}

export interface BotToolProblem {
  kind: string;
  detail?: string;
  reason?: string;
}

export interface BotToolsProblemsReply {
  problems: Record<string, BotToolProblem>;
}

export type BotToolCheckScope = 'all' | 'remote';

export type BotFactsErrorKind = 'legacy' | 'permission' | 'conflict' | 'no_fact' | 'disconnected' | 'timeout' | 'other';

interface FilesReadParams {
  worktree: string;
  relativePath: string;
}

interface FilesReadRaw {
  content?: string;
  truncated?: boolean;
  byteLength?: number;
}

interface MemoryEditParams {
  botId: string;
  text: string;
  fact?: string;
}

interface MemoryAddParams {
  botId: string;
  text: string;
}

interface MemoryAddRaw {
  alreadyInMemory?: boolean;
}

interface MemoryForgetParams {
  botId: string;
  fact: string;
}

interface MemoryForgetRaw {
  forgot?: boolean;
}

interface BotOnlyParams {
  botId: string;
}

interface ToolsProblemsParams {
  botId: string;
  scope: BotToolCheckScope;
}

interface RawSignIn {
  state?: string;
  limited?: boolean;
  problem?: string;
}

interface RawTool {
  name?: string;
  detail?: string;
  remote?: boolean;
  signIn?: RawSignIn;
  keyMissing?: boolean;
}

interface RawInheritedTool {
  name?: string;
  plugin?: boolean;
}

interface RawToolsList {
  agent?: string;
  own?: RawTool[];
  inherited?: RawInheritedTool[];
  hostMcpServers?: boolean;
  hostMcpWorkspaceKey?: string;
}

interface RawToolProblem {
  kind?: string;
  detail?: string;
  reason?: string;
}

interface RawToolsProblems {
  problems?: Record<string, RawToolProblem>;
}

const LEGACY_CODES: string[] = ['method_not_found', 'method_not_supported', 'unknown_method', 'capability_missing', 'unsupported'];
const PERMISSION_CODES: string[] = ['forbidden', 'permission_denied'];
const DISCONNECTED_CODES: string[] = ['disconnected', 'connect', 'connect_timeout'];
const TIMEOUT_CODES: string[] = ['timeout', 'handshake_timeout'];

export function classifyBotFactsError(error: Error): BotFactsErrorKind {
  const code = error instanceof RpcError ? error.code.toLowerCase() : '';
  const message = error instanceof Error ? error.message : '';
  if (LEGACY_CODES.includes(code)) {
    return 'legacy';
  }
  if (PERMISSION_CODES.includes(code)) {
    return 'permission';
  }
  if (message.includes('That memory changed meanwhile') || message.includes('memory changed meanwhile')) {
    return 'conflict';
  }
  if (code === 'bot_memory_no_fact' || message.includes('bot_memory_no_fact') || message.includes('Missing text')) {
    return 'no_fact';
  }
  if (DISCONNECTED_CODES.includes(code) || /connection (?:is )?(?:closed|unavailable)|in-flight delivery is unknown/i.test(message)) {
    return 'disconnected';
  }
  if (TIMEOUT_CODES.includes(code) || /timed out/i.test(message)) {
    return 'timeout';
  }
  return 'other';
}

export function isMissingFileError(error: Error): boolean {
  if (error instanceof RpcError) {
    const code = error.code;
    if (code === 'ENOENT' || code === 'enoent' || code === 'file_not_found' || code === 'fileNotFound') {
      return true;
    }
  }
  const message = error instanceof Error ? error.message : '';
  return /\bENOENT\b|no such file|does not exist|file not found/i.test(message);
}

function requireObject(value: Object | undefined): Object {
  if (value === undefined || value === null || typeof value !== 'object') {
    throw new RpcError('protocol', 'Unexpected response from host');
  }
  return value;
}

function normalizeSignIn(raw?: RawSignIn): BotToolSignIn | undefined {
  if (!raw || typeof raw !== 'object') {
    return undefined;
  }
  const result: BotToolSignIn = { state: typeof raw.state === 'string' ? raw.state : '' };
  if (typeof raw.limited === 'boolean') {
    result.limited = raw.limited;
  }
  if (typeof raw.problem === 'string' && raw.problem.length > 0) {
    result.problem = raw.problem;
  }
  return result;
}

function normalizeOwn(raw: RawTool[] | undefined): BotToolEntry[] {
  const rows: BotToolEntry[] = [];
  if (!Array.isArray(raw)) {
    return rows;
  }
  for (const tool of raw) {
    if (!tool || typeof tool !== 'object' || typeof tool.name !== 'string' || tool.name.trim().length === 0) {
      continue;
    }
    const entry: BotToolEntry = {
      name: tool.name,
      detail: typeof tool.detail === 'string' ? tool.detail : '',
      remote: tool.remote === true
    };
    if (tool.keyMissing === true) {
      entry.keyMissing = true;
    }
    const signIn = normalizeSignIn(tool.signIn);
    if (signIn) {
      entry.signIn = signIn;
    }
    rows.push(entry);
  }
  return rows;
}

function normalizeInherited(raw: RawInheritedTool[] | undefined): BotInheritedTool[] {
  const rows: BotInheritedTool[] = [];
  if (!Array.isArray(raw)) {
    return rows;
  }
  for (const tool of raw) {
    if (!tool || typeof tool !== 'object' || typeof tool.name !== 'string' || tool.name.trim().length === 0) {
      continue;
    }
    const entry: BotInheritedTool = { name: tool.name };
    if (tool.plugin === true) {
      entry.plugin = true;
    }
    rows.push(entry);
  }
  return rows;
}

function normalizeProblems(raw: Record<string, RawToolProblem> | undefined): Record<string, BotToolProblem> {
  const result: Record<string, BotToolProblem> = {};
  if (!raw || typeof raw !== 'object') {
    return result;
  }
  for (const key of Object.keys(raw)) {
    if (!key || key.length > 512) {
      continue;
    }
    const problem = raw[key];
    if (!problem || typeof problem !== 'object' || typeof problem.kind !== 'string') {
      continue;
    }
    const entry: BotToolProblem = { kind: problem.kind };
    result[key] = entry;
  }
  return result;
}

export class BotFactsToolsRpc {
  // ArkUI copies @Prop objects. Keep the live session behind a function so it is never copied with a pane.
  private readonly call: (method: string, params: Object, timeout: number, extend?: boolean) => Promise<Object | undefined>;

  constructor(session: HostSession) {
    this.call = (method, params, timeout, extend) => session.call(method, params, timeout, extend);
  }

  async readFacts(folderWorkspaceId: string): Promise<BotMemoryDocument> {
    const worktree = botFolderWorktreeTarget(folderWorkspaceId);
    if (!worktree) {
      throw new RpcError('invalid_argument', 'A bot folder is required');
    }
    const params: FilesReadParams = { worktree, relativePath: 'MEMORY.md' };
    try {
      const reply = requireObject(await this.call('files.read', params, 30000));
      const raw = reply as FilesReadRaw;
      if (typeof raw.content !== 'string') {
        throw new RpcError('protocol', 'Unexpected memory document');
      }
      const doc: BotMemoryDocument = { content: raw.content, truncated: raw.truncated === true };
      if (typeof raw.byteLength === 'number' && Number.isFinite(raw.byteLength)) {
        doc.byteLength = raw.byteLength;
      }
      return doc;
    } catch (error) {
      const failure = error as Error;
      if (isMissingFileError(failure)) {
        const missing: BotMemoryDocument = { content: '', truncated: false, missing: true };
        return missing;
      }
      throw failure;
    }
  }

  async addFact(botId: string, text: string): Promise<BotMemoryAddReply> {
    if (typeof text !== 'string' || text.trim().length === 0) {
      throw new RpcError('invalid_argument', 'Missing text');
    }
    const params: MemoryAddParams = { botId, text };
    const reply = requireObject(await this.call('bots.memory.edit', params, 30000));
    const raw = reply as MemoryAddRaw;
    return { alreadyInMemory: raw.alreadyInMemory === true };
  }

  async editFact(botId: string, oldText: string, text: string): Promise<void> {
    if (typeof oldText !== 'string' || oldText.length === 0) {
      throw new RpcError('invalid_argument', 'A previous fact is required');
    }
    if (typeof text !== 'string' || text.trim().length === 0) {
      throw new RpcError('invalid_argument', 'Missing text');
    }
    const params: MemoryEditParams = { botId, text, fact: oldText };
    requireObject(await this.call('bots.memory.edit', params, 30000));
  }

  async forgetFact(botId: string, rawLine: string): Promise<BotMemoryForgetReply> {
    if (typeof rawLine !== 'string' || rawLine.trim().length === 0) {
      throw new RpcError('invalid_argument', 'A memory line is required');
    }
    const params: MemoryForgetParams = { botId, fact: rawLine };
    const reply = requireObject(await this.call('bots.memory.forget', params, 30000));
    const raw = reply as MemoryForgetRaw;
    return { forgot: raw.forgot === true };
  }

  async listTools(botId: string): Promise<BotToolsListReply> {
    const params: BotOnlyParams = { botId };
    const reply = requireObject(await this.call('bots.tools.list', params, 20000));
    const raw = reply as RawToolsList;
    const result: BotToolsListReply = {
      agent: typeof raw.agent === 'string' ? raw.agent : '',
      own: normalizeOwn(raw.own),
      inherited: normalizeInherited(raw.inherited)
    };
    if (typeof raw.hostMcpServers === 'boolean') {
      result.hostMcpServers = raw.hostMcpServers;
    }
    if (typeof raw.hostMcpWorkspaceKey === 'string' && raw.hostMcpWorkspaceKey.length > 0) {
      result.hostMcpWorkspaceKey = raw.hostMcpWorkspaceKey;
    }
    return result;
  }

  async checkTools(botId: string, scope: BotToolCheckScope): Promise<BotToolsProblemsReply> {
    if (scope !== 'all' && scope !== 'remote') {
      throw new RpcError('invalid_argument', 'Unsupported tool check scope');
    }
    const params: ToolsProblemsParams = { botId, scope };
    const reply = requireObject(await this.call('bots.tools.problems', params, 125000, false));
    const raw = reply as RawToolsProblems;
    return { problems: normalizeProblems(raw.problems) };
  }

  async cancelToolCheck(botId: string): Promise<void> {
    const params: BotOnlyParams = { botId };
    await this.call('bots.tools.cancelProblems', params, 15000);
  }
}
