import type { HarnessKind } from '../../rpc/AgentHarness';

// Brand-colored marks keep their palette instead of being flattened into a single tint.
export function harnessBrandColored(kind: HarnessKind): boolean {
  return kind === 'claude' || kind === 'codex' || kind === 'antigravity';
}

// Keep resource references static so the HAP compiler checks every asset.
export function harnessGlyph(kind: HarnessKind): Resource {
  switch (kind) {
    case 'aider': return $r('app.media.orca_harness_aider');
    case 'amp': return $r('app.media.orca_harness_amp');
    case 'ante': return $r('app.media.orca_harness_ante');
    case 'antigravity': return $r('app.media.orca_harness_antigravity');
    case 'aug': return $r('app.media.orca_harness_aug');
    case 'autohand': return $r('app.media.orca_harness_autohand');
    case 'claude': return $r('app.media.orca_harness_claude');
    case 'cline': return $r('app.media.orca_harness_cline');
    case 'codebuddy': return $r('app.media.orca_harness_codebuddy');
    case 'codebuff': return $r('app.media.orca_harness_codebuff');
    case 'codex': return $r('app.media.orca_harness_codex');
    case 'command-code': return $r('app.media.orca_harness_command_code');
    case 'continue': return $r('app.media.orca_harness_continue');
    case 'copilot': return $r('app.media.orca_harness_copilot');
    case 'crush': return $r('app.media.orca_harness_crush');
    case 'cursor': return $r('app.media.orca_harness_cursor');
    case 'deveco': return $r('app.media.orca_harness_deveco');
    case 'devin': return $r('app.media.orca_harness_devin');
    case 'droid': return $r('app.media.orca_harness_droid');
    case 'dsh': return $r('app.media.orca_harness_dsh');
    case 'freebuff': return $r('app.media.orca_harness_freebuff');
    case 'gemini': return $r('app.media.orca_harness_gemini');
    case 'goose': return $r('app.media.orca_harness_goose');
    case 'grok': return $r('app.media.orca_harness_grok');
    case 'hermes': return $r('app.media.orca_harness_hermes');
    case 'jcode': return $r('app.media.orca_harness_jcode');
    case 'kilo': return $r('app.media.orca_harness_kilo');
    case 'kimi': return $r('app.media.orca_harness_kimi');
    case 'kiro': return $r('app.media.orca_harness_kiro');
    case 'mimo-code': return $r('app.media.orca_harness_mimo_code');
    case 'minimax': return $r('app.media.orca_harness_minimax');
    case 'minimax-code': return $r('app.media.orca_harness_minimax_code');
    case 'mistral-vibe': return $r('app.media.orca_harness_mistral_vibe');
    case 'muse': return $r('app.media.orca_harness_muse');
    case 'omp': return $r('app.media.orca_harness_omp');
    case 'openclaude': return $r('app.media.orca_harness_openclaude');
    case 'openclaw': return $r('app.media.orca_harness_openclaw');
    case 'opencode': return $r('app.media.orca_harness_opencode');
    case 'opencode-go': return $r('app.media.orca_harness_opencode_go');
    case 'pi': return $r('app.media.orca_harness_pi');
    case 'prime-agent': return $r('app.media.orca_harness_prime_agent');
    case 'qoder': return $r('app.media.orca_harness_qoder');
    case 'qwen-code': return $r('app.media.orca_harness_qwen_code');
    case 'reasonix': return $r('app.media.orca_harness_reasonix');
    case 'rovo': return $r('app.media.orca_harness_rovo');
    case 'trae': return $r('app.media.orca_harness_trae');
    case 'zcode': return $r('app.media.orca_harness_zcode');
    default: return $r('app.media.ui_terminal');
  }
}
