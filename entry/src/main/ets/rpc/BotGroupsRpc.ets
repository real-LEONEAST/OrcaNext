import { util } from '@kit.ArkTS';
import type { HostSession } from '../session/HostSession';
import { RpcError } from './RpcConnection';
import { rememberedWrite, RememberedWriteResult, requireConfirmed } from './RememberedWrite';
import { workspaceReference } from './WorkspaceRpc';

export const GROUP_ATTACHMENTS = 'bots.group-attachments.v1';
export const GROUP_MAX_IMAGES = 20;
export const GROUP_MAX_IMAGE_BYTES = 64 * 1024 * 1024;

export interface GroupMember { botId: string; sessionId: string }
export interface GroupRemoteMember {
  botId: string;
  name: string;
  environmentId?: string;
  chatSessionId?: string;
  computer?: string;
}
export interface GroupThread { id: string; title?: string; members?: GroupMember[] }
export interface BotGroup {
  id: string;
  name: string;
  revision: number;
  members: GroupMember[];
  remoteMembers?: GroupRemoteMember[];
  threads?: GroupThread[];
}
export interface GroupReply { botId?: string; botName: string; reply?: string | null; error?: string; revoked?: boolean }
export interface GroupRemoteReply {
  name: string;
  computer?: string;
  state: string;
  stopped?: boolean;
  reply?: GroupRemoteAnswer;
}
interface GroupRemoteAnswer { kind: string; text?: string }
interface GroupAuthor { kind: string; id?: string; name?: string }
export interface GroupImage { path: string; name: string; bytes: number }
export interface GroupMessage {
  id: string;
  groupId: string;
  threadId?: string;
  sequence: number;
  text: string;
  author: GroupAuthor;
  turns: GroupReply[];
  remoteAsks?: GroupRemoteReply[];
  images?: GroupImage[];
}
export interface GroupPage { group: BotGroup; messages: GroupMessage[]; hasEarlier: boolean }
export interface GroupPost {
  groupId: string;
  revision: number;
  threadId?: string;
  messageId: string;
  text: string;
  images?: string[];
}

interface GroupListReply { groups: BotGroup[] }
interface GroupReplyEnvelope { group: BotGroup }
interface GroupWrite { name: string; botIds: string[]; groupId?: string; revision?: number }
interface GroupTarget { groupId: string; threadId?: string; beforeSequence?: number }
interface GroupSendReply { message: GroupMessage }
interface GroupThreadReply { group: BotGroup; threadId: string }
interface GroupStopEntry { ok: boolean }
interface GroupStopReply { results: GroupStopEntry[] }
interface GroupImageTarget { path: string }
interface GroupImagePreview { isImage: boolean; isBinary: boolean; mimeType: string; content: string }

export function isGroupStorePath(path: string): boolean {
  return typeof path === 'string' && path.length <= 4096 && /^(?:[a-z]:[\\/]|[\\/])/i.test(path) &&
    /[\\/]agent-session-attachments[\\/][0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}[\\/](?!\.\.?$|\.upload\.part$)[^\\/\r\n]+$/i
      .test(path);
}

export function groupWriteIssue(name: string, ids: string[], editing: boolean): string {
  if (!name.trim() || name.trim().length > 64 || /[\u0000-\u001f\u007f-\u009f]/.test(name)) {
    return 'name';
  }
  if (ids.length < (editing ? 1 : 2)) {
    return 'minimum';
  }
  if (ids.length > 32) {
    return 'maximum';
  }
  return ids.some(id => typeof id !== 'string' || !id.trim()) || new Set(ids).size !== ids.length ? 'identity' : '';
}

export function uniqueGroupMembers(members: GroupMember[]): boolean {
  if (!Array.isArray(members)) {
    return false;
  }
  const bots = new Set<string>();
  const sessions = new Set<string>();
  for (const member of members) {
    if (typeof member?.botId !== 'string' || !member.botId.trim() ||
      typeof member.sessionId !== 'string' || !member.sessionId.trim() ||
      bots.has(member.botId) || sessions.has(member.sessionId)) {
      return false;
    }
    bots.add(member.botId);
    sessions.add(member.sessionId);
  }
  return true;
}

function matchesImages(post: GroupPost, message: GroupMessage): boolean {
  const paths = post.images ?? [];
  const images = message.images ?? [];
  return Array.isArray(images) && images.length === paths.length &&
    paths.every((path, index) => path === images[index]?.path);
}

// File attachment paths are part of text. Only an exact owner echo can settle a pending draft.
export function matchesGroupPost(post: GroupPost, message: GroupMessage): boolean {
  return message.id === post.messageId && message.groupId === post.groupId && message.threadId === post.threadId &&
    message.author?.kind === 'owner' && message.text === post.text && matchesImages(post, message);
}

export class BotGroupsRpc {
  private readonly session: HostSession;
  constructor(session: HostSession) {
    this.session = session;
  }

  async list(): Promise<BotGroup[]> {
    const reply = await this.session.call('bots.groups.list', undefined, 20000, false) as GroupListReply;
    return reply.groups;
  }

