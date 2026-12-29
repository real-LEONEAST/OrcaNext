import { HandshakeError } from '../../crypto/ClientHandshake';
import { RandomError } from '../../crypto/Random';
import { RpcError } from '../../rpc/RpcConnection';
import { ConnectionState } from '../../session/HostSession';
import { ConnectionFault, connectionFault } from '../../session/ConnectionDiagnostics';
import { PairingAttemptError } from '../../session/PairingRecovery';
import type { HostSnapshot } from '../../app/OrcaClientService';
import { LocalStorageError } from '../../storage/HostStores';
import { TransportPreference, TransportType } from '../../transport/Transport';
import { RelayError } from '../../transport/relay/RelayProtocol';
import { t } from './Localizer';

export function transportLabel(transport: TransportPreference): string {
  switch (transport) {
    case 'lan': return t('pres_lan', '局域网');
    case 'relay': return t('pres_relay', '官方中转');
    default: return t('pres_auto', '自动');
  }
}

export function connectionLabel(state: ConnectionState, transport?: TransportType): string {
  switch (state) {
    case ConnectionState.Connected: return transport ? transportLabel(transport) : t('pres_connected', '已连接');
    case ConnectionState.Connecting: return transport === TransportType.RELAY ? t('pres_relay_connecting', '正在通过官方中转连接…') : t('pres_connecting', '连接中');
    case ConnectionState.Reconnecting: return transport === TransportType.RELAY ? t('pres_relay_reconnecting', '正在通过官方中转重连…') : t('pres_reconnecting', '重连中');
    case ConnectionState.Failed: return t('pres_error', '出错');
    default: return t('pres_not_connected', '未连接');
  }
}

export function faultMessage(fault: ConnectionFault, fallback: string): string {
  if (fault.warning) {
    const warning = t('pres_relay_repair', '中转待修复，局域网直连仍可用。');
    return fault.action === 'pair' ? warning : warning + ' ' + faultDescription(fault, fallback);
  }
  return faultDescription(fault, fallback);
}

