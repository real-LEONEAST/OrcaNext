export type KnownHarness =
  | 'aider' | 'amp' | 'ante' | 'antigravity' | 'aug' | 'autohand' | 'claude'
  | 'cline' | 'codebuddy' | 'codebuff' | 'codex' | 'command-code' | 'continue' | 'copilot' | 'crush'
  | 'cursor' | 'deveco' | 'devin' | 'droid' | 'dsh' | 'freebuff' | 'gemini' | 'goose' | 'grok' | 'hermes'
  | 'jcode' | 'kilo' | 'kimi' | 'kiro' | 'mimo-code' | 'minimax' | 'minimax-code' | 'mistral-vibe' | 'muse'
  | 'omp' | 'openclaude' | 'openclaw' | 'opencode' | 'opencode-go' | 'pi' | 'prime-agent' | 'qoder'
  | 'qwen-code' | 'reasonix' | 'rovo' | 'trae' | 'zcode';
export type HarnessKind = KnownHarness | 'generic';

// Orca v1.4.323 tui-agent-config, display names and MobileAgentIcon. These are
// display aliases only: never rewrite the agent ID used to launch or resume a task.
const harnessNames = new Map<string, KnownHarness>();

function register(kind: KnownHarness, ...aliases: string[]): void {
  harnessNames.set(kind, kind);
  for (const alias of aliases) {
    harnessNames.set(alias, kind);
  }
}

register('aider');
register('amp');
register('ante');
register('antigravity', 'agy');
register('aug', 'augment', 'auggie');
register('autohand', 'autohand-code');
register('claude', 'anthropic', 'claude-agent-teams', 'orca-claude-teams');
register('cline');
register('codebuddy', 'cbc');
register('codebuff');
register('codex', 'openai', 'openai-codex');
register('command-code');
register('continue', 'cn');
register('copilot', 'github-copilot');
register('crush', 'charm');
register('cursor', 'cursor-agent');
register('deveco');
register('devin');
register('droid', 'factory-droid');
register('dsh', 'dsb', 'dst', 'dsh-tui', 'deepseek', 'deepseek-harness');
register('freebuff');
register('gemini', 'google-gemini');
register('goose');
register('grok');
register('hermes', 'hermes-agent');
register('jcode');
register('kilo', 'kilocode', 'kilo-code');
register('kimi', 'kimi-code');
register('kiro', 'kiro-cli-chat');
register('mimo-code', 'mimo');
register('minimax');
register('minimax-code', 'mcode');
register('mistral-vibe', 'vibe');
register('muse');
register('omp', 'oh-my-pi');
register('openclaude');
register('openclaw');
register('opencode', 'opencode2', 'opencode-2');
register('opencode-go');
register('pi', 'pi-agent', 'pi-coding-agent', '@mariozechner/pi-coding-agent');
register('prime-agent');
register('qoder', 'qoder-cn', 'qodercli', 'qoderclicn', 'qodercn', 'qoder-cli-china');
register('qwen-code', 'qwen');
register('reasonix');
register('rovo', 'acli', 'acli-rovodev-run', 'rovo-dev', 'rovodev');
register('trae', 'traecli');
register('zcode');

function harnessName(raw: string): HarnessKind {
  const name = raw.replace(/\s+(--.*|\.)$/, '').replace(/[ _]+/g, '-').replace(/@[^/@]+$/, '');
  const exact = harnessNames.get(name);
  if (exact) {
    return exact;
  }
  if (name.startsWith('google/gemini-')) {
    return 'gemini';
  }
  // Accept CLI binaries, versioned names and harness/model identifiers without
  // matching arbitrary strings starting with short names such as "pi" or "cn".
  const id = name.split(/[/:]/, 1)[0].replace(/\.(cmd|exe|sh)$/, '');
  // The unrelated trae-agent executable is named trae-cli, not Orca's traecli.
  if (id === 'trae-cli') {
    return 'generic';
  }
  const kind = harnessNames.get(id) ?? harnessNames.get(id.replace(/-(cli|v?\d[\d.]*)$/, ''));
  if (kind) {
    return kind;
  }
  if (id.startsWith('codex-') || id.startsWith('openai-')) {
    return 'codex';
  }
  if (id.startsWith('claude-')) {
    return 'claude';
  }
  if (id.startsWith('gemini-')) {
    return 'gemini';
  }
  return id.startsWith('antigravity-') ? 'antigravity' : 'generic';
}

export function resolveHarnessKind(raw: string, model?: string): HarnessKind {
  const name = typeof raw === 'string' ? raw.trim().toLowerCase() : '';
  const kind = harnessName(name);
  const modelId = typeof model === 'string' ? model.trim().toLowerCase() : '';
  // DevEco reports an OpenCode worker. Other harnesses (including Pi) may run
  // another provider's model and must keep their own identity.
  if ((kind === 'opencode' || kind === 'generic') && modelId.startsWith('deveco/')) {
    return 'deveco';
  }
  if ((!name || name === 'unknown' || name === 'generic') && modelId.includes('/')) {
    return harnessName(modelId);
  }
  return kind;
}
