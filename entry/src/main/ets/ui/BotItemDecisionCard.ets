import { BotItemDecision, BotItemDecisionReply } from '../rpc/BotRpc';
import { extractBotItemAttachments } from '../rpc/BotItemAttachments';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { BotAskState } from './models/BotAskSession';
import {
  answeredCount, BotDecisionDraft, BotDecisionSet, BotQuestionSnapshot, canSendDecision, canSkipDecision, decisionDraft, decisionDraftKey,
  decisionSubmission, isRiskyReply, pickDecision, typeDecision, validDecisionSet
} from './models/BotItemDecisions';
import { localized, localizedArgs } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { BUTTON_COMPACT, MESSAGE_INPUT, META, ROW_TITLE_MEDIUM, lineHeightFp } from './theme/Typography';

interface QuestionView {
  ask: BotDecisionSet;
  index: number;
  step: number;
  decision: BotItemDecision;
}

@Component
export struct BotItemDecisionCard {
  // Bound once by the parent ForEach. Only drafts, availability and capabilities are live.
  @Require ask?: BotDecisionSet = undefined;
  @Require isCurrent: () => boolean = () => false;
  private mounted: boolean = true;
  @Prop hostId: string = '';
  @Prop caps: string[] = [];
  @Prop available: boolean = false;
  @ObjectLink answers: BotAskState;
  onSubmit: (ask: BotDecisionSet) => void = () => {};
  @State private stepKey: string = '';
  @State private contentWidth: number = 0;

  aboutToDisappear(): void {
    this.mounted = false;
  }

  private currentAsk(): BotDecisionSet | undefined {
    const ask = this.ask;
    return this.mounted && ask && this.answers?.hostId === this.hostId && this.answers.ask === ask &&
      validDecisionSet(ask) ? ask : undefined;
  }

  private step(ask: BotDecisionSet): number {
    return Math.max(0, ask.open.findIndex(index => decisionDraftKey(this.hostId, ask, index) === this.stepKey));
  }

  private questions(): QuestionView[] {
    const ask = this.currentAsk();
    if (!ask) return [];
    const step = this.step(ask);
    const index = ask.open[step];
    return [{ ask, index, step, decision: this.displayQuestion(ask.decisions[index]) }];
  }

  private editable(index: number): boolean {
    const ask = this.currentAsk();
    return !!ask && ask.open[this.step(ask)] === index && this.available && !this.answers.busy && this.isCurrent();
  }

  private draft(index: number): BotDecisionDraft {
    const ask = this.currentAsk();
    if (!ask || !ask.open.includes(index)) return { key: '', labels: [] };
    return decisionDraft(this.hostId, ask, index, this.answers.drafts);
  }

  private update(index: number, draft: BotDecisionDraft): void {
    const ask = this.currentAsk();
    if (ask && this.editable(index) && decisionDraftKey(this.hostId, ask, index) === draft.key) {
      this.answers.update(ask, draft);
    }
  }

  private move(index: number, offset: number): void {
    const ask = this.currentAsk();
    if (!ask || !this.editable(index)) return;
    const target = ask.open[this.step(ask) + offset];
    if (target !== undefined) this.stepKey = decisionDraftKey(this.hostId, ask, target);
  }

  private skip(index: number): void {
    if (!this.editable(index) || !canSkipDecision(this.caps)) return;
    const draft = this.draft(index);
    this.update(index, { key: draft.key, labels: [], skipped: !draft.skipped });
    if (!draft.skipped) this.move(index, 1);
  }

  private progress(): string {
    const ask = this.currentAsk();
    if (!ask) return '';
    const result = decisionSubmission(this.hostId, ask, this.answers.drafts);
    const progress = localizedArgs($r('app.string.bot_ask_progress'), answeredCount(ask, result), ask.decisions.length);
    return progress + (result.skipped.length ? ' · ' + localizedArgs($r('app.string.bot_ask_skipped'), result.skipped.length) : '');
  }

  private tooLong(): boolean {
    const ask = this.currentAsk();
    return !!ask && decisionSubmission(this.hostId, ask, this.answers.drafts).text.length > 8000;
  }

