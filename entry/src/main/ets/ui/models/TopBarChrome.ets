export type ChromeSurface = 'orca_grouped' | 'orca_chat_canvas' | 'orca_background';

const CHAT_ROUTES: string[] = ['session', 'bot-chat', 'home-bot-chat'];
const GROUPED_ROUTES: string[] = [
  'settings', 'bot-items', 'bot-groups', 'automations', 'agent-activity', 'artifacts', 'tasks',
  'home-bot-catalog', 'workspace'
];
const GROUPED_SECTIONS: string[] = [
  'feed', 'agents', 'workspace', 'bot', 'usage', 'automation', 'activity', 'tasks', 'artifacts', 'settings'
];

export function resolveChromeSurface(topRoute: string, section: string): ChromeSurface {
  if (CHAT_ROUTES.includes(topRoute)) {
    return 'orca_chat_canvas';
  }
  if (GROUPED_ROUTES.includes(topRoute)) {
    return 'orca_grouped';
  }
  if (GROUPED_SECTIONS.includes(section)) {
    return 'orca_grouped';
  }
  return 'orca_grouped';
}

export function chromeSurfaceForRoute(topRoute: string): ChromeSurface {
  return resolveChromeSurface(topRoute, '');
}

// A group room paints its transcript on the chat canvas; the group list stays grouped.
export function resolveGroupChromeSurface(hasActiveGroup: boolean): ChromeSurface {
  return hasActiveGroup ? 'orca_chat_canvas' : 'orca_grouped';
}

// Opening and launch-preview routes only use the chat canvas while a preview pane exists.
export function resolveTransitionChromeSurface(hasChatPreview: boolean): ChromeSurface {
  return hasChatPreview ? 'orca_chat_canvas' : 'orca_grouped';
}

export function resolveChromeSurfaceForRoute(topRoute: string, section: string,
  hasActiveGroup: boolean = false, hasChatPreview: boolean = false): ChromeSurface {
  if (topRoute === 'bot-groups') {
    return resolveGroupChromeSurface(hasActiveGroup);
  }
  if (topRoute === 'opening-session' || topRoute === 'launch-preview') {
    return resolveTransitionChromeSurface(hasChatPreview);
  }
  return resolveChromeSurface(topRoute, section);
}
