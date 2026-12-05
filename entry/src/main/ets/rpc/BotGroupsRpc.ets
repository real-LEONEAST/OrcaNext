import { util } from '@kit.ArkTS';
import type { HostSession } from '../session/HostSession';
import { RpcError } from './RpcConnection';

export interface GroupMember { botId: string; sessionId: string }
export interface GroupRemoteMember { botId: string; name: string }
export interface GroupThread { id: string; title?: string }
export interface BotGroup {
  id: string;
  name: string;
  revision: number;
  members: GroupMember[];
  remoteMembers?: GroupRemoteMember[];
  threads?: GroupThread[];
}
export interface GroupReply { botName: string; reply?: string | null; error?: string; revoked?: boolean }
export interface GroupRemoteReply {
  name: string;
  state: string;
  reply?: GroupRemoteAnswer;
}
interface GroupRemoteAnswer { kind: string; text?: string }
interface GroupAuthor { kind: string; name?: string }
export interface GroupMessage {
  id: string;
  groupId: string;
  threadId?: string;
  sequence: number;
  text: string;
  author: GroupAuthor;
  turns: GroupReply[];
  remoteAsks?: GroupRemoteReply[];
}
export interface GroupPage { group: BotGroup; messages: GroupMessage[]; hasEarlier: boolean }
export interface GroupPost {
  groupId: string;
  revision: number;
  threadId?: string;
  messageId: string;
  text: string;
}

interface GroupListReply { groups: BotGroup[] }
interface GroupReplyEnvelope { group: BotGroup }
interface GroupWrite { name: string; botIds: string[]; groupId?: string; revision?: number }
interface GroupTarget { groupId: string; threadId?: string; beforeSequence?: number }
interface GroupSendReply { message: GroupMessage }
interface GroupThreadReply { group: BotGroup; threadId: string }
interface GroupStopEntry { ok: boolean }
interface GroupStopReply { results: GroupStopEntry[] }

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
    if (reply.group?.id !== groupId || !Array.isArray(reply.messages)) {
      throw new RpcError('protocol', 'Unexpected group history');
    }
    return reply;
  }

  async save(name: string, botIds: string[], group?: BotGroup): Promise<BotGroup> {
    const params: GroupWrite = { name, botIds, groupId: group?.id, revision: group?.revision };
    const reply = await this.session.call(group ? 'bots.groups.update' : 'bots.groups.create', params, 35000, false) as
      GroupReplyEnvelope;
    if (!reply.group?.id || group && reply.group.id !== group.id) {
      throw new RpcError('protocol', 'Unexpected group receipt');
    }
    return reply.group;
  }

  preparePost(group: BotGroup, threadId: string | undefined, text: string): GroupPost {
    return { groupId: group.id, revision: group.revision, threadId, text, messageId: util.generateRandomUUID(true) };
  }

  async send(post: GroupPost): Promise<void> {
    const reply = await this.session.call('bots.groups.send', post, 45000, false) as GroupSendReply;
    if (reply.message?.id !== post.messageId || reply.message?.groupId !== post.groupId) {
      throw new RpcError('protocol', 'Unexpected group message receipt');
    }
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
