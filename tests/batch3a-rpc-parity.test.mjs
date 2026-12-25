import assert from 'node:assert/strict';
import test from 'node:test';
import { clearAgentActivity } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { parseUsageSummary, usageSummaryLabels } from '../entry/src/main/ets/rpc/UsageStatsRpc.ets';
import { closedItemsSummary, filterUnread, parseAgentViewPreference, buildBotUpdatePayload } from '../entry/src/main/ets/ui/models/Batch3aModels.ets';
test('agent activity clear uses paneKeys and degrades old hosts', async () => { let seen; assert.equal(await clearAgentActivity(async (m,p) => { seen={m,p}; return { applied:true }; }, ['p']), true); assert.deepEqual(seen, {m:'agentActivity.clear',p:{paneKeys:['p']}}); assert.equal(await clearAgentActivity(async () => { throw {code:'method_not_found'}; }), false); });
test('usage summary safely parses and labels fields', () => { const s=parseUsageSummary({agentsStarted:2,agentTimeMs:3600000,pullRequestsCreated:3}); assert.deepEqual(s,{agentsStarted:2,agentTimeMs:3600000,pullRequestsCreated:3}); assert.equal(usageSummaryLabels(s).agentTime,'1小时0分钟'); assert.deepEqual(parseUsageSummary(null),{agentsStarted:0,agentTimeMs:0,pullRequestsCreated:0}); });
test('closed and unread helpers are deterministic', () => { assert.deepEqual(closedItemsSummary([{status:'closed',lastEventId:'e2'},{status:'open'}],'e1'),{closed:1,added:1}); assert.deepEqual(filterUnread([{unread:true},{unread:false}],true),[{unread:true}]); assert.equal(parseAgentViewPreference('tui'),'tui'); assert.equal(buildBotUpdatePayload('b',{enabled:true}),{botId:'b',enabled:true}); });
