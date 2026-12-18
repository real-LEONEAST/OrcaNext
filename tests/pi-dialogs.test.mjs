import assert from 'node:assert/strict';
import test from 'node:test';
import {
  canAnswerQuestions, initialQuestionAnswers, isPendingPrompt, legacyQuestionAnswer, PI_DIALOGS, questionFields,
  REGISTERED_AGENTS
} from '../entry/src/main/ets/rpc/AgentControl.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { CLIENT_CAPABILITIES } from '../entry/src/main/ets/session/HostSession.ets';

function pending(body) {
  return { itemId: 'prompt-1', sequence: 4, revision: 2, body: { ...body, resolution: { state: 'pending' } } };
}

function mockRpc() {
  const calls = [];
  const rpc = new RuntimeRpc({
    async call(method, params) {
      calls.push({ method, params: params && JSON.parse(JSON.stringify(params)) });
      return { ok: true };
    }
  }, { bytes: size => new Uint8Array(size) });
  return { rpc, calls };
}

test('pi dialogs are advertised together with registered agents', () => {
  assert.equal(PI_DIALOGS, 'agent-session.structured.pi-dialogs.v1');
  assert.equal(REGISTERED_AGENTS, 'agent-session.structured.registered-agents.v1');
  assert.ok(CLIENT_CAPABILITIES.includes(REGISTERED_AGENTS));
  assert.ok(CLIENT_CAPABILITIES.includes(PI_DIALOGS));
});

test('pi confirm maps to approval yes/no and sends the chosen option', async () => {
  const item = pending({ kind: 'approval', title: 'Run command?', options: [
    { id: 'yes', label: 'Yes', intent: 'allow_once' },
    { id: 'no', label: 'No', intent: 'reject_once' }
  ] });
  assert.equal(isPendingPrompt(item), true);
  assert.deepEqual(item.body.options.map(option => [option.id, option.intent]),
    [['yes', 'allow_once'], ['no', 'reject_once']]);
  const { rpc, calls } = mockRpc();
  await rpc.respondToPrompt('s', 12, 'approval', item.itemId, item.revision, 'yes');
  await rpc.respondToPrompt('s', 12, 'approval', item.itemId, item.revision, 'no');
  assert.deepEqual(calls.map(call => [call.method, call.params.optionId]), [
    ['agentSession.respondToApproval', 'yes'],
    ['agentSession.respondToApproval', 'no']
  ]);
  assert.equal(calls[0].params.answers, undefined);
});

test('pi select sends one option id without other', async () => {
  const item = pending({ kind: 'question', question: 'Pick one', options: [
    { id: 'option-0', label: 'First' },
    { id: 'option-1', label: 'Second' }
  ] });
  assert.equal(isPendingPrompt(item), true);
  const questions = questionFields(item.body);
  assert.equal(questions.length, 1);
  const answer = { questionId: questions[0].id, optionIds: ['option-1'] };
  assert.equal(canAnswerQuestions(questions, [answer]), true);
  assert.equal(canAnswerQuestions(questions, [{ questionId: questions[0].id, optionIds: ['option-0', 'option-1'] }]), false);
  const { rpc, calls } = mockRpc();
  await rpc.respondToPrompt('s', 12, 'question', item.itemId, item.revision, undefined, [answer]);
  assert.equal(calls[0].method, 'agentSession.respondToQuestion');
  assert.deepEqual(calls[0].params.answers, [answer]);
  assert.equal('other' in calls[0].params.answers[0], false);
});

test('pi input can send a prefilled value, an explicit empty string or legacy text', async () => {
  const body = { kind: 'question', question: 'Name', options: [], freeTextQuestionId: 'pi-input',
    freeTextInput: { allowEmpty: true, placeholder: 'Type a name', initialValue: '  预填 text  ' } };
  const item = pending(body);
  assert.equal(isPendingPrompt(item), true);
  const questions = questionFields(body);
  assert.equal(questions[0].id, 'pi-input');
  const prefilled = initialQuestionAnswers(body);
  assert.deepEqual(prefilled, [{ questionId: 'pi-input', optionIds: [], other: '  预填 text  ' }]);
  assert.equal(canAnswerQuestions(questions, prefilled), true);

  const empty = initialQuestionAnswers({ ...body, freeTextInput: { allowEmpty: true } });
  assert.deepEqual(empty, [{ questionId: 'pi-input', optionIds: [], other: '' }]);
  assert.equal(canAnswerQuestions(questions, empty), true);
  assert.equal(canAnswerQuestions(questions, [{ questionId: 'pi-input', optionIds: [], other: undefined }]), false);

  const { rpc, calls } = mockRpc();
  await rpc.respondToPrompt('s', 12, 'question', item.itemId, item.revision, undefined, prefilled);
  assert.deepEqual(calls[0].params.answers, [{ questionId: 'pi-input', optionIds: [], other: '  预填 text  ' }]);
  assert.equal(legacyQuestionAnswer(body, prefilled),
    'pi-input:' + encodeURIComponent('  预填 text  '));
});

test('pi editor accepts multiline prefill and keeps the original question id', async () => {
  const body = { kind: 'question', question: 'Edit', options: [], freeTextQuestionId: 'pi-editor',
    freeTextInput: { allowEmpty: true, multiline: true, initialValue: 'line 1\nline 2' } };
  const item = pending(body);
  const questions = questionFields(body);
  const answers = initialQuestionAnswers(body);
  assert.deepEqual(answers, [{ questionId: 'pi-editor', optionIds: [], other: 'line 1\nline 2' }]);
  assert.equal(canAnswerQuestions(questions, answers), true);
  const { rpc, calls } = mockRpc();
  await rpc.respondToPrompt('s', 12, 'question', item.itemId, item.revision, undefined, answers);
  assert.deepEqual(calls[0].params.answers, answers);
  assert.equal(legacyQuestionAnswer(body, answers), 'pi-editor:' + encodeURIComponent('line 1\nline 2'));
});
