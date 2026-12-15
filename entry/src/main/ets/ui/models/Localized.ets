import { common } from '@kit.AbilityKit';

// Components that take plain strings (IconListRow, PageTitle, menu values, toasts)
// cannot use $r directly, so resolve the resource once at the call site.
export function localized(resource: Resource): string {
  try {
    const context = getContext() as common.UIAbilityContext;
    return context.resourceManager.getStringSync(resource.id);
  } catch {
    return '';
  }
}

export function localizedArgs(resource: Resource, ...args: Array<string | number>): string {
  try {
    const context = getContext() as common.UIAbilityContext;
    return context.resourceManager.getStringSync(resource.id, ...args);
  } catch {
    return '';
  }
}
