import { resourceManager } from '@kit.LocalizationKit';

// Model-layer helpers have no Context, so the ability binds a resource manager once.
// Tests and early startup keep the Chinese fallback that is passed with each lookup.
let manager: resourceManager.ResourceManager | undefined = undefined;

export function bindResourceManager(resources: resourceManager.ResourceManager): void {
  manager = resources;
}

export function t(name: string, fallback: string): string {
  if (!manager) {
    return fallback;
  }
  try {
    const value = manager.getStringByNameSync(name);
    return value.length > 0 ? value : fallback;
  } catch {
    return fallback;
  }
}
