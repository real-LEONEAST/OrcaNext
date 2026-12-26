import { BotItemDecision, BotItemDecisionReply } from '../rpc/BotRpc';
import { extractBotItemAttachments } from '../rpc/BotItemAttachments';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { BotAskState } from './models/BotAskSession';
import {
  answeredCount, BotDecisionDraft, BotDecisionSet, canSendDecision, canSkipDecision, decisionDraft, decisionDraftKey,
  decisionSubmission, isRiskyReply, pickDecision, sameDecision, typeDecision
} from './models/BotItemDecisions';
import { localized, localizedArgs } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { BUTTON_COMPACT, MESSAGE_INPUT, META, ROW_TITLE_MEDIUM, lineHeightFp } from './theme/Typography';

@Component
export struct BotItemDecisionCard {
  @Prop ask: BotDecisionSet;
  @Prop hostId: string = '';
  @Prop caps: string[] = [];
  @Prop available: boolean = false;
  @ObjectLink answers: BotAskState;
  onSubmit: (ask: BotDecisionSet) => void = () => {};
  @State private stepKey: string = '';
  @State private contentWidth: number = 0;

  private editable(): boolean {
    return this.available && this.hostId === this.answers.hostId && !this.answers.busy &&
      sameDecision(this.ask, this.answers.ask);
  }

  private draftKey(index: number): string {
    return decisionDraftKey(this.hostId, this.ask, index);
  }

  private step(): number {
    return Math.max(0, this.ask.open.findIndex(index => this.draftKey(index) === this.stepKey));
  }

  private draft(index: number): BotDecisionDraft {
    return decisionDraft(this.hostId, this.ask, index, this.answers.drafts);
  }

  private update(draft: BotDecisionDraft): void {
    if (this.editable() && this.draftKey(this.ask.open[this.step()]) === draft.key) {
      this.answers.update(this.ask, draft);
    }
  }

  private skip(index: number): void {
    const skipped = !this.draft(index).skipped;
    this.update({ key: this.draftKey(index), labels: [], skipped });
    if (skipped && this.step() + 1 < this.ask.open.length) {
      this.stepKey = this.draftKey(this.ask.open[this.step() + 1]);
    }
  }

  private progress(): string {
    const result = decisionSubmission(this.hostId, this.ask, this.answers.drafts);
    const progress = localizedArgs($r('app.string.bot_ask_progress'), answeredCount(this.ask, result), this.ask.decisions.length);
    return progress + (result.skipped.length ? ' · ' + localizedArgs($r('app.string.bot_ask_skipped'), result.skipped.length) : '');
  }

  private split(decision: BotItemDecision): boolean {
    return this.contentWidth >= 320 && decision.replies.length === 2 &&
      decision.replies.every(reply => !reply.detail && !reply.recommended && !isRiskyReply(reply.label) &&
        reply.label.length <= 6 && !reply.label.includes('\n'));
  }

  // Keep the original question intact for draft identity, answer headings and the pre-send refresh.
  private displayQuestion(decision: BotItemDecision): BotItemDecision {
    return { question: extractBotItemAttachments(decision.question).cleanText,
      replies: decision.replies, multi: decision.multi };
  }

  @Builder
  option(decision: BotItemDecision, index: number, reply: BotItemDecisionReply) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        if (this.draft(index).labels.includes(reply.label)) {
          UiIcon({ glyph: $r('app.media.ui_check_circle'), iconSize: 18, tint: $r('app.color.orca_accent') })
        }
        Column({ space: 4 }) {
          Text(reply.label)
            .fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight)
            .lineHeight(lineHeightFp(BUTTON_COMPACT)).fontColor($r('app.color.orca_ink'))
            .width('100%').textAlign(TextAlign.Start)
          if (reply.detail) {
            Text(reply.detail).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
              .fontColor($r('app.color.orca_secondary')).width('100%')
          }
          if (isRiskyReply(reply.label)) {
            Text($r('app.string.bot_ask_risk')).fontSize(META.fontSize).fontColor($r('app.color.orca_answer_destructive'))
          }
          if (reply.recommended) {
            Text($r('app.string.bot_reply_recommended')).fontSize(META.fontSize).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_accent')).width('100%').textAlign(TextAlign.End)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }
    .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(this.draft(index).labels.includes(reply.label) ?
      $r('app.color.orca_soft_accent') : $r('app.color.orca_answer_row'))
    .border({ width: 1, color: this.draft(index).labels.includes(reply.label) ?
      $r('app.color.orca_accent') : Color.Transparent })
    .borderRadius(RADIUS.control)
    .enabled(this.editable()).focusBox(actionFocus()).stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    .onClick(() => this.update(pickDecision(this.draft(index), decision, reply.label)))
  }