function faultDescription(fault: ConnectionFault, fallback: string): string {
  if (fault.code === 'S01' && fault.nativeCode) return t('pres_storage_retry', '配对资料暂时无法保存，请稍后重试。');
  switch (fault.code) {
    case 'S03': return t('pres_storage_read', '暂时无法读取本机配对资料，请稍后重试。');
    case 'S04': return t('pres_catalog_recovery', '保存的电脑列表已损坏。请保留应用数据，从备份恢复或联系支持。');
    case 'S05': return t('pres_unlock_retry', '暂时无法访问配对资料，请解锁设备后重试。');
    case 'S06': return t('pres_memory_retry', '系统内存不足，请稍后重试。已保留配对记录。');
    case 'S07': return t('pres_pairing_missing', '本机配对资料缺失，请从电脑获取新配对码重新配对。');
    case 'S08': return t('pres_pairing_corrupt', '本机配对资料已损坏，请从电脑获取新配对码重新配对。');
    case 'N06': return t('pres_secure_connection', '安全连接校验失败，请检查电脑的证书和设备时间后重试。');
    case 'R01': return t('pres_r01', '无法连接官方中转节点，请检查网络。\n诊断码 R01');
    case 'R02': return t('pres_r02', '连接官方中转节点超时，请检查网络。\n诊断码 R02');
    case 'R03': return t('pres_r03', '查询官方中转路由超时，请检查网络。\n诊断码 R03');
    case 'R04': return t('pres_r04', '官方中转返回的路由信息无效，请反馈诊断码。\n诊断码 R04');
    case 'R05': return t('pres_r05', '电脑暂未接入官方中转，请确认桌面 Orca 正在运行。\n诊断码 R05');
    case 'R06': return t('pres_r06', '中转邀请码已过期或已使用。请从桌面 Orca 获取新配对码。\n诊断码 R06');
    case 'R07': return t('pres_r07', '无法访问官方中转路由服务，请检查网络。\n诊断码 R07');
    case 'R08': return t('pres_r08', '官方中转凭证已失效。请连接局域网，或重新配对这台电脑。\n诊断码 R08');
    case 'R09': return t('pres_r09', '官方中转正在限流，请稍后重试。\n诊断码 R09');
    case 'R10': return t('pres_r10', '官方中转节点与电脑分配的节点不一致，请稍后重试。\n诊断码 R10');
    case 'R11': return t('pres_r11', '官方中转节点正在切换，请稍后重试。\n诊断码 R11');
    case 'R12': return t('pres_r12', '官方中转等待电脑接入超时，请确认桌面 Orca 正在运行。\n诊断码 R12');
    case 'R13': return t('pres_r13', '官方中转与电脑的连接已中断。\n诊断码 R13');
    case 'R14': return t('pres_r14', '通过官方中转验证电脑身份超时。\n诊断码 R14');
    case 'R15': return t('pres_r15', '通过官方中转等待电脑响应超时。\n诊断码 R15');
    case 'R16': return t('pres_r16', '暂时无法设置官方中转凭证，请稍后重新连接。\n诊断码 R16');
    case 'R17': return t('pres_r17', '暂时无法确认官方中转凭证，请稍后重新连接。\n诊断码 R17');
    case 'R18': return t('pres_r18', '官方中转响应无法识别，请反馈诊断码。\n诊断码 R18');
    case 'S01': return t('pres_s01', '手机无法保存配对资料。请确认手机已解锁，然后重试。\n诊断码 S01');
    case 'A01': return t('pres_a01', '电脑拒绝了配对凭证。请从桌面 Orca 获取新的配对码。\n诊断码 A01');
    case 'A02': return t('pres_a02', '电脑中断了配对验证。请用同一配对码重试，仍失败时反馈诊断码。\n诊断码 A02');
    case 'A03': return t('pres_a03', '电脑暂时无法读取配对记录。请重新打开桌面 Orca 后重试。\n诊断码 A03');
    case 'H01': return t('pres_h01', '配对码中的电脑密钥无效或已变更。请从目标电脑获取新的配对码。\n诊断码 H01');
    case 'H02': return t('pres_h02', '电脑未能使用之前确认过的加密方式。请更新桌面 Orca 后重试。\n诊断码 H02');
    case 'H03': return t('pres_h03', '加密数据校验失败。请确认连接的是生成配对码的电脑，并反馈诊断码。\n诊断码 H03');
    case 'H04': return t('pres_h04', '手机加密功能出错。请重新打开应用后重试。\n诊断码 H04');
    case 'S02': return t('pres_s02', '手机无法保存加密设置。请确认手机已解锁，然后重试。\n诊断码 S02');
    case 'H05': return t('pres_h05', '电脑返回的配对信息无法识别。请检查桌面 Orca 版本，并反馈诊断码。\n诊断码 H05');
    case 'N01': return t('pres_n01', '连不上电脑。请确认桌面 Orca 正在运行、手机和电脑在同一局域网，并检查防火墙。\n诊断码 N01');
    case 'N02': return t('pres_n02', '连接电脑超时。请检查手机和电脑能否在局域网互通，以及电脑防火墙。\n诊断码 N02');
    case 'N03': return t('pres_n03', '已连上电脑，但配对验证超时。请重新打开桌面 Orca 后重试。\n诊断码 N03');
    case 'N05': return t('pres_timeout', '电脑响应超时。请检查局域网连接后重试。');
    case 'N04': return t('pres_dropped', '连接已断开。请让手机和电脑接入互通的局域网。');
    default: return fallback;
  }
}

