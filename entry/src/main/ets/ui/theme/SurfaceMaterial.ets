import { REDUCED_EFFECTS_STORAGE_KEY } from './Motion';

export type SurfaceRole = 'navBar' | 'capsule' | 'sheet';

export type SurfaceBlurName = 'COMPONENT_THIN' | 'COMPONENT_REGULAR' | 'COMPONENT_ULTRA_THICK';

export interface SurfaceBorderSpec {
  width: number;
  topOnly: boolean;
  color: string;
}

export interface SurfaceShadowSpec {
  radius: number;
  color: string;
  offsetX: number;
  offsetY: number;
}

export interface SurfaceMaterialSpec {
  useBlur: boolean;
  blurStyle: SurfaceBlurName;
  backgroundColor: string;
  border: SurfaceBorderSpec;
  shadow?: SurfaceShadowSpec;
}

export const NAV_BAR_HEIGHT = 58;
export const NAV_BAR_GAP = 8;
// The page already reserves the system inset. Only reserve the floating bar and its gap here.
export const BOTTOM_NAV_HEIGHT = NAV_BAR_HEIGHT + NAV_BAR_GAP;
export const REDUCED_EFFECTS_KEY = REDUCED_EFFECTS_STORAGE_KEY;

export function isSurfaceBlurEnabled(reducedEffects: boolean = false): boolean {
  return !reducedEffects;
}

// Pure material token resolver (kept free of ArkUI globals for Node unit testing).
export function resolveSurfaceMaterial(role: SurfaceRole, dark: boolean, blurEnabled: boolean = true): SurfaceMaterialSpec {
  if (!blurEnabled) {
    if (role === 'navBar') {
      return {
        useBlur: false,
        blurStyle: 'COMPONENT_REGULAR',
        backgroundColor: dark ? 'rgba(25, 25, 25, 0.96)' : 'rgba(255, 255, 255, 0.96)',
        border: { width: 0.5, topOnly: false, color: dark ? '#14FFFFFF' : '#E5E7EB' },
        shadow: { radius: 8, color: dark ? '#38000000' : '#0F000000', offsetX: 0, offsetY: 2 }
      };
    }
    if (role === 'sheet') {
      return {
        useBlur: false,
        blurStyle: 'COMPONENT_ULTRA_THICK',
        backgroundColor: dark ? '#0C0C0C' : '#F5F5F5',
        border: { width: 0.5, topOnly: true, color: dark ? '#14FFFFFF' : '#E5E7EB' }
      };
    }
    return {
      useBlur: false,
      blurStyle: 'COMPONENT_THIN',
      backgroundColor: dark ? 'rgba(32, 32, 32, 0.96)' : 'rgba(255, 255, 255, 0.98)',
      border: { width: 0.5, topOnly: false, color: dark ? '#14FFFFFF' : 'rgba(10, 10, 10, 0.11)' },
      shadow: { radius: 8, color: dark ? 'rgba(0, 0, 0, 0.28)' : 'rgba(0, 0, 0, 0.06)', offsetX: 0, offsetY: 2 }
    };
  }

  if (role === 'navBar') {
    return {
      useBlur: true,
      blurStyle: 'COMPONENT_REGULAR',
      backgroundColor: dark ? 'rgba(25, 25, 25, 0.78)' : 'rgba(255, 255, 255, 0.78)',
      border: { width: 0.5, topOnly: false, color: dark ? 'rgba(255, 255, 255, 0.12)' : 'rgba(10, 10, 10, 0.08)' },
      shadow: { radius: 12, color: dark ? '#42000000' : '#14000000', offsetX: 0, offsetY: 3 }
    };
  }

  if (role === 'sheet') {
    return {
      useBlur: true,
      blurStyle: 'COMPONENT_ULTRA_THICK',
      backgroundColor: dark ? 'rgba(24, 24, 26, 0.76)' : 'rgba(245, 245, 245, 0.74)',
      border: { width: 0.5, topOnly: true, color: dark ? 'rgba(255, 255, 255, 0.12)' : 'rgba(10, 10, 10, 0.08)' }
    };
  }

  return {
    useBlur: true,
    blurStyle: 'COMPONENT_THIN',
    backgroundColor: dark ? 'rgba(34, 34, 38, 0.78)' : 'rgba(255, 255, 255, 0.82)',
    border: { width: 0.5, topOnly: false, color: dark ? 'rgba(255, 255, 255, 0.12)' : 'rgba(10, 10, 10, 0.11)' },
    shadow: { radius: 12, color: dark ? 'rgba(0, 0, 0, 0.34)' : 'rgba(0, 0, 0, 0.08)', offsetX: 0, offsetY: 3 }
  };
}

export function resolveSurfaceMaterialForPreference(
  role: SurfaceRole,
  dark: boolean,
  reducedEffects: boolean = false
): SurfaceMaterialSpec {
  return resolveSurfaceMaterial(role, dark, isSurfaceBlurEnabled(reducedEffects));
}

function effectiveBlurEnabled(blurEnabled?: boolean): boolean {
  if (blurEnabled !== undefined) {
    return blurEnabled;
  }
  const reduced = AppStorage.get<boolean>(REDUCED_EFFECTS_KEY);
  return isSurfaceBlurEnabled(reduced === true);
}

// API 13 safe ArkUI helpers: uses only 2-arg backgroundBlurStyle and SheetOptions.blurStyle.
export function surfaceBlurStyle(role: SurfaceRole, blurEnabled?: boolean): BlurStyle {
  if (!effectiveBlurEnabled(blurEnabled)) {
    return BlurStyle.NONE;
  }
  switch (role) {
    case 'navBar': return BlurStyle.COMPONENT_REGULAR;
    case 'sheet': return BlurStyle.COMPONENT_ULTRA_THICK;
    default: return BlurStyle.COMPONENT_THIN;
  }
}

export function surfaceBlurOptions(scale: number = 1.0): BackgroundBlurStyleOptions {
  return {
    colorMode: ThemeColorMode.SYSTEM,
    adaptiveColor: AdaptiveColor.DEFAULT,
    scale: Math.max(0, Math.min(1, scale))
  };
}

export function surfaceBorder(role: SurfaceRole, dark: boolean, blurEnabled?: boolean): BorderOptions {
  const spec = resolveSurfaceMaterial(role, dark, effectiveBlurEnabled(blurEnabled)).border;
  return {
    width: spec.topOnly ? { top: spec.width } : spec.width,
    color: spec.color
  };
}

export function surfaceShadow(role: SurfaceRole, dark: boolean, blurEnabled?: boolean): ShadowOptions {
  const shadow = resolveSurfaceMaterial(role, dark, effectiveBlurEnabled(blurEnabled)).shadow;
  if (!shadow) {
    return { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 };
  }
  return {
    radius: shadow.radius,
    color: shadow.color,
    offsetX: shadow.offsetX,
    offsetY: shadow.offsetY
  };
}

export function surfaceSheetBlurStyle(blurEnabled?: boolean): BlurStyle {
  return effectiveBlurEnabled(blurEnabled) ? BlurStyle.COMPONENT_ULTRA_THICK : BlurStyle.NONE;
}

export function surfaceSheetBackground(dark: boolean, blurEnabled?: boolean): ResourceColor {
  if (!effectiveBlurEnabled(blurEnabled)) {
    return $r('app.color.orca_grouped');
  }
  return resolveSurfaceMaterial('sheet', dark, true).backgroundColor;
}

export function surfaceFallbackColor(role: SurfaceRole): Resource {
  return role === 'capsule' ? $r('app.color.orca_chat_composer') : $r('app.color.orca_panel');
}
