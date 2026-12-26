import type { OrcaClientService } from '../../app/OrcaClientService';
import { ATTACHMENT_READ } from '../../rpc/ChatMedia';
import { RpcError } from '../../rpc/RpcConnection';
import type { RuntimeRpc, RuntimeStatus } from '../../rpc/RuntimeRpc';
import { ConnectionState } from '../../session/HostSession';

export type DeliveryStage = 'download' | 'select' | 'copy' | 'share';

export interface AttachmentSource {
  readonly hostId: string;
  readonly runtimeId: string;
  readonly connectionEpoch: number;
  readonly path: string;
}

export function attachmentRpc(service: OrcaClientService, hostId: string, epoch: number): RuntimeRpc | undefined {
  const host = service.getHostSnapshot(hostId);
  if (!hostId || epoch <= 0 || host?.profile.hostId !== hostId || host.state !== ConnectionState.Connected ||
    host.connectionEpoch !== epoch) return undefined;
  try {
    return service.rpcFor(hostId);
  } catch {
    return undefined;
  }
}

// A host-bound RPC can outlive the connection. Check both sides of the asynchronous status read.
export async function attachmentStatus(service: OrcaClientService, hostId: string, epoch: number,
  rpc: RuntimeRpc, runtimeId: string): Promise<RuntimeStatus> {
  if (attachmentRpc(service, hostId, epoch) !== rpc) {
    throw new RpcError('disconnected', 'Connection changed');
  }
  const status = await rpc.status();
  if (attachmentRpc(service, hostId, epoch) !== rpc || typeof status?.runtimeId !== 'string' || !status.runtimeId ||
    (runtimeId && status.runtimeId !== runtimeId)) {
    throw new RpcError('disconnected', 'Attachment host changed');
  }
  if (!Array.isArray(status.capabilities) || !status.capabilities.includes(ATTACHMENT_READ)) {
    throw new RpcError('attachment_unsupported', 'Desktop update required');
  }
  return status;
}

export class AttachmentAttempt {
  readonly rpc: RuntimeRpc;
  canceled: boolean = false;
  targetStarted: boolean = false;

  constructor(rpc: RuntimeRpc) {
    this.rpc = rpc;
  }
}

// One binding per card, one lock shared by both entry points and both delivery actions.
export class AttachmentDelivery {
  private static readonly running = new Set<string>();
  private readonly key: string;
  private readonly service: OrcaClientService;
  private readonly rpc?: RuntimeRpc;
  readonly source: AttachmentSource;
  private attempt?: AttachmentAttempt;

  constructor(service: OrcaClientService, source: AttachmentSource, rpc?: RuntimeRpc) {
    this.service = service;
    this.source = source;
    this.key = JSON.stringify([source.hostId, source.runtimeId, source.connectionEpoch, source.path]);
    this.rpc = rpc ?? attachmentRpc(service, source.hostId, source.connectionEpoch);
  }

  matches(source: AttachmentSource): boolean {
    return this.source.hostId === source.hostId && this.source.runtimeId === source.runtimeId &&
      this.source.connectionEpoch === source.connectionEpoch && this.source.path === source.path;
  }

  begin(): AttachmentAttempt {
    if (!this.rpc || !this.source.runtimeId || !this.connected()) {
      throw new RpcError('disconnected', 'Attachment host unavailable');
    }
    if (AttachmentDelivery.running.has(this.key)) {
      throw new RpcError('attachment_busy', 'Transfer already in progress');
    }
    AttachmentDelivery.running.add(this.key);
    this.attempt = new AttachmentAttempt(this.rpc);
    return this.attempt;
  }

  connected(): boolean {
    return !!this.rpc && attachmentRpc(this.service, this.source.hostId, this.source.connectionEpoch) === this.rpc;
  }

  current(attempt: AttachmentAttempt): boolean {
    return this.attempt === attempt;
  }

  active(attempt: AttachmentAttempt): boolean {
    return this.current(attempt) && !attempt.canceled && this.connected();
  }

  cancel(): void {
    if (this.attempt) this.attempt.canceled = true;
  }

  // Detach synchronously on reuse. A late finally may only release its own attempt.
  release(attempt: AttachmentAttempt | undefined = this.attempt): boolean {
    if (!attempt || !this.current(attempt)) return false;
    this.attempt = undefined;
    AttachmentDelivery.running.delete(this.key);
    return attempt.targetStarted;
  }
}
