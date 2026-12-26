import {
  BotFactsToolsRpc, BotInheritedTool, BotToolCheckScope, BotToolEntry, BotToolProblem, BotToolsListReply,
  BotToolsProblemsReply, classifyBotFactsError
} from '../../rpc/BotFactsToolsRpc';
import { t } from './Localizer';

export const HOST_MCP_CAPABILITY = 'mcp-servers.v1';

export type BotToolStatus =
  'none' | 'key-missing' | 'sign-in' | 'sign-in-lost' | 'unreachable' | 'unsupported' |
    'problem-sign-in' | 'problem-failed' | 'problem-unconfirmed' | 'unconfirmed';

export type BotToolGroup = 'own' | 'inherited';

export interface BotToolRow {
  key: string;
  name: string;
  group: BotToolGroup;
  plugin: boolean;
  origin: string;
  status: BotToolStatus;
  statusText: string;
}

export interface BotToolsView {
  agent: string;
  own: BotToolRow[];
  inherited: BotToolRow[];
  hostMcpVisible: boolean;
  hostMcpEnabled: boolean;
  hiddenComposio: number;
}

interface ParsedOrigin {
  scheme: string;
  host: string;
}

function parseHttpOrigin(text: string): ParsedOrigin | undefined {
  if (typeof text !== 'string') {
    return undefined;
  }
  const value = text.trim();
  const match = /^(https?):\/\/([^\/?#\s]+)(?:[\/?#][\s\S]*)?$/i.exec(value);
  if (!match) {
    return undefined;
  }
  let authority = match[2];
  const at = authority.lastIndexOf('@');
  if (at >= 0) {
    authority = authority.slice(at + 1);
  }
  let host = authority;
  if (host.startsWith('[')) {
    const end = host.indexOf(']');
    if (end < 0) {
      return undefined;
    }
    host = host.slice(1, end).toLowerCase();
    if (!host || !/^[0-9a-f:.]+$/i.test(host)) {
      return undefined;
    }
  } else {
    const colon = host.indexOf(':');
    if (colon >= 0) {
      host = host.slice(0, colon);
    }
    host = host.toLowerCase();
    if (!host || host.length > 253 || !/^[a-z0-9.-]+$/.test(host) ||
      host.startsWith('.') || host.endsWith('.') || host.includes('..')) {
      return undefined;
    }
  }
  const scheme = match[1].toLowerCase();
  return { scheme, host };
}

export function isComposioTool(detail: string): boolean {
  const parsed = parseHttpOrigin(detail);
  if (!parsed) {
    return false;
  }
  return parsed.host === 'composio.dev' || parsed.host.endsWith('.composio.dev');
}

export function toolOrigin(detail: string): string {
  if (typeof detail !== 'string') {
    return '';
  }
  const trimmed = detail.trim();
  if (!trimmed) {
    return '';
  }
  if (/^https?:\/\//i.test(trimmed)) {
    const parsed = parseHttpOrigin(trimmed);
    return parsed ? parsed.scheme + '://' + parsed.host : '';
  }
  let first = '';
  let quoted = false;
  const quote = trimmed.charAt(0);
  if (quote === '"' || quote === "'") {
    quoted = true;
    const end = trimmed.indexOf(quote, 1);
    first = end > 0 ? trimmed.slice(1, end) : '';
  } else {
    const space = trimmed.search(/\s/);
    first = space < 0 ? trimmed : trimmed.slice(0, space);
  }
  if (!first || first.includes('://')) {
    return '';
  }
  if (!quoted && (first.includes(':') || first.includes('='))) {
    return '';
  }
  const parts = first.split(/[\\/]/);
  const base = parts[parts.length - 1];
  if (!base || base.length > 64 || base.includes('_') || !/^[A-Za-z0-9._+-]+$/.test(base)) {
    return '';
  }
  return base;
}

export function botToolStatusText(status: BotToolStatus): string {
  switch (status) {
    case 'key-missing':
      return t('bot_tools_status_key_missing', '缺少密钥');
    case 'sign-in':
      return t('bot_tools_status_sign_in', '需要登录');
    case 'sign-in-lost':
      return t('bot_tools_status_sign_in_lost', '需要重新登录');
    case 'unreachable':
      return t('bot_tools_status_unreachable', '无法连接');
    case 'unsupported':
      return t('bot_tools_status_unsupported', '暂不支持');
    case 'problem-sign-in':
      return t('bot_tools_status_problem_sign_in', '登录需要处理');
    case 'problem-failed':
      return t('bot_tools_status_problem_failed', '启动检查失败');
    case 'problem-unconfirmed':
      return t('bot_tools_status_problem_unconfirmed', '状态未确认');
    case 'unconfirmed':
      return t('bot_tools_status_unconfirmed', '未确认');
    default:
      return '';
  }
}

function findProblem(problems: BotToolsProblemsReply | undefined, name: string): BotToolProblem | undefined {
  if (!problems || !problems.problems) {
    return undefined;
  }
  const entry: BotToolProblem | undefined = problems.problems[name];
  if (!entry || typeof entry.kind !== 'string') {
    return undefined;
  }
  return entry;
}

function ownStatus(tool: BotToolEntry, problem?: BotToolProblem): BotToolStatus {
  if (tool.keyMissing === true) {
    return 'key-missing';
  }
  const signIn = tool.signIn;
  if (signIn) {
    if (signIn.state === 'lost' || signIn.state === 'signed-out') {
      if (signIn.problem === 'unreachable') {
        return 'unreachable';
      }
      if (signIn.problem === 'unsupported') {
        return 'unsupported';
      }
      return signIn.state === 'lost' ? 'sign-in-lost' : 'sign-in';
    }
    if (signIn.state !== 'signed-in') {
      return 'unconfirmed';
    }
  }
  if (problem) {
    switch (problem.kind) {
      case 'sign-in':
        return 'problem-sign-in';
      case 'failed':
        return 'problem-failed';
      case 'unconfirmed':
        return 'problem-unconfirmed';
      default:
        return 'unconfirmed';
    }
  }
  return 'none';
}

export function safeToolName(name: string): string {
  if (typeof name !== 'string') {
    return '';
  }
  const clean = name.replace(/[\u0000-\u001f\u007f]/g, '').trim();
  if (!clean || clean.includes('://')) {
    return '';
  }
  return clean.length > 120 ? clean.slice(0, 120) + '…' : clean;
}

function ownRow(tool: BotToolEntry, displayName: string, index: number, problems?: BotToolsProblemsReply): BotToolRow {
  const status = ownStatus(tool, findProblem(problems, tool.name));
  return {
    key: 'own:' + index.toString() + ':' + displayName,
    name: displayName,
    group: 'own',
    plugin: false,
    origin: toolOrigin(tool.detail),
    status,
    statusText: botToolStatusText(status)
  };
}

function inheritedRow(tool: BotInheritedTool, displayName: string, index: number): BotToolRow {
  return {
    key: 'inherited:' + index.toString() + ':' + displayName,
    name: displayName,
    group: 'inherited',
    plugin: tool.plugin === true,
    origin: '',
    status: 'none',
    statusText: ''
  };
}

export function showHostMcpGroup(capabilities: string[], list: BotToolsListReply): boolean {
  return Array.isArray(capabilities) && capabilities.includes(HOST_MCP_CAPABILITY) &&
    typeof list.hostMcpServers === 'boolean';
}

export function buildBotToolsView(list: BotToolsListReply, problems: BotToolsProblemsReply | undefined,
  capabilities: string[]): BotToolsView {
  const own: BotToolRow[] = [];
  let hiddenComposio = 0;
  for (let i = 0; i < list.own.length; i++) {
    const tool = list.own[i];
    if (isComposioTool(tool.detail)) {
      hiddenComposio++;
      continue;
    }
    const displayName = safeToolName(tool.name);
    if (!displayName) {
      continue;
    }
    own.push(ownRow(tool, displayName, i, problems));
  }
  const inherited: BotToolRow[] = [];
  for (let i = 0; i < list.inherited.length; i++) {
    const displayName = safeToolName(list.inherited[i].name);
    if (!displayName) {
      continue;
    }
    inherited.push(inheritedRow(list.inherited[i], displayName, i));
  }
  const hostMcpVisible = showHostMcpGroup(capabilities, list);
  return {
    agent: list.agent,
    own,
    inherited,
    hostMcpVisible,
    hostMcpEnabled: hostMcpVisible && list.hostMcpServers === true,
    hiddenComposio
  };
}

export function botToolsErrorText(error: Error): string {
  const kind = classifyBotFactsError(error);
  switch (kind) {
    case 'legacy':
      return t('bot_tools_error_legacy', '电脑端 Orca 版本暂不支持读取工具清单。');
    case 'permission':
      return t('bot_tools_error_permission', '电脑未授权查看此 Bot 的工具。');
    case 'disconnected':
      return t('bot_tools_error_disconnected', '连接已断开，请刷新核对结果。');
    case 'timeout':
      return t('bot_tools_error_timeout', '电脑响应超时，请刷新核对结果。');
    default:
      return t('bot_tools_error_failed', '工具清单读取失败，请重试。');
  }
}

export interface BotToolsSnapshot {
  view?: BotToolsView;
  stale: boolean;
  loading: boolean;
  checking: boolean;
  problem: string;
  hint: string;
  loaded: boolean;
}

export class BotToolsController {
  private readonly rpc: BotFactsToolsRpc;
  private readonly notify: () => void;
  private readonly active: () => boolean;
  private botId = '';
  private capabilities: string[] = [];
  private lastList?: BotToolsListReply = undefined;
  private problems?: BotToolsProblemsReply = undefined;
  private problemsChecked = false;
  private listSeq = 0;
  private checkSeq = 0;
  private view?: BotToolsView = undefined;
  private stale = false;
  private loading = false;
  private checking = false;
  private problem = '';
  private hint = '';
  private loaded = false;

  constructor(rpc: BotFactsToolsRpc, notify: () => void, active: () => boolean = () => true) {
    this.active = active;
    this.rpc = rpc;
    this.notify = notify;
  }

  snapshot(): BotToolsSnapshot {
    return {
      view: this.view,
      stale: this.stale,
      loading: this.loading,
      checking: this.checking,
      problem: this.problem,
      hint: this.hint,
      loaded: this.loaded
    };
  }

  setTarget(botId: string, capabilities: string[]): void {
    if (this.checking && this.botId && this.active()) {
      this.rpc.cancelToolCheck(this.botId).catch(() => {});
    }
    this.listSeq++;
    this.checkSeq++;
    this.botId = botId;
    this.capabilities = Array.isArray(capabilities) ? capabilities.slice() : [];
    this.lastList = undefined;
    this.problems = undefined;
    this.problemsChecked = false;
    this.view = undefined;
    this.stale = false;
    this.loading = false;
    this.checking = false;
    this.problem = '';
    this.hint = '';
    this.loaded = false;
    this.notify();
  }

  markOffline(): void {
    this.listSeq++;
    this.checkSeq++;
    if (this.checking && this.botId && this.active()) {
      this.rpc.cancelToolCheck(this.botId).catch(() => {});
    }
    this.loading = false;
    this.checking = false;
    if (this.view) {
      this.stale = true;
    }
    this.notify();
  }

  async load(): Promise<void> {
    const botId = this.botId;
    if (!botId || !this.active()) {
      return;
    }
    const seq = ++this.listSeq;
    const current = (): boolean => seq === this.listSeq && botId === this.botId && this.active();
    this.loading = true;
    this.problem = '';
    this.notify();
    try {
      const reply = await this.rpc.listTools(botId);
      if (!current()) {
        return;
      }
      this.lastList = reply;
      this.view = buildBotToolsView(reply, this.problemsChecked ? this.problems : undefined, this.capabilities);
      this.stale = false;
      this.loaded = true;
    } catch (error) {
      if (!current()) {
        return;
      }
      const failure = error as Error;
      this.problem = botToolsErrorText(failure);
      if (this.view) {
        this.stale = true;
      }
    } finally {
      if (current()) {
        this.loading = false;
        this.notify();
      }
    }
  }

  async requestCheck(scope: BotToolCheckScope = 'all'): Promise<void> {
    const botId = this.botId;
    if (!botId || !this.active() || this.checking) {
      return;
    }
    const seq = ++this.checkSeq;
    const current = (): boolean => seq === this.checkSeq && botId === this.botId && this.active();
    this.checking = true;
    this.problem = '';
    this.hint = t('bot_tools_checking', '正在检查连接问题…');
    this.notify();
    try {
      const reply = await this.rpc.checkTools(botId, scope);
      if (!current()) {
        return;
      }
      this.problems = reply;
      this.problemsChecked = true;
      if (this.lastList) {
        this.view = buildBotToolsView(this.lastList, reply, this.capabilities);
        this.stale = false;
      }
      this.hint = t('bot_tools_check_done', '检查已完成；未报告问题不代表已经连通。');
    } catch (error) {
      if (!current()) {
        return;
      }
      const failure = error as Error;
      this.problem = botToolsErrorText(failure);
      if (this.view) {
        this.stale = true;
      }
      this.hint = '';
    } finally {
      if (current()) {
        this.checking = false;
        this.notify();
      }
    }
  }

  async cancelCheck(): Promise<void> {
    if (!this.checking) {
      return;
    }
    const botId = this.botId;
    this.checkSeq++;
    this.checking = false;
    this.hint = t('bot_tools_check_canceled', '已取消检查。');
    this.notify();
    if (!botId || !this.active()) {
      return;
    }
    try {
      await this.rpc.cancelToolCheck(botId);
    } catch {
      // Cancellation is best effort; late results are already discarded.
    }
  }
}