  private canSubmit(index: number): boolean {
    const ask = this.currentAsk();
    return !!ask && this.editable(index) &&
      canSendDecision(ask, decisionSubmission(this.hostId, ask, this.answers.drafts), this.caps);
  }

  private submit(index: number): void {
    const ask = this.currentAsk();
    if (ask && this.canSubmit(index)) this.onSubmit(ask);
  }

  private split(decision: BotItemDecision): boolean {
    return this.contentWidth >= 320 && decision.replies.length === 2 &&
      decision.replies.every(reply => !reply.detail && !reply.recommended && !isRiskyReply(reply.label) &&
        reply.label.length <= 6 && !reply.label.includes('\n'));
  }

  // Keep the original question intact for draft identity, answer headings and the pre-send refresh.
  private displayQuestion(decision: BotQuestionSnapshot): BotItemDecision {
    return { question: extractBotItemAttachments(decision.question).cleanText,
      replies: decision.replies.slice(), multi: decision.multi };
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
    .enabled(this.editable(index)).focusBox(actionFocus()).stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    .onClick(() => this.update(index, pickDecision(this.draft(index), decision, reply.label)))
  }

  @Builder
  question(decision: BotItemDecision, index: number, step: number, total: number) {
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
          .backgroundColor($r('app.color.orca_answer_row')).enabled(this.editable(index)).focusBox(actionFocus())
          .onClick(() => this.update(index, typeDecision(this.draft(index), decision,
            this.draft(index).other === undefined ? '' : undefined)))
      }
      if (!decision.replies.length || this.draft(index).other !== undefined) {
        TextArea({ text: this.draft(index).other ?? '', placeholder: localized($r('app.string.prompt_input_answer')) })
          .maxLength(8000).constraintSize({ minHeight: 56, maxHeight: 136 }).width('100%')
          .fontSize(MESSAGE_INPUT.fontSize).lineHeight(lineHeightFp(MESSAGE_INPUT))
          .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_answer_row'))
          .borderRadius(RADIUS.control).enabled(this.editable(index)).focusBox(actionFocus())
          .onChange((value, preview) => {
            if (!preview?.value) {
              if (!decision.replies.length || this.draft(index).other !== undefined) {
                this.update(index, typeDecision(this.draft(index), decision, value));
              }
            }
          })
      }
      if (total > 1) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          if (step > 0) {
            Button(localized($r('app.string.bot_ask_previous'))).enabled(this.editable(index))
              .onClick(() => this.move(index, -1))
          }
          if (canSkipDecision(this.caps)) {
            Button(localized(this.draft(index).skipped ? $r('app.string.bot_ask_undo_skip') : $r('app.string.bot_ask_skip')))
              .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_secondary'))
              .enabled(this.editable(index)).onClick(() => this.skip(index))
          }
          if (step + 1 < total) {
            Button(localized($r('app.string.bot_ask_next'))).enabled(this.editable(index))
              .onClick(() => this.move(index, 1))
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      ForEach(this.questions(), (view: QuestionView) => {
        Column({ space: 10 }) {
          Text(this.progress()).fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
          if (view.ask.context) {
            Text(view.ask.context).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
          }
          this.question(view.decision, view.index, view.step, view.ask.open.length)
          if (this.tooLong()) {
            Text($r('app.string.bot_ask_too_long')).fontSize(META.fontSize).fontColor($r('app.color.orca_answer_destructive'))
          }
          Button(localized($r('app.string.bot_submit_answer')), { type: ButtonType.Normal })
            .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
            .fontSize(BUTTON_COMPACT.fontSize).fontWeight(BUTTON_COMPACT.fontWeight)
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .enabled(this.canSubmit(view.index))
            .focusBox(actionFocus(true)).onClick(() => this.submit(view.index))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (view: QuestionView) => decisionDraftKey(this.hostId, view.ask, view.index))
    }.width('100%')
      .onAreaChange((_, area) => {
        this.contentWidth = Number(area.width);
      })
  }
}
