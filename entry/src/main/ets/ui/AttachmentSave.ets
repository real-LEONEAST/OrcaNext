import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { systemShare } from '@kit.ShareKit';
import { botAttachmentFile } from '../rpc/BotItemAttachments';
import { ATTACHMENT_RANGE_BYTES } from '../rpc/ChatMedia';
import { RpcError } from '../rpc/RpcConnection';
import type { RuntimeRpc } from '../rpc/RuntimeRpc';
import { t } from './models/Localizer';
import { cachedShareData, pruneShares } from './WorkspaceTransfer';

export interface AttachmentTransfer {
  rpc: RuntimeRpc;
  path: string;
  runtimeId: string;
  connectionEpoch: number;
  share: boolean;
  active: () => boolean;
  progress: (received: number, total: number, copying: boolean) => void;
}

export function attachmentName(name: string): string {
  // Bound the UTF-8 length even for supplementary characters, keeping common extensions.
  const safe = name.replace(/[\\/:*?"<>|\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, '_')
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
  if (error instanceof RpcError || (error as BusinessError).code === 13900025) return error;
  if (stage === 'attachment_uri' && /cancel(?:led|ed)?/i.test(error.message)) {
    return new RpcError('canceled', 'Save canceled');
  }
  return new RpcError(stage, 'Local attachment transfer failed');
}

async function copyToSelection(local: string, uri: string, size: number, transfer: AttachmentTransfer): Promise<void> {
  try {
    const input = await fileIo.open(local, fileIo.OpenMode.READ_ONLY);
    try {
      checkActive(transfer);
      // Do not truncate an existing document or attempt to delete a picker URI on error.
      const output = await fileIo.open(uri, fileIo.OpenMode.WRITE_ONLY);
      try {
        if ((await fileIo.stat(output.fd)).size !== 0) {
          throw new RpcError('attachment_exists', 'Destination is not empty');
        }
        let copied = 0;
        while (copied < size) {
          checkActive(transfer);
          const buffer = new ArrayBuffer(Math.min(ATTACHMENT_RANGE_BYTES, size - copied));
          const read = await fileIo.read(input.fd, buffer);
          if (read !== buffer.byteLength) {
            throw new RpcError('attachment_incomplete', 'Incomplete cache read');
          }
          checkActive(transfer);
          const written = await fileIo.write(output.fd, buffer);
          if (written !== read) {
            throw new RpcError('attachment_write', 'Incomplete destination write');
          }
          copied += written;
          checkActive(transfer);
          transfer.progress(copied, size, true);
        }
        await fileIo.fsync(output.fd);
        if (copied !== size || (await fileIo.stat(output.fd)).size !== size) {
          throw new RpcError('attachment_write', 'Unexpected destination length');
        }
      } finally {
        await fileIo.close(output);
      }
    } finally {
      await fileIo.close(input);
    }
  } catch (error) {
    throw transferError(error as Error, 'attachment_write');
  }
}

export async function transferAttachment(context: common.UIAbilityContext, transfer: AttachmentTransfer): Promise<void> {
  const file = botAttachmentFile(transfer.path);
  if (!file) {
    throw new RpcError('invalid_path', 'Invalid attachment');
  }
  const name = attachmentName(file.name);
  checkActive(transfer);
  await pruneShares(context.cacheDir).catch(() => {});
  const dir = context.cacheDir + '/orca-share-' + Date.now() + '-' + util.generateRandomUUID();
  const local = dir + '/' + name;
  let stage = 'attachment_write';
  try {
    await fileIo.mkdir(dir);
    let shared = false;
    try {
      checkActive(transfer);
      const output = await fileIo.open(local, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
      let size = 0;
      try {
        size = await transfer.rpc.downloadAttachment(file.path, transfer.runtimeId, transfer.connectionEpoch,
          transfer.active, bytes => fileIo.write(output.fd, bytes.slice().buffer as ArrayBuffer),
          (received, total) => transfer.progress(received, total, false));
        await fileIo.fsync(output.fd);
        if ((await fileIo.stat(output.fd)).size !== size) {
          throw new RpcError('attachment_write', 'Unexpected cache length');
        }
      } finally {
        await fileIo.close(output);
      }
      checkActive(transfer);
      stage = 'background';
      const mainWindow = await window.getLastWindow(context);
      checkActive(transfer);
      if (!mainWindow.isWindowShowing()) {
        throw new RpcError('background', 'Window not in foreground');
      }
      if (transfer.share) {
        stage = 'attachment_share';
        const data = cachedShareData(local, name);
        await new systemShare.ShareController(data).show(context, {});
        shared = true;
        // The receiver may read after the panel closes. pruneShares also handles app restarts.
        setTimeout(() => { fileIo.rmdir(dir).catch(() => {}); }, 3600000);
      } else {
        stage = 'attachment_uri';
        const options = new picker.DocumentSaveOptions();
        options.newFileNames = [name];
        const uris = await new picker.DocumentViewPicker(context).save(options);
        checkActive(transfer);
        if (!uris?.length) {
          throw new RpcError('canceled', 'Save canceled');
        }
        if (uris.length !== 1 || !uris[0]?.startsWith('file://')) {
          throw new RpcError('attachment_uri', 'No authorized document');
        }
        await copyToSelection(local, uris[0], size, transfer);
      }
      checkActive(transfer);
    } finally {
      if (!shared) {
        await fileIo.rmdir(dir).catch(() => {});
      }
    }
  } catch (error) {
    throw transferError(error as Error, stage);
  }
}

export function attachmentUpgrade(): string {
  return t('bot_att_upgrade', '请升级电脑端 Orca，或在电脑上查看附件。');
}

export function attachmentProblem(error: Error, share: boolean): string {
  if ((error as BusinessError).code === 13900025) {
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
      case 'timeout': return t('pres_timeout', '电脑响应超时。请检查局域网连接后重试。');
      case 'attachment_size': return t('bot_att_limit', '附件大小无效或超过 50 MiB。');
      case 'attachment_incomplete': return t('bot_att_incomplete', '附件数据不完整，请重新下载。');
      case 'attachment_exists': return t('bot_att_exists', '目标文件已有内容，请换个文件名。');
      case 'attachment_write': return t('bot_att_write', '文件未完整写入，请检查存储空间。');
      case 'attachment_uri': return t('fm_pick_failed', '未能选择文件，请取消后重试。');
      case 'attachment_share': return t('fm_share_failed', '无法分享完整文件，请检查连接、主机版本和本地空间。');
      case 'background': return t('web_foreground_unknown', '无法确认手机窗口是否在前台。');
      default: return t('bot_att_missing', '无法读取附件，请在电脑上检查文件是否仍可用。');
    }
  }
  return share ? t('fm_share_failed', '无法分享完整文件，请检查连接、主机版本和本地空间。') :
    t('bot_att_failed', '未能确认保存完成，请检查目标文件后重试。');
}
