import { CHAT_STATUS_FEED, ChatStatus } from '../../rpc/AgentSessionExtras';
import {
  BotGroup, GROUP_ATTACHMENTS, GROUP_MAX_IMAGES, GROUP_MAX_IMAGE_BYTES, GroupPost, GroupRemoteReply, isGroupStorePath
} from '../../rpc/BotGroupsRpc';
import { RpcError } from '../../rpc/RpcConnection';
import type { DesktopBot, RuntimeRpc, UploadedChatAttachment } from '../../rpc/RuntimeRpc';
import { workspaceReference } from '../../rpc/WorkspaceRpc';
import type { HostSnapshot } from '../../app/OrcaClientService';
import { pairingScope } from '../../storage/EncryptedSnapshotCache';
import { AttachmentPhase, ChatDraftAttachment, nextAttachmentTransfer, traceAttachment } from './AttachmentTransfer';
export { attachmentNotice, selectAttachments, traceAttachment } from './AttachmentTransfer';

interface RoomStatus extends ChatStatus { status?: string }

// The host status feed is shared with ChatPane. Only complete, current room coverage can prove idle.
export class GroupWorkFeed {
  private key = '';
  private generation = 0;
  private stops: Array<() => void> = [];

  close(): void {
    this.generation++;
    this.key = '';
    this.stops.forEach(stop => stop());
    this.stops = [];
  }

  sync(rpc: RuntimeRpc, group: BotGroup, capabilities: string[], scope: string,
    changed: (count: number | undefined) => void): void {
    const ids = group.members.map(member => member.sessionId);
    const key = JSON.stringify([scope, ids]);
    if (!capabilities.includes(CHAT_STATUS_FEED) || !ids.length || ids.some(id => !id) ||
      new Set(ids).size !== ids.length) {
      this.close();
      changed(undefined);
      return;
    }
    if (this.key === key) return;
    this.close();
    this.key = key;
    const generation = this.generation;
    const states = new Map<string, boolean>();
    changed(undefined);
    try {
      for (const id of ids) {
        this.stops.push(rpc.observeChatStatus(id, (row?: ChatStatus) => {
          if (this.generation !== generation) return;
          // RuntimeRpc drops a terminated stream. Reattach on the next authoritative room refresh.
          if (!row) this.key = '';
          const status = row?.sessionId === id ? (row as RoomStatus).status : undefined;
          if (status === 'working' || status === 'monitoring') {
            states.set(id, true);
          } else if (status === 'idle' || status === 'done' || status === 'interrupted' || status === 'failed') {
            states.set(id, false);
          } else {
            states.delete(id);
          }
          changed(states.size === ids.length ? ids.filter(session => states.get(session)).length : undefined);
        }));
      }
    } catch {
      this.close();
      changed(undefined);
    }
  }
}

export interface GroupContact {
  key: string;
  name: string;
  computer?: string;
  mentionable: boolean;
}

export interface GroupAttachmentPaths { images: string[]; files: string[] }
export const MAX_GROUP_DRAFT_ATTACHMENTS = GROUP_MAX_IMAGES;

export function groupPairing(host?: HostSnapshot): string {
  return host?.fault?.action === 'pair' ? '' : pairingScope(host?.profile);
}

export function groupAttachmentTarget(room: string, group?: BotGroup): string {
  if (!group?.members[0]?.sessionId) return '';
  return JSON.stringify([room, group.members.map(member => [member.botId, member.sessionId]),
    (group.remoteMembers ?? []).map(member => [member.environmentId, member.botId, member.chatSessionId])]);
}

export function groupTransfer(items: ChatDraftAttachment[], uri: string, phase: AttachmentPhase,
  percent: number = 0, stored?: UploadedChatAttachment): ChatDraftAttachment[] {
  return items.map((item): ChatDraftAttachment => {
    if (item.uri !== uri) return item;
    const before = item.transfer;
    // Group retries start a new upload. Only a held post can reuse an old receipt.
    const reset = !before || (phase === 'uploading' && before.phase === 'ready');
    const transfer = nextAttachmentTransfer(reset ? { phase: 'queued', percent: 0 } : before, phase, percent, stored);
    return { uri: item.uri, image: item.image, name: item.name, destination: item.destination, transfer };
  });
}

