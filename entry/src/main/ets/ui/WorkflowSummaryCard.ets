import { DisclosureArrow, actionFocus } from './Chrome';
import { localized, localizedArgs } from './models/Localized';
import { Counts, WorkflowAgent, WorkflowRun, WorkflowStage } from './models/WorkflowSummary';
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

function summaryText(run: WorkflowRun, compact: boolean): string {
  const parts: string[] = [];
  if (run.settled) {
    parts.push(localized(run.previous ? $r('app.string.workflow_previous') : $r('app.string.workflow_finished')));
    if (compact && run.previous) return parts[0];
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

  private headline(): string {
    const first = this.runs[0];
    if (!first) return '';
    const title = this.runs.length > 1 ? localizedArgs($r('app.string.workflow_runs'), this.runs.length) :
      localized($r('app.string.workflow_title'));
    return title + ' · ' + summaryText(first, true) + (first.title ? ' · ' + first.title : '');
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
            Text(summaryText(run, false)).fontSize(CHAT_META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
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

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: SPACING.sm }) {
        Text(this.headline()).fontSize(CHAT_META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor($r('app.color.orca_ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        DisclosureArrow({ expanded: this.open })
      }.width('100%')
    }
    .width('100%').constraintSize({ minHeight: 44, maxWidth: 780 })
    .margin({ top: SPACING.sm, bottom: SPACING.xs })
    .padding({ left: SPACING.md, right: SPACING.md, top: SPACING.sm, bottom: SPACING.sm })
    .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_code_block_surface'))
    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .accessibilityText(this.headline() + ' · ' + localized($r('app.string.workflow_expand')))
    .onClick(() => { this.open = !this.open; })
    .bindSheet($$this.open, this.details(), {
      title: { title: localized($r('app.string.workflow_title')) }, height: SheetSize.LARGE,
      showClose: true, backgroundColor: $r('app.color.orca_sheet_surface')
    })
  }
}
