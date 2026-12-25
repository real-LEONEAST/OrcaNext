import {
  AgentQuestion, canAnswerQuestions, initialQuestionAnswers, PromptOption, questionFields, QuestionAnswer
} from '../rpc/AgentControl';
import { ChatItem } from '../rpc/RuntimeRpc';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { localized } from './models/Localized';
import { DISABLED_OPACITY, PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  BUTTON, BUTTON_COMPACT, MESSAGE_INPUT, META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, SECTION_PROMINENT, lineHeightFp
} from './theme/Typography';

@Component
struct PromptText {
  initialText: string = '';
  @Prop placeholder: string = '';
  @Prop editable: boolean = false;
  onInput: (value: string) => void = () => {};

  build() {
    TextArea({ text: this.initialText, placeholder: this.placeholder })
      .constraintSize({ minHeight: 48, maxHeight: 136 }).width('100%').accessibilityText(localized($r('app.string.prompt_input_answer')))
      .fontSize(MESSAGE_INPUT.fontSize).lineHeight(lineHeightFp(MESSAGE_INPUT))
      .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_answer_row'))
      .borderRadius(RADIUS.control)
      .enabled(this.editable).focusBox(actionFocus()).onChange((value, preview) => {
        if (!preview?.value) {
          this.onInput(value);
        }
      })
  }
}

@Component
export struct ChatPromptCard {
  @Require item?: ChatItem = undefined;
  @Prop canRespond: boolean = false;
  onDecision: (item: ChatItem, option: string) => void = () => {};
  onAnswer: (item: ChatItem, answers: QuestionAnswer[]) => void = () => {};
  @State private answers: QuestionAnswer[] = [];

  aboutToAppear(): void {
    const body = this.item?.body;
    if (body && body.kind === 'question') {
      this.answers = initialQuestionAnswers(body);
    }
  }

  private answer(question: AgentQuestion): QuestionAnswer {
    return this.answers.find(item => item.questionId === question.id) ??
      { questionId: question.id, optionIds: [] };
  }

  private setAnswer(answer: QuestionAnswer): void {
    this.answers = [...this.answers.filter(item => item.questionId !== answer.questionId), answer];
  }

  private select(question: AgentQuestion, id: string): void {
    const prior = this.answer(question);
    const selected = prior.optionIds.includes(id);
    this.setAnswer({
      questionId: question.id,
      optionIds: selected ? prior.optionIds.filter(value => value !== id) :
        question.multiSelect ? [...prior.optionIds, id] : [id],
      other: question.multiSelect ? prior.other : undefined
    });
  }

  private type(question: AgentQuestion, text?: string): void {
    this.setAnswer({ questionId: question.id, optionIds: question.multiSelect ? this.answer(question).optionIds : [],
      other: text });
  }

  private orderedAnswers(): QuestionAnswer[] {
    return questionFields(this.item!.body).map(question => this.answer(question));
  }

  private isDestructive(option: PromptOption): boolean {
    const intent = (option.intent ?? '').toLowerCase();
    return intent.startsWith('reject') || intent === 'deny' || intent === 'cancel';
  }

  private isPrimaryOption(options: PromptOption[], index: number): boolean {
    const option = options[index];
    if (!option || this.isDestructive(option)) {
      return false;
    }
    const firstSafe = options.findIndex(item => !this.isDestructive(item));
    return index === firstSafe;
  }

  private canSideBySide(options: PromptOption[]): boolean {
    return options.length === 2 && options.every(option => !option.description && !option.preview);
  }

  @Builder
  detail(value?: string) {
    if (value) {
      Text(value)
        .fontSize(ROW_SUBTITLE.fontSize)
        .lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary'))
        .width('100%')
        .copyOption(CopyOptions.LocalDevice)
    }
  }

  @Builder
  approvalOptionButton(option: PromptOption, primary: boolean, destructive: boolean, split: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text(option.label)
        .fontSize(BUTTON_COMPACT.fontSize)
        .lineHeight(lineHeightFp(BUTTON_COMPACT))
        .fontWeight(primary || destructive ? 600 : 500)
        .fontColor(primary ? $r('app.color.orca_on_create_action') :
          destructive ? $r('app.color.orca_answer_destructive') : $r('app.color.orca_ink'))
        .maxLines(split ? 2 : 3)
        .textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .constraintSize({ minHeight: 44 })
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(RADIUS.control)
    .backgroundColor(primary ? $r('app.color.orca_create_action') : $r('app.color.orca_answer_row'))
    .focusBox(actionFocus(primary))
    .hoverEffect(HoverEffect.Highlight)
    .enabled(this.canRespond)
    .opacity(this.canRespond ? 1 : DISABLED_OPACITY)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    .onClick(() => this.onDecision(this.item!, option.id))
  }