export function groupContacts(group: BotGroup, bots: DesktopBot[], unnamed: string = '未命名 Bot',
  other: string = '其他电脑'): GroupContact[] {
  const contacts = group.members.map((member): GroupContact => {
    const bot = bots.find(row => row.id === member.botId);
    return { key: JSON.stringify(['local', member.botId, member.sessionId]), name: bot?.name || unnamed,
      mentionable: !!bot?.name };
  });
  (group.remoteMembers ?? []).forEach(member => {
    contacts.push({ key: JSON.stringify(['remote', member.environmentId, member.botId, member.chatSessionId]),
      name: member.name, computer: member.computer || other,
      mentionable: !!member.environmentId && !!member.chatSessionId });
  });
  return contacts.map((contact): GroupContact => {
    const name = contact.name.toLocaleLowerCase();
    // Orca treats file-shaped and quoted mentions as prose, and refuses ambiguous members.
    const addressable = contact.mentionable && name !== 'everyone' && !!name &&
      !/^[\\/~]|^[a-z]:[\\/]|["`\u201c\u201d\r\n]/i.test(contact.name) &&
      contacts.filter(other => other.name.toLocaleLowerCase() === name).length === 1;
    return { key: contact.key, name: contact.name, computer: contact.computer, mentionable: addressable };
  });
}

export function groupPostText(group: BotGroup, bots: DesktopBot[], draft: string, contact?: GroupContact): string {
  const text = draft.trim();
  if (!contact) {
    return text;
  }
  const current = groupContacts(group, bots).find(row => row.key === contact.key && row.name === contact.name);
  if (!current?.mentionable) {
    throw new RpcError('group_contact_changed', 'The mentioned member changed');
  }
  return ('@' + current.name + '\n' + text).trimEnd();
}

function groupFileReference(line: string): string {
  if (!line.startsWith('@')) {
    return '';
  }
  const quote = line.charAt(1);
  const quoted = (quote === '"' || quote === "'") && line.endsWith(quote);
  const path = quoted ? line.slice(2, -1) : line.slice(1);
  return isGroupStorePath(path) && workspaceReference(path) === line ? path : '';
}

export function groupPostHasAttachments(post: GroupPost): boolean {
  return !!post.images?.length || post.text.split('\n').some(line => !!groupFileReference(line));
}

export function groupTranscriptText(text: string, attachment: string = '附件'): string {
  return text.split('\n').map(line => {
    const path = groupFileReference(line);
    return path ? attachment + ' · ' + path.split(/[\\/]/).pop() : line;
  }).join('\n');
}

export interface RemoteStatusText {
  empty: string;
  failed: string;
  stopped: string;
  unknown: string;
  sending: string;
  waiting: string;
}

export function groupRemoteReplyText(ask: GroupRemoteReply, labels?: RemoteStatusText): string {
  if (ask.reply?.text) {
    return ask.reply.text;
  }
  if (ask.reply?.kind === 'notice') {
    return labels?.empty ?? '对方未回复';
  }
  if (ask.state === 'failed') {
    return labels?.failed ?? '发送失败';
  }
  if (ask.stopped) {
    return labels?.stopped ?? '群聊已停止等待';
  }
  if (ask.state === 'unknown') {
    return labels?.unknown ?? '送达待确认';
  }
  return ask.state === 'sending' ? labels?.sending ?? '正在发送' : labels?.waiting ?? '等待回复';
}

interface GroupFailureCode { code?: string }
interface GroupFailureDetails { botFailure?: GroupFailureCode }

export function groupPostRefused(error: Error): boolean {
  if (!(error instanceof RpcError)) {
    return false;
  }
  const failure = error.data as GroupFailureDetails | undefined;
  return ['invalid_argument', 'not_found', 'permission_denied', 'invalid_request', 'conflict'].includes(error.code) ||
    ['groupChangedBeforeSend', 'groupEmptyBeforeSend', 'groupMentionAmbiguous', 'groupMentionUnavailable',
      'groupReplierNotMember', 'groupAttachmentsUnavailable', 'groupImagesTooMany', 'groupImagesTooLarge',
      'groupImageNotStored', 'groupAttachFailed', 'attachmentUploading', 'attachmentExpired',
      'attachmentTooLarge'].includes(failure?.botFailure?.code ?? '');
}

export function groupAcceptsAttachments(capabilities: string[], group?: BotGroup): boolean {
  return capabilities.includes(GROUP_ATTACHMENTS) && capabilities.includes('agent-session.attachments.phone.v1') &&
    !!group?.members[0]?.sessionId;
}

type UploadGroupAttachment = (rpc: RuntimeRpc, sessionId: string, item: ChatDraftAttachment,
  current: () => boolean) => Promise<UploadedChatAttachment>;
type GroupUploadState = (uri: string, phase: AttachmentPhase, stored?: UploadedChatAttachment) => void;

export async function uploadGroupAttachments(rpc: RuntimeRpc, group: BotGroup, capabilities: string[],
  attachments: ChatDraftAttachment[], current: () => boolean, upload: UploadGroupAttachment,
  update?: GroupUploadState): Promise<GroupAttachmentPaths> {
  const paths: GroupAttachmentPaths = { images: [], files: [] };
  if (!attachments.length) {
    return paths;
  }
  if (!groupAcceptsAttachments(capabilities, group) || attachments.length > MAX_GROUP_DRAFT_ATTACHMENTS) {
    throw new RpcError('group_attachments_unavailable', 'Group attachment uploads are unavailable');
  }
  // The room read scopes members to its current topic. A federated member has no upload session here.
  const sessionId = group.members[0].sessionId;
  let imageBytes = 0;
  for (const item of attachments) {
    if (!current()) {
      throw new RpcError('disconnected', 'Group upload target changed');
    }
    update?.(item.uri, 'uploading');
    traceAttachment('upload-start', 1, attachments.length);
    try {
      const stored = await upload(rpc, sessionId, item, current);
      if (!current()) throw new RpcError('disconnected', 'Group upload target changed');
      if (!isGroupStorePath(stored.path) || !Number.isSafeInteger(stored.byteLength) || stored.byteLength < 0) {
        throw new RpcError('protocol', 'Invalid group attachment receipt');
      }
      if (item.image) {
        imageBytes += stored.byteLength;
        if (imageBytes > GROUP_MAX_IMAGE_BYTES) {
          throw new RpcError('group_images_too_large', 'Group image total exceeds the host limit');
        }
        paths.images.push(stored.path);
      } else {
        paths.files.push(stored.path);
      }
      update?.(item.uri, 'ready', stored);
      traceAttachment('upload-ready', 1, attachments.length);
    } catch (error) {
      if (current()) update?.(item.uri, 'failed');
      traceAttachment(current() ? 'upload-failed' : 'interrupted', 1, attachments.length);
      throw error as Error;
    }
  }
  if (!current()) {
    throw new RpcError('disconnected', 'Group upload target changed');
  }
  return paths;
}
