import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { CHAT_ATTACHMENT_MAX_BYTES, RuntimeRpc, UploadedChatAttachment } from '../rpc/RuntimeRpc';

import { ChatDraftAttachment } from './models/AttachmentTransfer';

export async function pickChatAttachments(context: common.UIAbilityContext, images: boolean,
  limit: number): Promise<ChatDraftAttachment[]> {
  let uris: string[];
  if (images) {
    const options = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = limit;
    const selection = await new photoAccessHelper.PhotoViewPicker().select(options);
    uris = selection.photoUris;
  } else {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = limit;
    uris = await new picker.DocumentViewPicker(context).select(options);
  }
  return uris.map((uri: string, index: number): ChatDraftAttachment => {
    let name: string;
    try {
      name = new fileUri.FileUri(uri).name;
    } catch {
      name = '';
    }
    return { uri, name: name || (images ? '图片' : '文件') + (index + 1).toString(), image: images,
      transfer: { phase: 'queued', percent: 0 } };
  });
}

export async function uploadPickedChatAttachment(rpc: RuntimeRpc, sessionId: string,
  item: ChatDraftAttachment, active: () => boolean,
  progress: (received: number, total: number) => void): Promise<UploadedChatAttachment> {
  const file = await fileIo.open(item.uri, fileIo.OpenMode.READ_ONLY);
  try {
    const size = (await fileIo.stat(file.fd)).size;
    if (size > CHAT_ATTACHMENT_MAX_BYTES) {
      throw new Error('Chat attachment is too large');
    }
    return await rpc.uploadChatAttachment(sessionId, item.name, size, async (length: number) => {
      const buffer = new ArrayBuffer(length);
      const received = await fileIo.read(file.fd, buffer);
      return new Uint8Array(buffer, 0, received);
    }, active, progress);
  } finally {
    await fileIo.close(file).catch(() => {});
  }
}
