import type { HostSession } from '../session/HostSession';
import {
  ArtifactAvailabilityState,
  ArtifactListPage,
  errorCodeOf,
  errorMessageOf,
  isDegradeCode,
  isUnauthorizedCode,
  parseArtifactAvailability,
  parseArtifactListReply,
  parsePublishedLink
} from '../ui/models/Batch3Routes';

interface ArtifactListParams {
  cursor?: string;
}

interface PublishedLinkParams {
  sourceKey: string;
}

export class ArtifactsRpc {
  private readonly session: HostSession;

  constructor(session: HostSession) {
    this.session = session;
  }

  async availability(): Promise<ArtifactAvailabilityState> {
    try {
      const reply = await this.session.call('artifacts.mobileAvailability', undefined, 8000, false);
      return parseArtifactAvailability(reply);
    } catch (error) {
      const failure = error as Error;
      const code = errorCodeOf(failure);
      if (isDegradeCode(code) || isUnauthorizedCode(code)) {
        return { status: 'unavailable', message: '当前主机版本不支持产物浏览' };
      }
      return { status: 'error', message: errorMessageOf(failure, '暂时无法读取产物状态') };
    }
  }

  async list(cursor?: string): Promise<ArtifactListPage> {
    try {
      const params: ArtifactListParams = { cursor: cursor && cursor.trim() ? cursor.trim() : undefined };
      const reply = await this.session.call('artifacts.mobileList', cursor ? params : undefined, 20000, false);
      return parseArtifactListReply(reply);
    } catch (error) {
      const failure = error as Error;
      const code = errorCodeOf(failure);
      if (isDegradeCode(code)) {
        return { status: 'unavailable', artifacts: [], nextCursor: '', message: '当前主机版本不支持产物列表' };
      }
      if (isUnauthorizedCode(code)) {
        return { status: 'unavailable', artifacts: [], nextCursor: '', message: '当前主机未授权访问产物' };
      }
      return { status: 'error', artifacts: [], nextCursor: '', message: errorMessageOf(failure, '暂时无法读取产物') };
    }
  }

  async publishedLink(sourceKey: string): Promise<string> {
    const key = sourceKey.trim();
    if (!key || key.length > 32768) {
      return '';
    }
    try {
      const params: PublishedLinkParams = { sourceKey: key };
      const reply = await this.session.call('artifacts.getPublishedLink', params, 15000, false);
      return parsePublishedLink(reply);
    } catch (error) {
      const failure = error as Error;
      const code = errorCodeOf(failure);
      if (isDegradeCode(code) || isUnauthorizedCode(code)) {
        return '';
      }
      throw failure;
    }
  }
}
