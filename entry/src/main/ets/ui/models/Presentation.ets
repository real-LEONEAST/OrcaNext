import { HandshakeError } from '../../crypto/ClientHandshake';
import { RpcError } from '../../rpc/RpcConnection';
import { ConnectionState } from '../../session/HostSession';

export function connectionLabel(state: ConnectionState): string {
  switch (state) {
    case ConnectionState.Connected: return '已连接';
    case ConnectionState.Connecting: return '连接中';
    case ConnectionState.Reconnecting: return '重连中';
    case ConnectionState.Failed: return '出错';
    default: return '未连接';
  }
}

export function friendlyError(error: Error, fallback: string): string {
  if (error instanceof HandshakeError) {
    return '电脑未能验证配对。请打开桌面 Orca，获取新的配对码后重试。';
  }
  if (error instanceof RpcError) {
    switch (error.code) {
      case 'timeout': return '电脑响应超时。请检查局域网连接后重试。';
      case 'disconnected': return '连接已断开。请让手机和电脑接入互通的局域网。';
      case 'method_not_found':
      case 'unknown_method': return '桌面 Orca 暂不支持此操作，请更新后重试。';
      default: return fallback;
    }
  }
  switch (error.message) {
    case 'Invalid Orca pairing offer': return '配对码无效或已过期，请从电脑重新获取。';
    case 'Invalid direct WebSocket endpoint': return '配对码里的电脑地址无效，请重新获取配对码。';
    case 'Saved pairing credential is unavailable':
    case 'Missing credential asset': return '配对凭证不可用，请重新添加这台电脑。';
    case 'Unknown paired host': return '这台电脑已移除，请重新添加。';
    case 'A host operation is in progress': return '正在处理上一项电脑操作，请稍候。';
    case 'Chat message is too large': return '消息太长，请分段发送。';
    default: return fallback;
  }
}

export function sendError(error: Error, fallback: string): string {
  if (error instanceof RpcError && (error.code === 'timeout' || error.code === 'disconnected')) {
    return '未收到电脑的确认。请检查会话中的发送结果，再决定是否重试。';
  }
  return friendlyError(error, fallback);
}

export function pathSummary(path: string): string {
  const parts = path.split(/[\\/]/).filter(part => part.length > 0);
  return parts.length > 2 ? '…/' + parts.slice(-2).join('/') : path;
}
