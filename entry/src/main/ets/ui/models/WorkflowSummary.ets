// Only project display fields. Never retain the wire roster, command details or operation inputs.
const LIMIT = 200;

interface Invocation {
  invocationId: string;
  generation: number;
}

interface Task {
  id: string;
  providerId?: string;
  kind: string;
  name?: string;
  description?: string;
  state?: string;
  membership?: string;
  outcome?: string;
  invocation?: Invocation;
  settledAt?: number;
  observedAt?: number;
  lastMessage?: string;
  workflow?: Workflow;
}

interface Roster {
  state: string;
  children?: Task[];
  finishedRuns?: Task[];
  tasks?: Task[];
  settledTasks?: Task[];
  lastSendAt?: number;
  incomplete?: boolean;
}

interface Workflow {
  phases: Phase[];
  agents: WorkflowAgent[];
  unphased?: Counts;
}

export interface Counts {
  total: number;
  done: number;
  failed: number;
  queued: number;
}

interface Phase extends Counts {
  index: number;
  title: string;
}

export interface WorkflowAgent {
  index: number;
  phaseIndex?: number;
  label: string;
  state: string;
  error?: string;
}

export interface WorkflowStage extends Phase {
  agents: WorkflowAgent[];
  omitted: number;
}

export type WorkflowState = 'running' | 'succeeded' | 'failed' | 'cancelled' | 'unknown';

export class WorkflowRun implements Counts {
  title: string = '';
  message: string = '';
  state: WorkflowState = 'unknown';
  settled: boolean = false;
  previous: boolean = false;
  incomplete: boolean = false;
  truncated: boolean = false;
  stages: WorkflowStage[] = [];
  phaseCount: number = 0;
  omittedPhases: number = 0;
  current: number = 0;
  total: number = 0;
  done: number = 0;
  failed: number = 0;
  queued: number = 0;
}

function count(n: number): boolean {
  return Number.isSafeInteger(n) && n >= 0;
}

function identity(id?: string): boolean {
  return typeof id === 'string' && id.length <= 512 && id.trim().length > 0;
}

function plain(run: WorkflowRun, value?: string, limit: number = 80): string {
  if (typeof value !== 'string') {
    return '';
  }
  if (value.length > limit) {
    run.truncated = true;
  }
  return value.slice(0, limit).replace(/[\uD800-\uDBFF]$/, '')
    .replace(/[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]/g, ' ').trim();
}

function stage(raw: Counts, index: number, title: string): WorkflowStage | undefined {
  if (!raw || !count(raw.total) || !count(raw.done) || !count(raw.failed)) {
    return undefined;
  }
  const queued = raw.queued === undefined ? 0 : raw.queued;
  if (!count(queued) || raw.done + raw.failed + queued > raw.total) {
    return undefined;
  }
  return { index, title, total: raw.total, done: raw.done, failed: raw.failed, queued, agents: [], omitted: 0 };
}

function checkStage(group: WorkflowStage): boolean {
  const listed = (state: string): number => group.agents.filter(agent => agent.state === state).length;
  return listed('done') <= group.done && listed('failed') <= group.failed && listed('queued') <= group.queued &&
    listed('running') <= group.total - group.done - group.failed - group.queued;
}

// Indices are identifiers, never array offsets. -1 is reserved locally for agents outside phases.
function details(run: WorkflowRun, data: Workflow, budget: Budget): boolean {
  if (!data || !Array.isArray(data.phases) || !Array.isArray(data.agents)) {
    return false;
  }
  const stages = new Map<number, WorkflowStage>();
  const phases = data.phases.slice(0, budget.phases);
  const agents = data.agents.slice(0, budget.agents);
  budget.phases -= phases.length;
  budget.agents -= agents.length;
  run.omittedPhases = data.phases.length - phases.length;
  if (run.omittedPhases > 0 || agents.length < data.agents.length) {
    run.truncated = true;
    run.incomplete = true;
  }
  for (const phase of phases) {
    if (!phase || !count(phase.index) || typeof phase.title !== 'string' || stages.has(phase.index)) {
      return false;
    }
    const group = stage(phase, phase.index, plain(run, phase.title));
    if (!group) {
      return false;
    }
    stages.set(phase.index, group);
  }
  run.phaseCount = stages.size;
  if (data.unphased !== undefined) {
    const group = stage(data.unphased, -1, '');
    if (!group) {
      return false;
    }
    stages.set(-1, group);
  }
  const indices = new Set<number>();
  for (const agent of agents) {
    if (!agent || !count(agent.index) || indices.has(agent.index) ||
      (agent.phaseIndex !== undefined && !count(agent.phaseIndex))) {
      return false;
    }
    indices.add(agent.index);
    const label = plain(run, agent.label);
    if (!label || !['running', 'queued', 'done', 'failed'].includes(agent.state)) {
      return false;
    }
    const index = agent.phaseIndex === undefined ? -1 : agent.phaseIndex;
    let group = stages.get(index);
    if (index === -1 && data.unphased === undefined) {
      // Older views list unphased agents without counts. Show them without claiming a total.
      if (!group) {
        group = { index, title: '', total: 0, done: 0, failed: 0, queued: 0, agents: [], omitted: 0 };
        stages.set(index, group);
      }
      run.incomplete = true;
      group.total++;
      if (agent.state === 'done') group.done++;
      if (agent.state === 'failed') group.failed++;
      if (agent.state === 'queued') group.queued++;
    }
    if (!group) {
      if (run.omittedPhases > 0) continue;
      return false;
    }
    group.agents.push({ index: agent.index, label, state: agent.state,
      error: agent.state === 'failed' ? plain(run, agent.error, 300) : '' });
  }
  for (const group of Array.from(stages.values())) {
    if (!checkStage(group) || !count(run.total + group.total)) {
      return false;
    }
    if (group.index === -1 && !group.total) continue;
    group.omitted = group.total - group.agents.length;
    if (group.omitted > 0) {
      run.truncated = true;
      run.incomplete = true;
    }
    run.stages.push(group);
    run.total += group.total;
    run.done += group.done;
    run.failed += group.failed;
    run.queued += group.queued;
    if (group.index !== -1 && group.total > group.done + group.failed + group.queued) {
      run.current = run.stages.length;
    }
  }
  return true;
}

