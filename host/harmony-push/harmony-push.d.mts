import type { MobileNotificationEvent } from './notifications/runtime-mobile-notification-controller';

type Request = { op: 'register'; token: string } | { op: 'resolve'; hint: string } | { op: 'unregister' | 'test' };
type Status = 'disabled' | 'misconfigured' | 'test-only' | 'ready';

export function startHarmonyPush(
  runtime: { onNotificationDispatched(listener: (event: MobileNotificationEvent) => void): () => void },
  isPairedMobile: (deviceId: string) => boolean
): () => void;
export function harmonyPushStatus(runtime: object, deviceId: string): Status | undefined;
export function callHarmonyPush(runtime: object, deviceId: string, request: Request): Promise<object>;
