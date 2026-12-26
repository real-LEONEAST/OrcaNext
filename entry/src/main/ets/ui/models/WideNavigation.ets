import { activeSection, PrimarySection } from './DetailState';
import { BottomTabId, ReorderableTabId } from './TabOrder';

// Includes both 8 vp gutters so the split-pane width calculation matches the occupied space.
export const RAIL_WIDTH = 84;
export const LIST_DIVIDER_WIDTH = 0.5;
export type NavigationTab = BottomTabId | 'settings';
export type WideLayout = 'list' | 'full' | 'settings';

// Settings owns both panes. Keep the underlying section intact for Back and launch restoration.
export function wideLayout(section: PrimarySection, topRoute: string = ''): WideLayout {
  if (topRoute === 'settings') {
    return 'settings';
  }
  switch (section) {
    case 'usage':
    case 'automation':
    case 'activity':
    case 'tasks':
    case 'artifacts':
      return 'full';
    default:
      return 'list';
  }
}

export function selectedNavigationTab(section: PrimarySection, topRoute: string, overflow: ReorderableTabId[],
  moreOpen: boolean, hasRail: boolean): NavigationTab {
  if (moreOpen) {
    return 'more';
  }
  const active = activeSection(section, topRoute);
  if (active === 'settings') {
    return hasRail ? 'settings' : 'more';
  }
  let tab: BottomTabId = active === 'workspace' ? 'agents' : active;
  if (topRoute === 'agent-activity') {
    tab = 'activity';
  } else if (topRoute === 'tasks' || topRoute === 'artifacts') {
    tab = topRoute;
  }
  return overflow.some(id => id === tab) ? 'more' : tab;
}