  @Builder
  approval() {
    Text(this.item!.body.title || this.item!.body.toolName || localized($r('app.string.prompt_permission')))
      .fontSize(SECTION_PROMINENT.fontSize)
      .lineHeight(lineHeightFp(SECTION_PROMINENT))
      .fontWeight(SECTION_PROMINENT.fontWeight)
      .fontColor($r('app.color.orca_ink'))
    this.detail(this.item!.body.description)
    if (typeof this.item!.body.detail === 'string') {
      this.detail(this.item!.body.detail as string)
    }
    this.detail(this.item!.body.blockedPath)
    this.detail(this.item!.body.decisionReason)
    if (this.item!.body.subject?.kind === 'plan') {
      this.detail(this.item!.body.subject?.text)
    }
    if (this.item!.body.subject && this.item!.body.subject?.kind !== 'plan') {
      this.detail(this.item!.body.subject?.url)
      Text($r('app.string.prompt_handle_on_desktop'))
        .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_muted'))
    } else if (this.canSideBySide(this.item!.body.options ?? [])) {
      Row({ space: 8 }) {
        ForEach(this.item!.body.options ?? [], (option: PromptOption, index: number) => {
          Column() {
            this.approvalOptionButton(
              option,
              this.isPrimaryOption(this.item!.body.options ?? [], index),
              this.isDestructive(option),
              true
            )
          }.layoutWeight(1)
        }, (option: PromptOption) => option.id)
      }.width('100%')
    } else {
      Column({ space: 8 }) {
        ForEach(this.item!.body.options ?? [], (option: PromptOption, index: number) => {
          Column({ space: 4 }) {
            this.approvalOptionButton(
              option,
              this.isPrimaryOption(this.item!.body.options ?? [], index),
              this.isDestructive(option),
              false
            )
            this.detail(option.description)
            this.detail(option.preview)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (option: PromptOption) => option.id)
      }.width('100%')
    }
  }

  @Builder
  question(question: AgentQuestion) {
    Column({ space: 8 }) {
      if (question.header) {
        Text(question.header)
          .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
      }
      Text(question.question)
        .fontSize(ROW_TITLE_MEDIUM.fontSize)
        .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
        .fontWeight(ROW_TITLE_MEDIUM.fontWeight)
        .fontColor($r('app.color.orca_ink'))
        .width('100%')
      if (question.multiSelect || question.skippable) {
        Text(question.multiSelect ? (question.skippable ? localized($r('app.string.prompt_multi_skip')) :
          localized($r('app.string.prompt_multi'))) : localized($r('app.string.prompt_skippable')))
          .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
      }
      ForEach(question.options, (option: PromptOption) => {
        Column({ space: 4 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 8 }) {
              Text(option.label)
                .fontSize(BUTTON_COMPACT.fontSize)
                .lineHeight(lineHeightFp(BUTTON_COMPACT))
                .fontWeight(this.answer(question).optionIds.includes(option.id) ? 600 : 500)
                .fontColor(this.answer(question).optionIds.includes(option.id) ?
                  $r('app.color.orca_on_create_action') : $r('app.color.orca_ink'))
                .layoutWeight(1)
              if (this.answer(question).optionIds.includes(option.id)) {
                UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 16, tint: $r('app.color.orca_on_create_action') })
              }
            }.width('100%').alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .constraintSize({ minHeight: 44 })
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .borderRadius(RADIUS.control)
          .backgroundColor(this.answer(question).optionIds.includes(option.id) ?
            $r('app.color.orca_create_action') : $r('app.color.orca_answer_row'))
          .accessibilityText(option.label + (this.answer(question).optionIds.includes(option.id) ? ' · ' + localized($r('app.string.prompt_selected')) : ''))
          .enabled(this.canRespond)
          .opacity(this.canRespond ? 1 : DISABLED_OPACITY)
          .focusBox(actionFocus())
          .hoverEffect(HoverEffect.Highlight)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => this.select(question, option.id))
          this.detail(option.description)
          this.detail(option.preview)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (option: PromptOption) => option.id)
      if (question.freeTextQuestionId) {
        if (this.answer(question).other !== undefined || !question.options.length) {
          PromptText({ initialText: this.answer(question).other ?? '', editable: this.canRespond,
            placeholder: question.freeTextInput?.placeholder || localized($r('app.string.prompt_input_answer')),
            onInput: value => this.type(question, value) })
          if (question.options.length) {
            Button(localized($r('app.string.prompt_cancel_custom')), { type: ButtonType.Normal })
              .height(38).padding({ left: 12, right: 12 }).borderRadius(RADIUS.control)
              .fontSize(BUTTON_COMPACT.fontSize)
              .fontColor($r('app.color.orca_muted')).backgroundColor(Color.Transparent)
              .enabled(this.canRespond).onClick(() => this.type(question))
          }
        } else {
          Button(localized($r('app.string.prompt_custom')), { type: ButtonType.Normal })
            .height(42).width('100%').borderRadius(RADIUS.control)
            .fontSize(BUTTON_COMPACT.fontSize)
            .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_answer_row'))
            .enabled(this.canRespond).focusBox(actionFocus())
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
            .onClick(() => this.type(question, question.freeTextInput?.initialValue ?? ''))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      if (this.item?.body.kind === 'approval') {
        this.approval()
      } else if (this.item?.body.kind === 'question') {
        ForEach(questionFields(this.item!.body), (question: AgentQuestion) => {
          this.question(question)
        }, (question: AgentQuestion) => question.id)
        Button(localized($r('app.string.bot_submit_answer')), { type: ButtonType.Normal })
          .width('100%').height(46).borderRadius(RADIUS.control)
          .fontSize(BUTTON.fontSize).fontWeight(BUTTON.fontWeight)
          .backgroundColor($r('app.color.orca_create_action'))
          .fontColor($r('app.color.orca_on_create_action'))
          .focusBox(actionFocus(true))
          .enabled(this.canRespond && canAnswerQuestions(questionFields(this.item!.body), this.orderedAnswers()))
          .opacity(this.canRespond && canAnswerQuestions(questionFields(this.item!.body), this.orderedAnswers()) ? 1 : DISABLED_OPACITY)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => this.onAnswer(this.item!, this.orderedAnswers()))
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(RADIUS.surface)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.orca_answer_surface'))
    .border({ width: 1, color: $r('app.color.orca_answer_border') })
  }
}
