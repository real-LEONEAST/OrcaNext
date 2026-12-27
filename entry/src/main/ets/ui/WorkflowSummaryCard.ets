import { actionFocus } from './Chrome';
import { localized, localizedArgs } from './models/Localized';
import { Counts, WorkflowAgent, WorkflowRun, WorkflowStage } from './models/WorkflowSummary';
import { CompactStatusRow, CompactStatusTone } from './primitives/CompactStatusRow';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SCREEN_INSET, SPACING } from './theme/Theme';
import { CHAT_META, CHAT_ROW, TABULAR_NUMS_FEATURE } from './theme/Typography';

function stateText(state: string): string {
  switch (state) {
    case 'running': return localized($r('app.string.workflow_running'));
    case 'queued': return localized($r('app.string.workflow_queued'));
    case 'done': return localized($r('app.string.workflow_finished'));
    case 'succeeded': return localized($r('app.string.workflow_succeeded'));
    case 'failed': return localized($r('app.string.workflow_failed'));
    case 'cancelled': return localized($r('app.string.workflow_cancelled'));
    default: return localized($r('app.string.workflow_unknown_state'));
  }
}

function countsText(run: WorkflowRun, counts: Counts): string {
  const parts: string[] = [];
  if (!run.incomplete && run.state !== 'unknown' && counts.total > 0) {
    parts.push(run.settled ? localizedArgs($r('app.string.workflow_succeeded_count'), counts.done) :
      localizedArgs($r('app.string.workflow_completed_summary'), counts.done, counts.total));
  }
  if (counts.failed && run.state !== 'cancelled') {
    parts.push(localizedArgs($r('app.string.workflow_failed_count'), counts.failed));
  }
  if (counts.queued && run.state === 'running') {
    parts.push(localizedArgs($r('app.string.workflow_queued_count'), counts.queued));
  }
  return parts.join(' · ');
}

function workflowTone(run: WorkflowRun): CompactStatusTone {
  if (run.state === 'failed' || (run.failed && run.state !== 'cancelled')) return 'danger';
  if (run.incomplete || run.truncated) return 'neutral';
  if (run.state === 'running') return 'working';
  return run.settled && run.state === 'succeeded' && run.total === run.done ? 'done' : 'neutral';
}

function compactProgress(run: WorkflowRun): string {
  if (run.state === 'cancelled') return stateText(run.state);
  if (run.failed) return localizedArgs($r('app.string.workflow_failed_count'), run.failed);
  if (run.state === 'failed') return stateText(run.state);
  if (run.truncated) return localized($r('app.string.workflow_truncated_hint'));
  if (run.incomplete) return localized($r('app.string.workflow_incomplete'));
  if (run.previous) return localized($r('app.string.workflow_previous'));
  if (run.current) return localizedArgs($r('app.string.workflow_stage_progress'), run.current, run.phaseCount);
  if (workflowTone(run) === 'done' && run.phaseCount) {
    return localizedArgs($r('app.string.workflow_stage_progress'), run.phaseCount, run.phaseCount);
  }
  if (run.queued && run.state === 'running') return localizedArgs($r('app.string.workflow_queued_count'), run.queued);
  return stateText(run.state);
}

function summaryText(run: WorkflowRun): string {
  const parts: string[] = [];
  if (run.settled) {
    parts.push(localized(run.previous ? $r('app.string.workflow_previous') : $r('app.string.workflow_finished')));
  }
  parts.push(stateText(run.state));
  if (run.current) {
    parts.push(localizedArgs($r('app.string.workflow_stage_progress'), run.current, run.phaseCount));
  }
  const counts = countsText(run, run);
  if (counts) parts.push(counts);
  if (run.incomplete) parts.push(localized($r('app.string.workflow_incomplete')));
  if (run.truncated) parts.push(localized($r('app.string.workflow_truncated_hint')));
  return parts.join(' · ');
}

@Component
export struct WorkflowSummaryCard {
  @Prop runs: WorkflowRun[] = [];
  @Link open: boolean;

  private primary(): WorkflowRun {
    const first = this.runs[0];
    // Keep history behind current work. Never show a success badge over a failed sibling.
    const current = this.runs.filter(run => run.previous === first?.previous);
    return current.find(run => workflowTone(run) === 'danger') ??
      current.find(run => workflowTone(run) !== 'done') ?? first ?? new WorkflowRun();
  }