export function friendlyError(error: Error, fallback: string): string {
  if (error instanceof PairingAttemptError) {
    if (error.kind === 'different_host') return t('pairing_other_host', '这是另一台电脑的配对码。请从原电脑获取新配对码。');
    if (error.kind === 'used') return t('pairing_old_code', '旧配对码已失效，请从电脑获取新配对码。');
    return t('pres_pairing_ended', '这次配对已结束，请从桌面 Orca 获取新配对码。');
  }
  if (error instanceof RandomError) {
    return t('pres_h04', '手机加密功能出错。请重新打开应用后重试。\n诊断码 H04');
  }
  if (error instanceof RpcError) {
    if (error.code === 'method_not_found' || error.code === 'unknown_method') {
      return t('pres_unsupported', '桌面 Orca 暂不支持此操作，请更新后重试。');
    }
    if (!['connect', 'connect_timeout', 'handshake_timeout', 'timeout', 'disconnected', 'protocol'].includes(error.code)) {
      return fallback;
    }
  }
  if (error instanceof LocalStorageError || error instanceof HandshakeError ||
    error instanceof RelayError || error instanceof RpcError) {
    return faultMessage(connectionFault(error), fallback);
  }
  switch (error.message) {
    case 'Invalid Orca pairing offer': return t('pres_invalid_offer', '配对码无效，请从电脑重新获取。');
    case 'Invalid direct WebSocket endpoint': return t('pres_invalid_endpoint', '配对码里的电脑地址无效，请重新获取配对码。');
    case 'Saved pairing credential is unavailable':
    case 'Missing credential asset': return t('pres_credential_unavailable', '配对凭证不可用，请重新添加这台电脑。');
    case 'Unknown paired host': return t('pres_unknown_host', '这台电脑已移除，请重新添加。');
    case 'A host operation is in progress': return t('pres_busy', '正在处理上一项电脑操作，请稍候。');
    case 'Chat message is too large': return t('pres_too_large', '消息太长，请分段发送。');
    default: return fallback;
  }
}

export function sendError(error: Error, fallback: string): string {
  if (error instanceof RpcError && (error.code === 'timeout' || error.code === 'disconnected')) {
    return t('pres_send_unconfirmed', '未收到电脑的确认。请检查会话中的发送结果，再决定是否重试。');
  }
  return friendlyError(error, fallback);
}

export function chatRefusalMessage(code?: string): string {
  switch (code) {
    case 'agent_session_operation_invalid':
    case 'agent_session_operation_expired':
      return t('pres_c01', '电脑无法验证这次发送。请检查手机和电脑的系统时间，然后重试。\n诊断码 C01');
    case 'agent_session_checkpoint_stale':
      return t('pres_c02', '对话状态已变化，草稿已保留。对话刷新后可以重试。\n诊断码 C02');
    case 'agent_session_ownership_unknown':
      return t('pres_c03', '电脑暂时无法接收这个对话的消息。请在桌面 Orca 打开对应对话后重试。\n诊断码 C03');
    case 'agent_session_operation_unknown':
      return t('pres_c04', '电脑未能确认发送结果。请先在对话里查看是否已发送。\n诊断码 C04');
    default:
      return t('pres_c05', '电脑拒绝了这次发送。草稿已保留。\n诊断码 C05');
  }
}

export function pathSummary(path: string): string {
  const parts = path.split(/[\\/]/).filter(part => part.length > 0);
  return parts.length > 2 ? '…/' + parts.slice(-2).join('/') : path;
}

export type ConnectionDisplayPhase =
  'connected' |
  'connecting' |
  'reconnecting' |
  'manual_disconnected' |
  'no_network' |
  'pair_required' |
  'unlock_required' |
  'failed' |
  'offline';

export type ConnectionDisplayTone = 'none' | 'progress' | 'muted' | 'danger' | 'warning';

export type ConnectionDisplayAction = 'none' | 'retry' | 'reconnect' | 'pair' | 'unlock';

export interface ConnectionDisplayInput {
  state: ConnectionState;
  transport?: TransportType;
  hostName?: string;
  lastError?: Error;
  fault?: ConnectionFault;
  manualDisconnect?: boolean;
  networkAvailable?: boolean;
  retryNotBeforeMs?: number;
  nowMs?: number;
}

