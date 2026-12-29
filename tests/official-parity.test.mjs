import test from 'node:test';
import assert from 'node:assert/strict';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import {
  acceptPromptSuggestion, canShowPromptSuggestion, closableCompletedTabs, nextWorktreeAttempt,
  PROMPT_SUGGESTION, promptSuggestion, publishedTabCount, uncertainCreateError
} from '../entry/src/main/ets/ui/models/OfficialParity.ets';
import { buildSessionMenu } from '../entry/src/main/ets/ui/models/SessionMenu.ets';
import { tabBadgeText } from '../entry/src/main/ets/ui/models/DrawerTabs.ets';

function agentTab(id, state) {
  return { id, type: 'agent-session', title: id, isActive: false, sessionId: 'session-' + id,
    chatStatus: { state } };
}

function menuInput(overrides) {
  const tab = agentTab('tab-1', 'done');
  return Object.assign({
    connected: true, mode: 'chat', selected: tab, tabs: [tab], tabsReady: true, capabilities: [],
    historyReason: '', unavailableWrites: [], archived: false, busy: false, canDelete: false
  }, overrides);
}

function menuItem(groups, id) {
  for (const group of groups) {
    const found = group.items.find(item => item.id === id);
    if (found) {
      return found;
    }
  }
  return undefined;
}

test('the published tab counter only reports tabs after the host publishes a snapshot', () => {
  const tabs = [agentTab('a', 'done'), agentTab('b', 'working')];
  assert.equal(publishedTabCount(tabs, false), 0);
  assert.equal(publishedTabCount(tabs, true), 2);
  const split = [{ type: 'terminal', id: 'p1', parentTabId: 'parent' },
    { type: 'terminal', id: 'p2', parentTabId: 'parent' }];
  assert.equal(publishedTabCount([...tabs, ...split, ...tabs], true), 3);
  assert.equal(publishedTabCount([...split, { ...tabs[0], parentTabId: 'parent' }], true), 2);
  assert.equal(publishedTabCount([...split, { type: 'terminal', id: 'parent' }], true), 1);
  const large = Array.from({ length: 104 }, (_, i) => agentTab(String(i), 'done'));
  const count = publishedTabCount(large, true);
  assert.equal(count, 104);
  assert.equal(tabBadgeText(99), '99');
  assert.equal(tabBadgeText(count), '99+');
});

test('the session menu filters actions by host capability and hides close-completed without the RPC', () => {
  const withoutRename = buildSessionMenu(menuInput());
  const rename = menuItem(withoutRename, 'rename');
  assert.equal(rename.enabled, false);
  assert.match(rename.reason, /更新/);

  const withRename = buildSessionMenu(menuInput({ capabilities: ['agent-session.rename.phone.v1'] }));
  assert.equal(menuItem(withRename, 'rename').enabled, true);

  assert.equal(menuItem(withRename, 'close-completed').label, '关闭已完成标签 · 1');
  const missingClose = buildSessionMenu(menuInput({ unavailableWrites: ['close'] }));
  assert.equal(menuItem(missingClose, 'close-completed'), undefined);
});

test('completed tabs exclude working, interrupted, pinned and dirty tabs', () => {
  const done = agentTab('done', 'done');
  const working = agentTab('working', 'working');
  const interrupted = { id: 'interrupted', type: 'agent-session', title: 'i', isActive: false,
    sessionId: 'session-i', chatStatus: { state: 'done', interrupted: true } };
  const pinned = Object.assign(agentTab('pinned', 'done'), { isPinned: true });
  const dirty = Object.assign(agentTab('dirty', 'done'), { isDirty: true });
  const rows = closableCompletedTabs([done, working, interrupted, pinned, dirty], [], []);
  assert.deepEqual(rows.map(tab => tab.id), ['done']);
});

test('a prompt suggestion is capability gated, hidden offline, and acceptance only writes the draft', () => {
  const options = { id: 'candidate', text: '检查一下测试' };
  assert.equal(PROMPT_SUGGESTION, 'agent-session.prompt-suggestions.v1');
  assert.equal(promptSuggestion({promptSuggestion:'not a batch'}, [PROMPT_SUGGESTION]), '');
  assert.equal(promptSuggestion(options, []), '');
  assert.equal(promptSuggestion(options, [PROMPT_SUGGESTION]), '检查一下测试');
  assert.equal(canShowPromptSuggestion('检查一下测试', false, false, '', 0, false, false, false, false), false);
  assert.equal(canShowPromptSuggestion('检查一下测试', true, false, '', 0, false, false, false, false), true);

  const draft = new ChatDraft();
  assert.equal(acceptPromptSuggestion(draft, '检查一下测试'), true);
  assert.equal(draft.text, '检查一下测试');
  assert.equal(draft.sending, false);
  assert.equal(draft.submitting, false);
  assert.equal(draft.pendingSend, undefined);
  assert.equal(acceptPromptSuggestion(draft, 'no overwrite'), false);
  assert.equal(draft.text, '检查一下测试');
});

test('an unconfirmed workspace create replays the same mutation id instead of creating again', () => {
  const request = { repo: 'id:repo', name: 'feature', clientMutationId: 'mutation-1', setupDecision: 'skip', runHooks: false };
  let prepared = 0;
  const first = nextWorktreeAttempt(undefined, () => {
    prepared++;
    return request;
  });
  assert.equal(first.replayOnly, false);
  assert.equal(prepared, 1);

  const retry = nextWorktreeAttempt(first.params, () => {
    prepared++;
    return request;
  });
  assert.equal(retry.replayOnly, true);
  assert.equal(retry.params.clientMutationId, 'mutation-1');
  assert.equal(retry.params, first.params);
  assert.equal(prepared, 1);
  assert.equal(uncertainCreateError({ code: 'timeout' }), true);
});