  @Builder
  question(decision: BotItemDecision, index: number) {
    Column({ space: 8 }) {
      Text(localizedArgs($r('app.string.bot_ask_question'), index + 1) + (decision.replies.length ?
        ' · ' + localized(decision.multi ? $r('app.string.bot_ask_multi') : $r('app.string.bot_ask_single')) : ''))
        .fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
      Text(decision.question).fontSize(ROW_TITLE_MEDIUM.fontSize).fontWeight(ROW_TITLE_MEDIUM.fontWeight)
        .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM)).fontColor($r('app.color.orca_ink'))
        .width('100%').copyOption(CopyOptions.LocalDevice)
      if (this.split(decision)) {
        Row({ space: 8 }) {
          Column() {
            this.option(decision, index, decision.replies[0])
          }.layoutWeight(1)
          Column() {
            this.option(decision, index, decision.replies[1])
          }.layoutWeight(1)
        }.width('100%')
      } else {
        ForEach(decision.replies, (reply: BotItemDecisionReply) => {
          this.option(decision, index, reply)
        }, (reply: BotItemDecisionReply) => reply.label)
      }
      if (decision.replies.length) {
        Button(localized(this.draft(index).other === undefined ?
          $r('app.string.bot_reply_other') : $r('app.string.prompt_cancel_custom')), { type: ButtonType.Normal })
          .fontSize(BUTTON_COMPACT.fontSize).fontColor($r('app.color.orca_secondary'))
          .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_answer_row')).enabled(this.editable()).focusBox(actionFocus())
          .onClick(() => this.update(typeDecision(this.draft(index), decision,
            this.draft(index).other === undefined ? '' : undefined)))
      }
      if (!decision.replies.length || this.draft(index).other !== undefined) {
        TextArea({ text: this.draft(index).other ?? '', placeholder: localized($r('app.string.prompt_input_answer')) })
          .maxLength(8000).constraintSize({ minHeight: 56, maxHeight: 136 }).width('100%')
          .fontSize(MESSAGE_INPUT.fontSize).lineHeight(lineHeightFp(MESSAGE_INPUT))
          .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_answer_row'))
          .borderRadius(RADIUS.control).enabled(this.editable()).focusBox(actionFocus())
          .onChange((value, preview) => {
            if (!preview?.value) {
              this.update(typeDecision(this.draft(index), decision, value));
            }
          })
      }
      if (this.ask.open.length > 1) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          if (this.step() > 0) {
            Button(localized($r('app.string.bot_ask_previous'))).enabled(this.editable())
              .onClick(() => this.stepKey = this.draftKey(this.ask.open[this.step() - 1]))
          }
          if (canSkipDecision(this.caps)) {
            Button(localized(this.draft(index).skipped ? $r('app.string.bot_ask_undo_skip') : $r('app.string.bot_ask_skip')))
              .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_secondary'))
              .enabled(this.editable()).onClick(() => this.skip(index))
          }
          if (this.step() + 1 < this.ask.open.length) {
            Button(localized($r('app.string.bot_ask_next'))).enabled(this.editable())
              .onClick(() => this.stepKey = this.draftKey(this.ask.open[this.step() + 1]))
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 10 }) {
      Text(this.progress()).fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
      if (this.ask.context) {
        Text(this.ask.context).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
      }
      ForEach([this.ask.open[this.step()]], (index: number) => {
        this.question(this.displayQuestion(this.ask.decisions[index]), index)
      }, (index: number) => this.draftKey(index) + JSON.stringify(this.ask.decisions[index]))
      if (!sameDecision(this.ask, this.answers.ask)) {
        Text($r('app.string.bot_ask_changed')).fontSize(META.fontSize).fontColor($r('app.color.orca_answer_destructive'))
      } else if (decisionSubmission(this.hostId, this.ask, this.answers.drafts).text.length > 8000) {
        Text($r('app.string.bot_ask_too_long')).fontSize(META.fontSize).fontColor($r('app.color.orca_answer_destructive'))
      }
      Button(localized($r('app.string.bot_submit_answer')), { type: ButtonType.Normal })
        .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
        .fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight)
        .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
        .enabled(this.editable() && canSendDecision(this.ask, decisionSubmission(this.hostId, this.ask, this.answers.drafts), this.caps))
        .focusBox(actionFocus(true)).onClick(() => this.onSubmit(this.ask))
    }.width('100%').alignItems(HorizontalAlign.Start)
      .onAreaChange((_, area) => {
        this.contentWidth = Number(area.width);
      })
  }
}