interface Budget {
  phases: number;
  agents: number;
}

interface Candidate {
  task: Task;
  settled: boolean;
  legacy: boolean;
}

function project(row: Candidate, roster: Roster, budget: Budget, clipped: boolean): WorkflowRun {
  const task = row.task;
  let run = new WorkflowRun();
  if (!row.legacy && task.workflow !== undefined && !details(run, task.workflow, budget)) {
    run = new WorkflowRun();
    run.incomplete = true;
  }
  run.truncated = run.truncated || clipped;
  run.incomplete = run.incomplete || clipped || (roster.incomplete !== undefined && roster.incomplete !== false);
  run.title = plain(run, task.name) || plain(run, task.description);
  run.settled = row.settled;
  if (row.settled && !row.legacy) {
    run.message = plain(run, task.lastMessage, 300);
    run.previous = count(roster.lastSendAt!) && count(task.settledAt!) && task.settledAt! <= roster.lastSendAt!;
  }
  const active = task.state === 'working' || task.state === 'monitoring';
  if (!row.settled && active) {
    run.state = 'running';
  } else if (row.settled && !row.legacy &&
    (active || task.state === 'done' || task.state === 'idle' || task.state === 'waiting' || task.state === 'blocked')) {
    if (task.outcome === 'failed' || task.outcome === 'cancelled') {
      run.state = task.outcome;
    } else if (task.outcome === 'succeeded') {
      if (run.total !== run.done) run.incomplete = true;
      if (!run.incomplete) run.state = 'succeeded';
    }
  }
  if (run.incomplete || run.state !== 'running') run.current = 0;
  // A stale agent sample must not continue ticking after its parent has ended.
  if (run.state !== 'running') {
    run.stages.forEach(group => group.agents.forEach(agent => {
      if (agent.state === 'queued' || agent.state === 'running') {
        agent.state = run.state === 'cancelled' ? 'cancelled' : 'unknown';
      }
    }));
  }
  return run;
}

export function workflowSummary(raw?: Object | null): WorkflowRun[] {
  const roster = raw as Roster | undefined;
  if (roster?.state !== 'monitoring') return [];
  const candidates = new Map<string, Candidate>();
  const aliases = new Set<string>();
  let clipped = false;
  const collect = (rows: Task[] | undefined, legacy: boolean, finished: boolean): void => {
    if (rows === undefined) return;
    if (!Array.isArray(rows) || rows.length > LIMIT) clipped = true;
    if (!Array.isArray(rows)) return;
    for (const task of rows.slice(0, LIMIT)) {
      if (task?.kind !== 'workflow' || !identity(task.id)) continue;
      let key = 'legacy:' + task.id;
      let settled = finished;
      if (legacy) {
        if (aliases.has(task.id)) continue;
      } else {
        const fence = task.invocation;
        if (!fence || !identity(fence.invocationId) || !count(fence.generation) ||
          (task.membership !== 'live' && task.membership !== 'settled') ||
          (finished && task.membership !== 'settled')) continue;
        aliases.add(task.id);
        if (identity(task.providerId)) aliases.add(task.providerId!);
        key = JSON.stringify([task.id, fence.invocationId, fence.generation]);
        settled = task.membership === 'settled';
      }
      const old = candidates.get(key);
      const prior = old?.task.observedAt;
      const newer = prior !== undefined && count(prior) &&
        (task.observedAt === undefined || !count(task.observedAt) || prior > task.observedAt);
      if (old && (old.settled !== settled ? old.settled : newer)) {
        continue;
      }
      candidates.set(key, { task, settled, legacy });
    }
  };
  collect(roster.children, false, false);
  collect(roster.finishedRuns, false, true);
  collect(roster.tasks, true, false);
  collect(roster.settledTasks, true, true);
  const ordered = Array.from(candidates.values()).sort((a, b) => Number(a.settled) - Number(b.settled));
  const budget: Budget = { phases: LIMIT, agents: LIMIT };
  return ordered.slice(0, LIMIT).map(row => project(row, roster, budget, clipped || ordered.length > LIMIT))
    .sort((a, b) => Number(a.previous) - Number(b.previous));
}