export interface ConnectionDisplay {
  phase: ConnectionDisplayPhase;
  tone: ConnectionDisplayTone;
  visible: boolean;
  title: string;
  detail: string;
  suppressError: boolean;
  coolingDown: boolean;
  showAction: boolean;
  action: ConnectionDisplayAction;
  actionLabel: string;
  diagnosticFault?: ConnectionFault;
}

function formatHostText(key: string, fallbackTemplate: string, host: string): string {
  return t(key, fallbackTemplate).replace('%s', () => host);
}

export function sanitizeSingleLine(text: string): string {
  return text.replace(/\s+/g, ' ').trim();
}

// Visual grace only. Connection state, authorization and write fences take effect immediately.
export const CONNECTION_BANNER_DELAY_MS = 700;

export function shouldDelayConnectionBanner(phase: ConnectionDisplayPhase): boolean {
  return phase === 'connecting' || phase === 'reconnecting';
}

export function connectionBannerShowsAction(phase: ConnectionDisplayPhase): boolean {
  return phase === 'offline' || phase === 'failed' || phase === 'manual_disconnected' ||
    phase === 'pair_required' || phase === 'unlock_required';
}

export function connectionBannerIconName(phase: ConnectionDisplayPhase): string {
  if (phase === 'connecting' || phase === 'reconnecting') {
    return 'spinner';
  }
  if (phase === 'pair_required' || phase === 'unlock_required') {
    return 'ui_shield_alert';
  }
  if (phase === 'failed') {
    return 'ui_x_circle';
  }
  return 'ui_info';
}

export function connectionBannerColorName(phase: ConnectionDisplayPhase): string {
  if (phase === 'failed' || phase === 'pair_required') {
    return 'orca_danger';
  }
  if (phase === 'unlock_required') {
    return 'orca_warning';
  }
  return 'orca_secondary';
}

