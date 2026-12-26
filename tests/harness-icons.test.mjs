import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { agentMail, mailHarness } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { resolveHarnessKind } from '../entry/src/main/ets/rpc/AgentHarness.ets';
import { harnessGlyph } from '../entry/src/main/ets/ui/primitives/HarnessGlyph.ets';

// Independent snapshot of stablyai/orca v1.4.323 src/shared/agent-launch/catalog/tui-agent.ts.
const launchers = [
  'claude', 'claude-agent-teams', 'codebuddy', 'openclaude', 'codex', 'autohand', 'opencode', 'opencode2',
  'mimo-code', 'minimax-code', 'pi', 'omp', 'qoder', 'qoder-cn', 'gemini', 'antigravity', 'aider', 'goose',
  'amp', 'kilo', 'kiro', 'crush', 'aug', 'cline', 'codebuff', 'freebuff', 'command-code', 'continue', 'cursor',
  'droid', 'kimi', 'mistral-vibe', 'qwen-code', 'rovo', 'hermes', 'openclaw', 'copilot', 'grok', 'devin', 'ante',
  'trae', 'muse', 'zcode', 'prime-agent', 'dsh', 'reasonix', 'jcode'
];
const shared = { 'claude-agent-teams': 'claude', opencode2: 'opencode', 'qoder-cn': 'qoder', dsb: 'dsh', deepseek: 'dsh' };
const media = new URL('../entry/src/main/resources/base/media/', import.meta.url);
globalThis.$r = name => name;

test('every launcher, terminal-only dsb, usage provider and DevEco resolves to its own local resource', () => {
  assert.equal(new Set(launchers).size, 47);
  const assets = new Set();
  for (const id of [...launchers, 'dsb', 'deepseek', 'opencode-go', 'minimax', 'deveco']) {
    const expected = shared[id] ?? id;
    const kind = resolveHarnessKind(id);
    assert.equal(kind, expected, id);
    assert.equal(resolveHarnessKind(' ' + id.toUpperCase() + ' '), expected, id);
    assert.equal(mailHarness(id), expected, id);
    assert.equal(agentMail({ body: { kind: 'agent-start', worker: { agent: id } } }).icon, expected, id);
    const asset = 'orca_harness_' + expected.replaceAll('-', '_');
    assert.equal(harnessGlyph(kind), 'app.media.' + asset, id);
    const filename = asset + (kind === 'antigravity' ? '.png' : '.svg');
    const bytes = readFileSync(new URL(filename, media));
    assert.ok(bytes.length > 50 && bytes.length < 8192, filename);
    if (filename.endsWith('.svg')) {
      assert.match(bytes.toString(), /<path\s[^>]*d="M/, filename);
      assert.doesNotMatch(bytes.toString(), /<image|<script|href=|url\(/i, filename);
    }
    assets.add(filename);
  }
  assert.deepEqual(assets, new Set(readdirSync(media).filter(file => file.startsWith('orca_harness_'))));
});

test('Orca launch commands, display names, versions and scoped Pi installations share canonical marks', () => {
  const cases = [
    ['Claude Agent Teams', 'claude'], ['orca claude-teams', 'claude'], ['cbc', 'codebuddy'],
    ['Autohand Code', 'autohand'], ['opencode2 --standalone', 'opencode'], ['OpenCode 2', 'opencode'],
    ['mimo', 'mimo-code'], ['mcode', 'minimax-code'], ['Pi.cmd', 'pi'], ['pi-cli', 'pi'],
    ['@mariozechner/pi-coding-agent@latest', 'pi'], ['pi_coding_agent', 'pi'], ['pi@0.65', 'pi'], ['Pi-v2', 'pi'],
    ['Oh My Pi', 'omp'], ['Prime Agent', 'prime-agent'], ['qodercli', 'qoder'], ['qoderclicn', 'qoder'],
    ['qodercn', 'qoder'], ['Qoder CLI China', 'qoder'], ['gemini-cli', 'gemini'], ['agy', 'antigravity'],
    ['Kilocode', 'kilo'], ['kiro-cli chat --tui', 'kiro'], ['Charm', 'crush'], ['auggie', 'aug'],
    ['command-code --trust', 'command-code'], ['cn', 'continue'], ['cursor-agent.exe', 'cursor'],
    ['Factory Droid', 'droid'], ['kimi-code', 'kimi'], ['vibe', 'mistral-vibe'], ['qwen', 'qwen-code'],
    ['acli rovodev run', 'rovo'], ['Rovo Dev', 'rovo'], ['GitHub Copilot', 'copilot'], ['traecli', 'trae'],
    ['zcode-cli', 'zcode'], ['dsh-tui .', 'dsh'], ['dst', 'dsh'], ['DeepSeek Harness', 'dsh']
  ];
  for (const [name, kind] of cases) {
    assert.equal(resolveHarnessKind(name), kind, name);
  }
});

test('model prefixes fill missing identities while Pi, OMP and Prime keep their own marks', () => {
  for (const [model, kind] of [['PI/model', 'pi'], ['anthropic/claude-4', 'claude'], ['openai/gpt-5', 'codex'],
    ['google/gemini-3', 'gemini'], ['deepseek/model', 'dsh'], ['qwen/model', 'qwen-code']]) {
    assert.equal(resolveHarnessKind('', model), kind);
    assert.equal(resolveHarnessKind('custom-agent', model), 'generic');
    for (const id of ['pi', 'omp', 'prime-agent']) {
      assert.equal(resolveHarnessKind(id, model), id);
      assert.equal(agentMail({ body: { kind: 'agent-handoff', agent: { harness: id, model } } }).icon, id);
    }
  }
  assert.equal(resolveHarnessKind('pi/anthropic/claude'), 'pi');
  assert.equal(resolveHarnessKind('opencode2', 'deveco/1214'), 'deveco');
});

test('unknown IDs use the terminal mark without shadowing a later known ID or ordinary mail', () => {
  for (const id of ['__proto__', 'constructor', 'pipeline', 'pilot', 'custom/pi', 'pi-other', 'trae-cli',
    'blank', '__blank__', '']) {
    assert.equal(harnessGlyph(resolveHarnessKind(id)), 'app.media.ui_terminal', id);
  }
  assert.equal(mailHarness('custom-worker'), 'generic');
  assert.equal(mailHarness(undefined), undefined);
  assert.equal(mailHarness('orca:items'), 'items');
  for (const agent of ['custom-worker', 'unknown', '']) {
    const worker = { agent, harness: 'Pi', model: 'openai/gpt-5' };
    assert.equal(agentMail({ body: { kind: 'agent-start', worker } }).icon, 'pi');
    const body = { kind: 'message', role: 'user', agent, text: 'Work', from: { kind: 'agent', agent: 'pi' } };
    assert.equal(agentMail({ body }).icon, 'pi');
  }
});
