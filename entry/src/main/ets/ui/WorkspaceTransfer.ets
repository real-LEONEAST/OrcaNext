import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { FileOperations, safeFilePath } from '../rpc/FileOperations';
import { RpcError } from '../rpc/RpcConnection';

export interface UploadSelection { uri: string; name: string }

export async function chooseUpload(context: common.UIAbilityContext): Promise<UploadSelection | undefined> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  const uris = await new picker.DocumentViewPicker(context).select(options);
  if (!uris.length) return undefined;
  return { uri: uris[0], name: new fileUri.FileUri(uris[0]).name };
}

export async function uploadDocument(files: FileOperations, uri: string, path: string,
  progress: (percent: number) => void): Promise<void> {
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const stat = await fileIo.stat(file.fd);
    await files.upload(path, stat.size, async (length: number) => {
      const data = new ArrayBuffer(length);
      const received = await fileIo.read(file.fd, data);
      if (!received) {
        const end = await fileIo.stat(file.fd);
        if (end.size !== stat.size || end.mtime !== stat.mtime) throw new RpcError('source_changed', 'Changed');
      }
      return new Uint8Array(data, 0, received);
    }, sent => progress(Math.floor(sent * 100 / stat.size)));
  } finally {
    await fileIo.close(file).catch(() => {});
  }
}

// Keep a successful handoff readable while the receiving application opens the URI.
export async function pruneShares(cache: string): Promise<void> {
  const names = await fileIo.listFile(cache);
  for (const name of names) {
    const match = /^orca-share-(\d+)-[a-f0-9-]+$/i.exec(name);
    if (match && Number(match[1]) < Date.now() - 86400000) {
      await fileIo.rmdir(cache + '/' + name).catch(() => {});
    }
  }
}

export function cachedShareData(local: string, name: string): systemShare.SharedData {
  const dot = name.lastIndexOf('.');
  let utd = 'general.file';
  if (dot > 0) {
    try {
      utd = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(name.slice(dot)) || utd;
    } catch {
      // A file can still be shared when the system has no matching type.
    }
  }
  return new systemShare.SharedData({ utd, uri: fileUri.getUriFromPath(local), title: name });
}

let sharePanel: systemShare.ShareController | undefined = undefined;

export function checkSharePanel(): void {
  if (sharePanel) throw new RpcError('attachment_share', 'Share panel already open');
}

// show() only opens the panel. Keep one controller across workspace and Bot shares until dismiss.
export async function showCachedShare(context: common.UIAbilityContext, local: string, name: string): Promise<void> {
  checkSharePanel();
  const panel = new systemShare.ShareController(cachedShareData(local, name));
  const dismiss = (): void => {
    if (sharePanel !== panel) return;
    sharePanel = undefined;
    try {
      panel.off('dismiss', dismiss);
    } catch {
      // A disposed controller can no longer remove its listener.
    }
  };
  sharePanel = panel;
  try {
    panel.on('dismiss', dismiss);
    await panel.show(context, {});
  } catch (error) {
    dismiss();
    throw error as Error;
  }
}

export async function shareDocument(context: common.UIAbilityContext, files: FileOperations, path: string,
  active: () => boolean): Promise<void> {
  if (!safeFilePath(path)) throw new RpcError('invalid_path', 'Invalid path');
  checkSharePanel();
  const name = path.split('/').pop()!;
  await pruneShares(context.cacheDir).catch(() => {});
  const dir = context.cacheDir + '/orca-share-' + Date.now() + '-' + util.generateRandomUUID();
  const local = dir + '/' + name;
  await fileIo.mkdir(dir);
  let shown = false;
  try {
    const file = await fileIo.open(local, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
    try {
      await files.download(path, async (bytes: Uint8Array) => {
        const written = await fileIo.write(file.fd, bytes.slice().buffer as ArrayBuffer);
        if (written !== bytes.length) throw new Error('Incomplete file');
      });
    } finally {
      await fileIo.close(file);
    }
    if (!active()) return;
    await showCachedShare(context, local, name);
    shown = true;
  } finally {
    if (!shown) await fileIo.rmdir(dir).catch(() => {});
  }
}