  async read(groupId: string, threadId?: string, beforeSequence?: number): Promise<GroupPage> {
    const target: GroupTarget = { groupId, threadId, beforeSequence };
    const reply = await this.session.call('bots.groups.read', target, 20000, false) as GroupPage;
    if (reply.group?.id !== groupId || !uniqueGroupMembers(reply.group.members) || !Array.isArray(reply.messages) ||
      reply.messages.some(row => row.groupId !== groupId || row.threadId !== threadId ||
        !row.id || !Number.isSafeInteger(row.sequence) || (beforeSequence !== undefined && row.sequence >= beforeSequence)) ||
      new Set(reply.messages.map(row => row.id)).size !== reply.messages.length ||
      new Set(reply.messages.map(row => row.sequence)).size !== reply.messages.length) {
      throw new RpcError('protocol', 'Unexpected group history');
    }
    if (threadId) {
      const topics = reply.group.threads?.filter(topic => topic.id === threadId) ?? [];
      const members = topics[0]?.members;
      if (topics.length !== 1 || !members || !uniqueGroupMembers(members) ||
        members.length !== reply.group.members.length || members.some(member =>
          !reply.group.members.some(current => current.botId === member.botId && current.sessionId === member.sessionId))) {
        throw new RpcError('protocol', 'Unexpected group topic members');
      }
    }
    return reply;
  }

  async createResult(name: string, botIds: string[]): Promise<RememberedWriteResult<BotGroup>> {
    if (groupWriteIssue(name, botIds, false)) {
      throw new RpcError('invalid_argument', 'Invalid group or local roster');
    }
    const params: GroupWrite = { name: name.trim(), botIds: botIds.slice() };
    return rememberedWrite(this.session, 'bots.groups.create', params, (raw): BotGroup => {
      const reply = raw as GroupReplyEnvelope;
      if (typeof reply?.group?.id !== 'string' || !reply.group.id.trim()) {
        throw new RpcError('protocol', 'Unexpected group receipt');
      }
      return reply.group;
    }, 35000);
  }

  async save(name: string, botIds: string[], group?: BotGroup): Promise<BotGroup> {
    if (!group) return requireConfirmed(await this.createResult(name, botIds));
    if (groupWriteIssue(name, botIds, true) || !group.id || !Number.isSafeInteger(group.revision)) {
      throw new RpcError('invalid_argument', 'Invalid group or local roster');
    }
    // The paired-device RPC accepts local Bot ids. Omitting remoteBots preserves the desktop roster.
    const params: GroupWrite = { name: name.trim(), botIds: botIds.slice(), groupId: group.id, revision: group.revision };
    const reply = await this.session.call('bots.groups.update', params, 35000, false) as GroupReplyEnvelope;
    if (reply.group?.id !== group.id) {
      throw new RpcError('protocol', 'Unexpected group receipt');
    }
    return reply.group;
  }

  preparePost(group: BotGroup, threadId: string | undefined, text: string, images: string[] = [],
    files: string[] = []): GroupPost {
    if (images.some(path => !isGroupStorePath(path)) || files.some(path => !isGroupStorePath(path))) {
      throw new RpcError('invalid_argument', 'Unexpected group attachment path');
    }
    // Files are committed attachment-store references in text; only images have a separate wire field.
    const body = [text, ...files.map(workspaceReference)].filter(part => !!part).join('\n');
    const post: GroupPost = { groupId: group.id, revision: group.revision, threadId, text: body,
      messageId: util.generateRandomUUID(true) };
    if (images.length) {
      post.images = images.slice();
    }
    return post;
  }

  async send(post: GroupPost): Promise<boolean> {
    const reply = await this.session.call('bots.groups.send', post, 45000, false) as GroupSendReply;
    const message = reply.message;
    if (message?.id !== post.messageId || message.groupId !== post.groupId || message.threadId !== post.threadId ||
      !matchesImages(post, message) || (message.text !== undefined && message.text !== post.text) ||
      (message.author !== undefined && message.author?.kind !== 'owner')) {
      throw new RpcError('protocol', 'Unexpected group message receipt');
    }
    // Legacy hosts can return only the id. Wait for the history read before releasing the draft.
    return matchesGroupPost(post, message);
  }

  async readImage(image: GroupImage): Promise<string> {
    if (!isGroupStorePath(image.path)) {
      throw new RpcError('protocol', 'Unexpected group image path');
    }
    const target: GroupImageTarget = { path: image.path };
    const reply = await this.session.call('agentSessionAttachment.read', target, 20000, false) as GroupImagePreview;
    if (reply?.isImage !== true || reply.isBinary !== true ||
      !/^image\/(png|jpeg|gif|webp|heic|heif|avif|tiff|bmp|x-ms-bmp)$/.test(reply.mimeType) ||
      typeof reply.content !== 'string' || reply.content.length % 4 !== 0 ||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(reply.content)) {
      throw new RpcError('protocol', 'Unexpected group image preview');
    }
    return 'data:' + reply.mimeType + ';base64,' + reply.content;
  }

  async newThread(groupId: string): Promise<GroupThreadReply> {
    const params: GroupTarget = { groupId };
    const reply = await this.session.call('bots.groups.newThread', params, 35000, false) as GroupThreadReply;
    if (reply.group?.id !== groupId || !reply.threadId) {
      throw new RpcError('protocol', 'Unexpected group topic');
    }
    return reply;
  }

  async stop(groupId: string, threadId?: string): Promise<void> {
    const params: GroupTarget = { groupId, threadId };
    const reply = await this.session.call('bots.groups.stop', params, 35000, false) as GroupStopReply;
    if (!Array.isArray(reply.results) || reply.results.some(result => !result.ok)) {
      throw new RpcError('rejected', 'Group activity could not be fully stopped');
    }
  }

  async remove(groupId: string): Promise<void> {
    const target: GroupTarget = { groupId };
    await this.session.call('bots.groups.delete', target, 35000, false);
  }
}
