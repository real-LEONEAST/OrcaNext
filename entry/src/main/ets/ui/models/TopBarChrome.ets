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