  private title(run: WorkflowRun): string {
    const name = run.title || localized($r('app.string.workflow_title'));
    const prefix = this.runs.length > 1 ? localizedArgs($r('app.string.workflow_runs'), this.runs.length) : '';
    const history = run.previous && (run.failed || run.state === 'failed' || run.state === 'cancelled' ||
      run.truncated || run.incomplete) ? localized($r('app.string.workflow_previous')) : '';
    return [history, prefix, name].filter(value => value).join(' · ');
  }

  private glyph(run: WorkflowRun): Resource {
    switch (workflowTone(run)) {
      case 'danger': return $r('app.media.ui_x_circle');
      case 'working': return $r('app.media.ui_progress_ring');
      case 'done': return $r('app.media.ui_check_circle');
      default: return run.state === 'cancelled' ? $r('app.media.ui_x_circle') : $r('app.media.ui_layers');
    }
  }

  @Builder
  stageDetails(run: WorkflowRun, group: WorkflowStage) {
    Column({ space: SPACING.xs }) {
      Text(group.index === -1 ? localized($r('app.string.workflow_unphased')) :
        group.title || localizedArgs($r('app.string.workflow_stage'), group.index))
        .fontSize(CHAT_ROW.fontSize).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      if (countsText(run, group)) {
        Text(countsText(run, group)).fontFeature(TABULAR_NUMS_FEATURE)
          .fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
      }
      if (group.agents.length > 0) {
        Text($r('app.string.workflow_agents')).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
      }
      ForEach(group.agents, (agent: WorkflowAgent) => {
        Column({ space: SPACING.xxs }) {
          Text(agent.label + ' · ' + stateText(agent.state)).fontSize(CHAT_META.fontSize)
            .fontColor(agent.state === 'failed' ? $r('app.color.orca_danger') : $r('app.color.orca_ink'))
          if (agent.error) {
            Text(agent.error).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_danger'))
          }
        }.width('100%').alignItems(HorizontalAlign.Start).accessibilityGroup(true)
      })
      if (group.omitted) {
        Text(localizedArgs($r('app.string.workflow_omitted_count'), group.omitted))
          .fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(SPACING.md)
    .backgroundColor($r('app.color.orca_code_block_surface')).borderRadius(RADIUS.control)
  }

  @Builder
  details() {
    Scroll() {
      Column({ space: SPACING.md }) {
        ForEach(this.runs, (run: WorkflowRun) => {
          Column({ space: SPACING.sm }) {
            Text(run.title || localized($r('app.string.workflow_title'))).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
            Text(summaryText(run)).fontSize(CHAT_META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor(run.state === 'failed' ? $r('app.color.orca_danger') : $r('app.color.orca_secondary'))
            if (run.message) {
              Text(run.message).fontSize(CHAT_ROW.fontSize).fontColor($r('app.color.orca_ink'))
            }
            ForEach(run.stages, (group: WorkflowStage) => {
              this.stageDetails(run, group)
            })
            if (run.omittedPhases > 0) {
              Text(localizedArgs($r('app.string.workflow_omitted_count'), run.omittedPhases))
                .fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
            }
          }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.orca_panel'))
          .padding(SPACING.md).borderRadius(RADIUS.surface)
        })
        Button($r('app.string.workflow_collapse'), { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
          .focusBox(actionFocus()).onClick(() => { this.open = false; })
      }.width('100%').constraintSize({ maxWidth: 780 }).padding(SCREEN_INSET)
    }.width('100%').height('100%').scrollBar(BarState.Auto).focusable(true)
  }

  @Builder
  entrance(run: WorkflowRun) {
    Button({ type: ButtonType.Normal }) {
      CompactStatusRow({
        iconGlyph: this.glyph(run), tone: workflowTone(run), title: this.title(run),
        suffix: compactProgress(run).length <= 18 ? '· ' + compactProgress(run) : '',
        summary: compactProgress(run).length > 18 ? compactProgress(run) : '',
        showChevron: true, expanded: this.open, interactive: true
      })
    }
    .width('100%').constraintSize({ maxWidth: 780 })
    .margin({ top: SPACING.xxs, bottom: SPACING.xxs })
    .padding({ left: SPACING.sm, right: SPACING.sm, top: 0, bottom: 0 })
    .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .accessibilityText(this.title(run) + ' · ' + summaryText(run) + ' · ' +
      localized(this.open ? $r('app.string.workflow_collapse') : $r('app.string.workflow_expand')))
    .onClick(() => { this.open = !this.open; })
    .bindSheet($$this.open, this.details(), {
      title: { title: localized($r('app.string.workflow_title')) }, height: SheetSize.LARGE,
      showClose: true, backgroundColor: $r('app.color.orca_sheet_surface')
    })
  }

  build() {
    this.entrance(this.primary())
  }
}
