export type KnownHarness = 'codex' | 'claude' | 'antigravity' | 'opencode' | 'deveco';
export type HarnessKind = KnownHarness | 'generic';

// Activity rows and collaboration mail can identify a DevEco worker by its OpenCode model.
export function resolveHarnessKind(raw: string, model?: string): HarnessKind {
  const normalized = typeof raw === 'string' ? raw.trim().toLowerCase() : '';
  if (normalized === 'deveco' || normalized.startsWith('deveco/') ||
    (typeof model === 'string' && model.trim().toLowerCase().startsWith('deveco/'))) {
    return 'deveco';
  }
  if (normalized === 'opencode' || normalized === 'opencode2') {
    return 'opencode';
  }
  if (normalized === 'codex' || normalized === 'openai' || normalized === 'openai-codex' ||
    normalized.startsWith('codex-') || normalized.startsWith('openai-')) {
    return 'codex';
  }
  if (normalized === 'claude' || normalized === 'anthropic' || normalized.startsWith('claude-')) {
    return 'claude';
  }
  if (normalized === 'antigravity' || normalized === 'agy' || normalized === 'gemini' ||
    normalized.startsWith('antigravity-') || normalized.startsWith('gemini-')) {
    return 'antigravity';
  }
  return 'generic';
}
