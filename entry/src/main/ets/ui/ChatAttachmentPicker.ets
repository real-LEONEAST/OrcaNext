import { toBase64 } from '../protocol/Bytes';
import { PHOTO_BYTES } from '../storage/CachePolicy';
import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { CHAT_ATTACHMENT_MAX_BYTES, RuntimeRpc, UploadedChatAttachment } from '../rpc/RuntimeRpc';

import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ChatDraftAttachment, chatImageFile } from './models/AttachmentTransfer';

export async function pickChatAttachments(context: common.UIAbilityContext, images: boolean,
  limit: number, returned?: () => void): Promise<ChatDraftAttachment[]> {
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
  returned?.();
  return uris.map((uri: string, index: number): ChatDraftAttachment => {
    let name: string;
    try {
      name = new fileUri.FileUri(uri).name;
    } catch {
      name = '';
    }
    return { uri, name: name || (images ? '图片' : '文件') + (index + 1).toString(),
      image: images || chatImageFile(name), transfer: { phase: 'queued', percent: 0 } };
  });
}

export async function packClipboardImage(pixel: image.PixelMap, name: string,
  budget: number = CHAT_ATTACHMENT_MAX_BYTES): Promise<ChatDraftAttachment> {
  const info = await pixel.getImageInfo();
  if (info.size.width * info.size.height > 64000000) {
    throw new Error('Clipboard image is too large');
  }
  const packer = image.createImagePacker();
  try {
    const bytes = await packer.packToData(pixel, { format: 'image/png', quality: 100 });
    if (!bytes.byteLength || bytes.byteLength > budget) {
      throw new Error('Clipboard image is too large');
    }
    return { uri: 'clipboard:' + util.generateRandomUUID(), name, image: true, bytes,
      transfer: { phase: 'queued', percent: 0 } };
  } finally {
    await packer.release().catch(() => {});
  }
}

async function readClipboardImageFile(uri: string, name: string, budget: number): Promise<ChatDraftAttachment> {
  // Keep the bytes from the paste event. The URI grant can expire before the user sends the draft.
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const size = (await fileIo.stat(file.fd)).size;
    if (!size || size > budget) {
      throw new Error('Clipboard image size is invalid');
    }
    const buffer = new Uint8Array(size);
    let offset = 0;
    while (offset < size) {
      const chunk = new ArrayBuffer(Math.min(128 * 1024, size - offset));
      const received = await fileIo.read(file.fd, chunk);
      if (!received) {
        throw new Error('Clipboard image could not be read completely');
      }
      buffer.set(new Uint8Array(chunk, 0, received), offset);
      offset += received;
    }
    return { uri: 'clipboard:' + util.generateRandomUUID(), name, image: true, bytes: buffer.buffer as ArrayBuffer,
      transfer: { phase: 'queued', percent: 0 } };
  } finally {
    await fileIo.close(file).catch(() => {});
  }
}

export async function readClipboardImages(limit: number, budget: number,
  onOmitted?: (count: number) => void): Promise<ChatDraftAttachment[]> {
  const data = await pasteboard.getSystemPasteboard().getData();
  const attachments: ChatDraftAttachment[] = [];
  const seen = new Set<string>();
  let omitted = 0;
  for (let index = 0; index < data.getRecordCount(); index++) {
    const record = data.getRecord(index);
    let attachment: ChatDraftAttachment | undefined;
    if (record.mimeType === pasteboard.MIMETYPE_PIXELMAP && record.pixelMap) {
      if (attachments.length >= limit) {
        omitted++;
        continue;
      }
      attachment = await packClipboardImage(record.pixelMap, '粘贴图片 ' + (attachments.length + 1).toString() + '.png',
        budget);
    } else if (record.uri?.startsWith('file://') && !seen.has(record.uri)) {
      const name = new fileUri.FileUri(record.uri).name;
      if (chatImageFile(name)) {
        seen.add(record.uri);
        if (attachments.length >= limit) {
          omitted++;
          continue;
        }
        attachment = await readClipboardImageFile(record.uri, name, budget);
      }
    }
    if (attachment) {
      budget -= attachment.bytes?.byteLength ?? 0;
      attachments.push(attachment);
    }
  }
  if (omitted) onOmitted?.(omitted);
  return attachments;
}

async function prepareThumbnail(item: ChatDraftAttachment, fd: number, active: () => boolean): Promise<void> {
  if (!item.image || !active()) return;
  let source: image.ImageSource | undefined;
  let picture: image.PixelMap | undefined;
  let packer: image.ImagePacker | undefined;
  try {
    source = item.bytes ? image.createImageSource(item.bytes) : image.createImageSource(fd);
    const size = (await source.getImageInfo()).size;
    if (!active() || !size.width || !size.height || size.width * size.height > 64000000) return;
    const scale = Math.min(1, 512 / Math.max(size.width, size.height));
    if (!active()) return;
    picture = await source.createPixelMap({ desiredSize: {
      width: Math.max(1, Math.round(size.width * scale)), height: Math.max(1, Math.round(size.height * scale))
    } });
    if (!active()) return;
    packer = image.createImagePacker();
    const bytes = await packer.packToData(picture, { format: 'image/jpeg', quality: 75 });
    if (active() && bytes.byteLength * 4 / 3 + 128 < PHOTO_BYTES) {
      item.thumbnail = 'data:image/jpeg;base64,' + toBase64(new Uint8Array(bytes));
    }
  } catch {
    // Thumbnail failure must not turn a committed upload into a retry.
  } finally {
    await packer?.release().catch(() => {});
    await picture?.release().catch(() => {});
    await source?.release().catch(() => {});
  }
}

export async function uploadPickedChatAttachment(rpc: RuntimeRpc, sessionId: string,
  item: ChatDraftAttachment, active: () => boolean,
  progress: (received: number, total: number) => void): Promise<UploadedChatAttachment> {
  const check = (): void => {
    if (!active()) throw new Error('Attachment changed');
  };
  check();
  const bytes = item.bytes;
  if (bytes) {
    let offset = 0;
    const stored = await rpc.uploadChatAttachment(sessionId, item.name, bytes.byteLength, async (length: number) => {
      check();
      const chunk = new Uint8Array(bytes, offset, length);
      offset += length;
      return chunk;
    }, active, progress);
    await prepareThumbnail(item, -1, active);
    return stored;
  }
  const file = await fileIo.open(item.uri, fileIo.OpenMode.READ_ONLY);
  try {
    check();
    const size = (await fileIo.stat(file.fd)).size;
    // RuntimeRpc checks active before Start, preserving its disconnected error.
    if (size > CHAT_ATTACHMENT_MAX_BYTES) {
      throw new Error('Chat attachment is too large');
    }
    const stored = await rpc.uploadChatAttachment(sessionId, item.name, size, async (length: number) => {
      check();
      const buffer = new ArrayBuffer(length);
      const received = await fileIo.read(file.fd, buffer);
      check();
      return new Uint8Array(buffer, 0, received);
    }, active, progress);
    await prepareThumbnail(item, file.fd, active);
    return stored;
  } finally {
    await fileIo.close(file).catch(() => {});
  }
}
