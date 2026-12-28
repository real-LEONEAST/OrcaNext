import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { attachmentDisplayName, botAttachmentFile } from '../rpc/BotItemAttachments';
import { RpcError } from '../rpc/RpcConnection';
import type { RuntimeRpc } from '../rpc/RuntimeRpc';
import type { DeliveryStage } from './models/AttachmentDelivery';
import { t } from './models/Localizer';
import { checkSharePanel, pruneShares, showCachedShare } from './WorkspaceTransfer';

export interface AttachmentTransfer {
  rpc: RuntimeRpc;
  path: string;
  runtimeId: string;
  connectionEpoch: number;
  share: boolean;
  active: () => boolean;
  progress: (stage: DeliveryStage, received: number, total: number) => void;
  targetStarted: () => void;
}

export function attachmentName(name: string): string {
  // Bound the UTF-8 length even for supplementary characters, keeping common extensions.
  const safe = attachmentDisplayName(name).replace(/[\\/:*?"<>|\x00-\x1f\x7f-\x9f]/g, '_')
    .replace(/^[. ]+|[. ]+$/g, '');
  const extension = /\.[a-z0-9]{1,16}$/i.exec(safe)?.[0] ?? '';
  const stem = safe.slice(0, safe.length - extension.length);
  return (Array.from(stem).slice(0, 58).join('') || 'attachment') + extension;
}

function checkActive(transfer: AttachmentTransfer): void {
  if (!transfer.active()) {
    throw new RpcError('canceled', 'Attachment request canceled');
  }
}

function transferError(error: Error, stage: string): Error {
  if (error instanceof RpcError || (error as BusinessError)?.code === 13900025) return error;
  return new RpcError(stage, 'Local attachment transfer failed');
}

async function chooseDestination(context: common.UIAbilityContext, name: string): Promise<string> {
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [name];
  let uris: string[];
  try {
    uris = await new picker.DocumentViewPicker(context).save(options);
  } catch (error) {
    const reason = error as Error;
    if (reason?.name === 'AbortError' || /\bcancel(?:led|ed|lation)?\b|取消/i.test(reason?.message ?? '')) {
      throw new RpcError('canceled', 'Save canceled');
    }
    throw transferError(reason, 'attachment_uri');
  }
  if (!uris?.length) throw new RpcError('canceled', 'Save canceled');
  if (uris.length !== 1 || typeof uris[0] !== 'string' || !/^file:\/\/[^/]*\/.+/.test(uris[0]) ||
    /[\\\x00-\x1f\x7f]/.test(uris[0])) {
    throw new RpcError('attachment_uri', 'No authorized document');
  }
  return uris[0];
}

// Close failures invalidate a successful write, but must not mask an earlier error such as ENOSPC.
async function withFile<T>(path: string, mode: number, action: (fd: number) => Promise<T>,
  openError: string = 'attachment_write'): Promise<T> {
  let file: fileIo.File;
  try {
    file = await fileIo.open(path, mode);
  } catch (error) {
    throw transferError(error as Error, openError);
  }
  let completed = false;
  try {
    const result = await action(file.fd);
    completed = true;
    return result;
  } finally {
    try {
      await fileIo.close(file);
    } catch (error) {
      if (completed) throw error as Error;
    }
  }
}

async function copyToSelection(local: string, uri: string, size: number, transfer: AttachmentTransfer): Promise<void> {
  await withFile(local, fileIo.OpenMode.READ_ONLY, async (input: number): Promise<void> => {
    checkActive(transfer);
    // Never truncate or delete a picker URI, even if the first write rejects.
    await withFile(uri, fileIo.OpenMode.WRITE_ONLY, async (output: number): Promise<void> => {
      if ((await fileIo.stat(output)).size !== 0) {
        throw new RpcError('attachment_exists', 'Destination is not empty');
      }
      checkActive(transfer);
      transfer.progress('copy', 0, size);
      let copied = 0;
      let buffer = new ArrayBuffer(Math.min(1024 * 1024, size));
      while (copied < size) {
        checkActive(transfer);
        if (size - copied < buffer.byteLength) {
          buffer = new ArrayBuffer(size - copied);
        }
        const read = await fileIo.read(input, buffer);
        if (read !== buffer.byteLength) {
          throw new RpcError('attachment_incomplete', 'Incomplete cache read');
        }
        checkActive(transfer);
        if (!copied) transfer.targetStarted();
        const written = await fileIo.write(output, buffer);
        if (written !== read) {
          throw new RpcError('attachment_write', 'Incomplete destination write');
        }
        copied += written;
        checkActive(transfer);
        transfer.progress('copy', copied, size);
      }
      checkActive(transfer);
      await fileIo.fsync(output);
      if ((await fileIo.stat(output)).size !== size) {
        throw new RpcError('attachment_write', 'Unexpected destination length');
      }
    }, 'attachment_uri');
  });
}

export async function transferAttachment(context: common.UIAbilityContext, transfer: AttachmentTransfer): Promise<void> {
  const file = botAttachmentFile(transfer.path);
  if (!file) {
    throw new RpcError('invalid_path', 'Invalid attachment');
  }
  const name = attachmentName(file.name);
  checkActive(transfer);
  if (transfer.share) checkSharePanel();
  transfer.progress('download', 0, 0);
  await pruneShares(context.cacheDir).catch(() => {});
  checkActive(transfer);
  const dir = context.cacheDir + '/orca-share-' + Date.now() + '-' + util.generateRandomUUID();
  const local = dir + '/' + name;
  let stage = 'attachment_write';
  try {
    await fileIo.mkdir(dir);
    let shared = false;
    try {
      checkActive(transfer);
      const size = await withFile(local, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY,
        async (output: number): Promise<number> => {
          const length = await transfer.rpc.downloadAttachment(file.path, transfer.runtimeId, transfer.connectionEpoch,
            transfer.active, bytes => fileIo.write(output,
              bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
                bytes.buffer as ArrayBuffer : bytes.slice().buffer as ArrayBuffer),
            (received, total) => transfer.progress('download', received, total));
          checkActive(transfer);
          await fileIo.fsync(output);
          if (length <= 0 || (await fileIo.stat(output)).size !== length) {
            throw new RpcError('attachment_write', 'Unexpected cache length');
          }
          return length;
        });
      checkActive(transfer);
      stage = 'background';
      const mainWindow = await window.getLastWindow(context);
      checkActive(transfer);
      if (!mainWindow.isWindowShowing()) {
        throw new RpcError('background', 'Window not in foreground');
      }
      if (transfer.share) {
        stage = 'attachment_share';
        transfer.progress('share', 0, 0);
        await showCachedShare(context, local, name);
        shared = true;
        // The receiver may read after the panel closes. pruneShares also handles app restarts.
        setTimeout(() => { fileIo.rmdir(dir).catch(() => {}); }, 3600000);
      } else {
        stage = 'attachment_uri';
        transfer.progress('select', 0, 0);
        const uri = await chooseDestination(context, name);
        checkActive(transfer);
        stage = 'attachment_write';
        await copyToSelection(local, uri, size, transfer);
      }
    } finally {
      if (!shared) {
        await fileIo.rmdir(dir).catch(() => {});
      }
    }
    checkActive(transfer);
  } catch (error) {
    throw transferError(error as Error, stage);
  }
}

export function attachmentUpgrade(): string {
  return t('bot_att_upgrade', '请升级电脑端 Orca，或在电脑上查看附件。');
}

export function attachmentPartial(): string {
  return t('bot_att_partial', '目标文件可能不完整，请检查保存位置。');
}

export function shareUnavailable(): string {
  return t('bot_att_share_unavailable', '无法分享时，请改用另存为。');
}

export function attachmentProblem(error: Error, share: boolean): string {
  if ((error as BusinessError)?.code === 13900025) {
    return t('bot_att_space', '存储空间不足，请清理空间后重试。');
  }
  if (error instanceof RpcError) {
    if (error.code === 'attachment_changed' || /attachment changed/i.test(error.message)) {
      return t('bot_att_changed', '电脑上的附件已变化，请重新下载。');
    }
    switch (error.code) {
      case 'attachment_unsupported':
      case 'method_not_found':
      case 'unknown_method': return attachmentUpgrade();
      case 'canceled': return t('auto_status_canceled', '已取消');
      case 'disconnected': return t('agent22_media_connection_changed', '连接已变化，请重试。');
      case 'timeout': return t('bot_att_timeout', '电脑响应超时，请检查局域网或中继连接后重试。');
      case 'attachment_busy': return t('bot_att_busy', '此附件已有传输正在进行。');
      case 'attachment_size': return t('bot_att_limit', '附件大小无效或超过 50 MiB。');
      case 'attachment_incomplete': return t('bot_att_incomplete', '附件数据不完整，请重新下载。');
      case 'attachment_exists': return t('bot_att_exists', '目标文件已有内容，请换个文件名。');
      case 'attachment_write': return t('bot_att_write', '文件未完整写入，请检查存储空间。');
      case 'attachment_uri': return t('fm_pick_failed', '未能选择文件，请取消后重试。');
      case 'attachment_share': return shareUnavailable();
      case 'background': return t('web_foreground_unknown', '无法确认手机窗口是否在前台。');
      default: return t('bot_att_missing', '无法读取附件，请在电脑上检查文件是否仍可用。');
    }
  }
  return share ? shareUnavailable() :
    t('bot_att_failed', '未能确认保存完成，请检查目标文件后重试。');
}