export function resolveConnectionDisplay(input: ConnectionDisplayInput): ConnectionDisplay {
  const host = (input.hostName ?? '').trim();
  const fault = input.fault ?? (input.lastError ? connectionFault(input.lastError) : undefined);
  const nonWarningFault = fault && !fault.warning ? fault : undefined;
  const now = typeof input.nowMs === 'number' ? input.nowMs : Date.now();
  const coolingDown = typeof input.retryNotBeforeMs === 'number' && input.retryNotBeforeMs > now;
  const hasNetwork = input.networkAvailable !== false;
  const manual = input.manualDisconnect === true;

  if (input.state === ConnectionState.Connected) {
    return {
      phase: 'connected',
      tone: 'none',
      visible: false,
      title: connectionLabel(ConnectionState.Connected, input.transport),
      detail: '',
      suppressError: false,
      coolingDown: false,
      showAction: false,
      action: 'none',
      actionLabel: '',
      diagnosticFault: fault
    };
  }

  if (nonWarningFault?.action === 'pair') {
    return {
      phase: 'pair_required',
      tone: 'danger',
      visible: true,
      title: t('conn_pair_required', '需要重新配对'),
      detail: faultMessage(nonWarningFault, t('ws_connect_failed', '无法连接电脑。')),
      suppressError: false,
      coolingDown: false,
      showAction: true,
      action: 'pair',
      actionLabel: t('conn_action_pair', '重新配对'),
      diagnosticFault: nonWarningFault
    };
  }

  if (nonWarningFault?.action === 'unlock') {
    return {
      phase: 'unlock_required',
      tone: 'warning',
      visible: true,
      title: t('conn_unlock_required', '请解锁设备'),
      detail: faultMessage(nonWarningFault, t('pres_unlock_retry', '暂时无法访问配对资料，请解锁设备后重试。')),
      suppressError: false,
      coolingDown: false,
      showAction: true,
      action: 'unlock',
      actionLabel: t('action_retry', '重试'),
      diagnosticFault: nonWarningFault
    };
  }

  if (manual && input.state === ConnectionState.Idle) {
    return {
      phase: 'manual_disconnected',
      tone: 'muted',
      visible: true,
      title: host ? formatHostText('conn_manual_host', '已断开 %s', host) : t('conn_manual', '已手动断开'),
      detail: '',
      suppressError: true,
      coolingDown: false,
      showAction: true,
      action: 'reconnect',
      actionLabel: t('action_reconnect', '重连'),
      diagnosticFault: nonWarningFault
    };
  }

  if (input.state === ConnectionState.Failed) {
    return {
      phase: 'failed',
      tone: 'danger',
      visible: true,
      title: host ? formatHostText('conn_offline_host', '无法连接 %s', host) : t('conn_offline', '无法连接电脑'),
      detail: nonWarningFault ? faultMessage(nonWarningFault, t('ws_connect_failed', '无法连接电脑。')) :
        t('ws_connect_failed', '无法连接电脑。'),
      suppressError: false,
      coolingDown: false,
      showAction: true,
      action: 'retry',
      actionLabel: t('action_retry', '重试'),
      diagnosticFault: nonWarningFault
    };
  }

  if (!hasNetwork) {
    return {
      phase: 'no_network',
      tone: 'muted',
      visible: true,
      title: t('conn_no_network', '当前无网络连接'),
      detail: '',
      suppressError: true,
      coolingDown: false,
      showAction: false,
      action: 'none',
      actionLabel: '',
      diagnosticFault: nonWarningFault
    };
  }

  if (input.state === ConnectionState.Reconnecting || coolingDown) {
    return {
      phase: 'reconnecting',
      tone: 'progress',
      visible: true,
      title: host ? formatHostText('conn_reconnecting_host', '正在重新连接 %s…', host) :
        t('conn_reconnecting', '正在重连…'),
      detail: '',
      suppressError: true,
      coolingDown,
      showAction: false,
      action: 'none',
      actionLabel: '',
      diagnosticFault: nonWarningFault
    };
  }

  if (input.state === ConnectionState.Connecting) {
    return {
      phase: 'connecting',
      tone: 'progress',
      visible: true,
      title: host ? formatHostText('conn_connecting_host', '正在连接 %s…', host) :
        t('conn_connecting', '正在连接…'),
      detail: '',
      suppressError: true,
      coolingDown: false,
      showAction: false,
      action: 'none',
      actionLabel: '',
      diagnosticFault: nonWarningFault
    };
  }

  return {
    phase: 'offline',
    tone: 'muted',
    visible: true,
    title: host ? formatHostText('conn_offline_host', '无法连接 %s', host) : t('conn_offline', '无法连接电脑'),
    detail: nonWarningFault ? faultMessage(nonWarningFault, '') : '',
    suppressError: false,
    coolingDown: false,
    showAction: true,
    action: 'retry',
    actionLabel: t('action_retry', '重试'),
    diagnosticFault: nonWarningFault
  };
}

export function hostConnectionDisplay(snapshot?: HostSnapshot, nowMs?: number): ConnectionDisplay {
  if (!snapshot) {
    return resolveConnectionDisplay({ state: ConnectionState.Idle, nowMs });
  }
  return resolveConnectionDisplay({
    state: snapshot.state,
    transport: snapshot.connectionTransport ?? snapshot.activeTransport,
    hostName: snapshot.profile?.name ?? '',
    lastError: snapshot.lastError,
    fault: snapshot.fault,
    manualDisconnect: snapshot.manualDisconnect,
    networkAvailable: snapshot.networkAvailable,
    retryNotBeforeMs: snapshot.retryNotBeforeMs,
    nowMs
  });
}

export function visibleConnectionError(input: HostSnapshot, fallback: string): string {
  if (!input.fault && !input.lastError) return '';
  const display = hostConnectionDisplay(input);
  if (!display.visible || display.suppressError) {
    return '';
  }
  return display.detail || (input.lastError ? friendlyError(input.lastError, fallback) : '');
}
