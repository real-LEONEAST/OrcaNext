// Official Orca mobile micro-interaction motion constants and pure resolvers.
// API 13 safe: ArkUI animations only use UIContext.animateTo (API 10+) and Curve (API 7+).

export const PRESS_OPACITY = 0.7;
export const DISABLED_OPACITY = 0.4;
export const PRESS_SCALE = 0.97;
export const PRESS_IN_MS = 100;
export const PRESS_OUT_MS = 160;
export const DISCLOSURE_MS = 160;
export const ROW_RELEASE_MS = 150;
export const PANEL_MS = 200;
export const SEGMENT_MS = 180;
export const SPINNER_CYCLE_MS = 1000;

export const REDUCED_EFFECTS_STORAGE_KEY = 'orcaReducedEffects';

export function resolveDisclosureAngle(expanded: boolean): number {
  return expanded ? 90 : 0;
}

export function resolveMotionDuration(durationMs: number, reducedEffects: boolean = false): number {
  if (reducedEffects || durationMs <= 0) {
    return 0;
  }
  return durationMs;
}

export function resolvePressScale(pressed: boolean, reducedEffects: boolean = false): number {
  return pressed && !reducedEffects ? PRESS_SCALE : 1;
}

export function resolvePressOpacity(pressed: boolean, disabled: boolean = false): number {
  if (disabled) {
    return DISABLED_OPACITY;
  }
  return pressed ? PRESS_OPACITY : 1;
}

export function shouldAnimateMotion(reducedEffects: boolean = false, paused: boolean = false): boolean {
  return !reducedEffects && !paused;
}

export function motionAnimateParam(durationMs: number, reducedEffects: boolean = false, curve?: Curve): AnimateParam {
  return {
    duration: resolveMotionDuration(durationMs, reducedEffects),
    curve: curve ?? Curve.EaseOut
  };
}
